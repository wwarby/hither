import Foundation
import HitherCore
import Network

/// The other Mac over the local network: Bonjour to find it, one TCP
/// connection per request, one line of JSON each way.
///
/// Both Macs advertise `_hither._tcp` under a name carrying the link ID, so
/// each finds its partner and nobody else's. The last address that worked
/// is remembered and dialled too, for networks that drop Bonjour.
@MainActor
public final class LANTransport: PeerTransport {
    public let kind = PeerTransportKind.network
    public var onRequest: ((Data) async -> Data?)?

    public static let serviceType = "_hither._tcp"
    nonisolated static let maxMessage = 64 * 1024

    private let instanceID: String
    private let log: EventLog
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var linkID: String?
    private var found: [NWEndpoint] = []
    private var restartTask: Task<Void, Never>?
    /// Failed starts since the listener was last ready.
    private var failedStarts = 0
    private let defaults: UserDefaults
    private let fixedPort: NWEndpoint.Port?

    /// `instanceID` tells this Mac's own advertisement from its partner's.
    public init(instanceID: String, log: EventLog, defaults: UserDefaults = .standard, port: UInt16? = nil) {
        self.instanceID = instanceID
        self.log = log
        self.defaults = defaults
        fixedPort = port.flatMap { NWEndpoint.Port(rawValue: $0) }
    }

    private var serviceName: String { "hither-\(linkID ?? "")-\(instanceID)" }
    private var partnerPrefix: String { "hither-\(linkID ?? "")-" }

    public func start(linkID: String, serviceUUID: UUID) {
        stop()
        self.linkID = linkID
        startListener()
        startBrowser()
    }

    public func stop() {
        restartTask?.cancel()
        restartTask = nil
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        found = []
    }

    // MARK: Listening

    private func startListener() {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        params.allowLocalEndpointReuse = true
        do {
            let l = fixedPort.map { try? NWListener(using: params, on: $0) } ?? nil
            let listener = try l ?? NWListener(using: params)
            listener.service = NWListener.Service(name: serviceName, type: Self.serviceType)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.serve(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    switch state {
                    case .failed(let error):
                        self?.log.log("network listener failed: \(error); restarting")
                        self?.scheduleRestart()
                    case .ready:
                        self?.failedStarts = 0
                        self?.log.log("network listener ready on port \(self?.listener?.port?.rawValue ?? 0)")
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            log.log("network listener didn't start: \(error)")
            scheduleRestart()
        }
    }

    /// A listener restarted on the same port often fails with "address in
    /// use" until the cancelled one lets go, so retry quickly at first, then
    /// settle to every 10 s.
    nonisolated static func restartDelay(afterFailures failures: Int) -> Duration {
        failures <= 5 ? .milliseconds(500) : .seconds(10)
    }

    private func scheduleRestart() {
        guard restartTask == nil, let linkID else { return }
        failedStarts += 1
        let delay = Self.restartDelay(afterFailures: failedStarts)
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            self.restartTask = nil
            self.start(linkID: linkID, serviceUUID: UUID())
        }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .main)
        Self.readLine(connection, timeout: 5) { [weak self] data in
            MainActor.assumeIsolated {
                guard let self, let data, let onRequest = self.onRequest else { connection.cancel(); return }
                Task { @MainActor in
                    if let reply = await onRequest(data) {
                        connection.send(content: reply + Data("\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
                    } else {
                        connection.cancel()
                    }
                }
            }
        }
    }

    // MARK: Finding the partner

    private func startBrowser() {
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.found = results.map(\.endpoint).filter { endpoint in
                    if case let .service(name, _, _, _) = endpoint {
                        return name.hasPrefix(self.partnerPrefix) && name != self.serviceName
                    }
                    return false
                }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case .failed(let error) = state {
                    self?.log.log("network browser failed: \(error); restarting")
                    self?.scheduleRestart()
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private static let lastAddressKey = "lan.lastPartnerAddress"

    private var remembered: NWEndpoint? {
        guard let s = defaults.string(forKey: Self.lastAddressKey) else { return nil }
        let parts = s.split(separator: " ")
        guard parts.count == 2, let port = NWEndpoint.Port(String(parts[1])) else { return nil }
        return .hostPort(host: NWEndpoint.Host(String(parts[0])), port: port)
    }

    private func remember(_ connection: NWConnection) {
        guard case let .hostPort(host, port)? = connection.currentPath?.remoteEndpoint else { return }
        var h = "\(host)"
        if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }  // drop the interface scope
        defaults.set("\(h) \(port.rawValue)", forKey: Self.lastAddressKey)
    }

    // MARK: Sending

    /// Tries every Bonjour result and the remembered address at once.
    public func exchange(_ request: Data, timeout: TimeInterval) async -> Data? {
        var targets = found
        if let r = remembered { targets.append(r) }
        // A remembered address only: fine. Nothing at all: give Bonjour a moment.
        if targets.isEmpty {
            try? await Task.sleep(for: .milliseconds(600))
            targets = found
            if targets.isEmpty { return nil }
        }
        return await firstResult(of: targets.count) { [weak self] index -> Data? in
            guard let self else { return nil }
            return await self.exchange(request, with: targets[index], timeout: timeout)
        }
    }

    private func exchange(_ request: Data, with endpoint: NWEndpoint, timeout: TimeInterval) async -> Data? {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let connection = NWConnection(to: endpoint, using: params)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
                let once = OneShot(cont)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.send(content: request + Data("\n".utf8), completion: .contentProcessed { error in
                            if error != nil { once.resume(nil); connection.cancel(); return }
                            Self.readLine(connection, timeout: timeout) { data in
                                if data != nil { MainActor.assumeIsolated { self.remember(connection) } }
                                once.resume(data)
                                connection.cancel()
                            }
                        })
                    case .failed, .cancelled:
                        once.resume(nil)
                    default:
                        break
                    }
                }
                connection.start(queue: .main)
                DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                    if once.resume(nil) { connection.cancel() }
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Reads up to the first newline (or the end), at most 64 KB.
    nonisolated static func readLine(_ connection: NWConnection, timeout: TimeInterval, _ done: @escaping @Sendable (Data?) -> Void) {
        let buffer = LineBuffer()
        let once = OneShotCallback(done)
        @Sendable func next() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { data, _, isComplete, error in
                if let data { buffer.append(data) }
                if let line = buffer.line() { once.call(line); return }
                if error != nil || isComplete || buffer.count > maxMessage {
                    once.call(buffer.count > 0 && buffer.count <= maxMessage ? buffer.all : nil)
                    return
                }
                next()
            }
        }
        next()
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { once.call(nil) }
    }
}

final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ d: Data) { lock.withLock { data.append(d) } }
    var count: Int { lock.withLock { data.count } }
    var all: Data { lock.withLock { data } }
    func line() -> Data? {
        lock.withLock {
            guard let i = data.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
            return Data(data[data.startIndex..<i])
        }
    }
}

final class OneShotCallback<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var callback: (@Sendable (T) -> Void)?
    init(_ callback: @escaping @Sendable (T) -> Void) { self.callback = callback }
    func call(_ value: T) {
        let c = lock.withLock { () -> (@Sendable (T) -> Void)? in
            let c = callback
            callback = nil
            return c
        }
        c?(value)
    }
}
