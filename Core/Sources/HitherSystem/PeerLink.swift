import Foundation
import HitherCore

/// One way of reaching the other Mac. A transport only moves bytes; the
/// link signs and checks them.
@MainActor
public protocol PeerTransport: AnyObject {
    var kind: PeerTransportKind { get }
    /// Called with each incoming request; reply with the bytes to send back (nil: say nothing).
    var onRequest: ((Data) async -> Data?)? { get set }
    func start(linkID: String, serviceUUID: UUID)
    func stop()
    /// Sends one request, returns the reply's bytes, or nil if no answer in time.
    func exchange(_ request: Data, timeout: TimeInterval) async -> Data?
}

/// Where the link secret lives: a file only this user can read.
public struct LinkStore {
    public struct Stored: Codable, Equatable {
        public var secret: Data
        public var peerName: String?
        public init(secret: Data, peerName: String?) {
            self.secret = secret
            self.peerName = peerName
        }
    }

    public let url: URL
    public init(directory: URL = HitherPaths.supportDirectory) {
        url = directory.appendingPathComponent("link.json")
    }

    public func load() -> Stored? {
        guard let data = FileManager.default.contents(atPath: url.path) else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
    }

    public func save(_ stored: Stored?) throws {
        let fm = FileManager.default
        guard let stored else {
            try? fm.removeItem(at: url)
            return
        }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(stored).write(to: url, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// The other Mac, over every transport at once.
@MainActor
public final class PeerLink: PeerMessaging {
    public private(set) var key: LinkKey?
    public private(set) var peerName: String?
    public var isLinked: Bool { key != nil }
    /// A new code is being tried: it's used, but nothing is saved until the
    /// other Mac answers with it. Cancelling goes back to the saved link.
    public private(set) var isTrying = false
    /// Called once when the other Mac first answers a code being tried.
    public var onLinked: ((String) -> Void)?
    public let myName: String
    public let instanceID: String
    /// Handles a checked request from the other Mac.
    public var onRequest: ((PeerRequest) async -> PeerResponse)?
    /// Called when the other Mac's name or device list arrives.
    public var onPeerInfo: ((String, [ManagedDevice]?) -> Void)?
    public private(set) var lastHeardVia: PeerTransportKind?

    private let transports: [PeerTransport]
    private let store: LinkStore
    private let log: EventLog
    private var replay = ReplayGuard()
    private let wallClock: () -> Double

    public init(myName: String, instanceID: String, transports: [PeerTransport], store: LinkStore, log: EventLog,
                wallClock: @escaping () -> Double = { Date().timeIntervalSince1970 }) {
        self.myName = myName
        self.instanceID = instanceID
        self.transports = transports
        self.store = store
        self.log = log
        self.wallClock = wallClock
        if let stored = store.load() {
            key = LinkKey(secret: stored.secret)
            peerName = stored.peerName
        }
        for t in transports {
            t.onRequest = { [weak self] data in await self?.receive(data, via: t.kind) }
        }
    }

    public func start() {
        guard let key else { return }
        for t in transports { t.start(linkID: key.linkID, serviceUUID: key.serviceUUID) }
    }

    public func stop() { for t in transports { t.stop() } }

    /// Starts using a new code (typed here, or shown here and typed there).
    public func link(with code: LinkCode) {
        stop()
        key = LinkKey(code: code)
        persist()
        start()
        log.log("linked with code (link \(key!.linkID))")
    }

    /// Tries a new code (shown here, or typed here) without saving it. It
    /// becomes the link as soon as a checked message arrives either way.
    public func tryCode(_ code: LinkCode) { tryKey(LinkKey(code: code)) }

    /// The same for a key agreed with a nearby Mac (no code typed).
    public func tryKey(_ newKey: LinkKey) {
        stop()
        key = newKey
        isTrying = true
        start()
        log.log("trying a new link (link \(newKey.linkID))")
    }

    /// Stops trying a code that the other Mac never answered, and goes back
    /// to the saved link, if there is one.
    public func cancelTrying() {
        guard isTrying else { return }
        stop()
        isTrying = false
        let stored = store.load()
        key = stored.map { LinkKey(secret: $0.secret) }
        peerName = stored?.peerName
        start()
        log.log("stopped trying the link code")
    }

    public func unlink() {
        stop()
        key = nil
        peerName = nil
        isTrying = false
        try? store.save(nil)
        log.log("unlinked")
    }

    private func persist() {
        guard let key else { return }
        do { try store.save(.init(secret: key.secret, peerName: peerName)) } catch { log.log("couldn't save the link: \(error)") }
    }

    // MARK: Sending

    public func send(_ op: PeerOp, devices: [String], known: [ManagedDevice]?, timeout: TimeInterval) async -> PeerSendResult {
        guard let key else { return .unreachable }
        let signer = PeerSigner(key: key)
        let request = PeerRequest(op: op, devices: devices, from: myName, ts: wallClock(), known: known, instance: instanceID)
        guard let bytes = try? signer.seal(request) else { return .unreachable }

        let result = await race(bytes: bytes, signer: signer, request: request, timeout: timeout)
        guard self.key == key else { return .unreachable }  // the code changed while we waited
        if case let .reply(response, via) = result {
            lastHeardVia = via
            noteName(response.from, known: response.known)
        }
        return result
    }

    /// Every transport at once; the first good reply wins.
    private func race(bytes: Data, signer: PeerSigner, request: PeerRequest, timeout: TimeInterval) async -> PeerSendResult {
        let reply = await firstResult(of: transports.count) { [weak self] index -> PeerSendResult? in
            guard let self else { return nil }
            let result = await self.ask(index, bytes: bytes, signer: signer, request: request, timeout: timeout)
            if case .reply = result { return result }
            return nil
        }
        return reply ?? .unreachable
    }

    private func ask(_ index: Int, bytes: Data, signer: PeerSigner, request: PeerRequest,
                     timeout: TimeInterval) async -> PeerSendResult {
        let transport = transports[index]
        guard let reply = await transport.exchange(bytes, timeout: timeout),
              let response = try? signer.openResponse(reply, to: request) else { return .unreachable }
        return .reply(response, via: transport.kind)
    }

    private func noteName(_ name: String, known: [ManagedDevice]?) {
        let trimmed = String(name.prefix(64))
        if isTrying {
            isTrying = false
            peerName = trimmed
            persist()
            log.log("linked with \(trimmed)")
            onLinked?(trimmed)
        } else if trimmed != peerName {
            peerName = trimmed
            persist()
        }
        onPeerInfo?(trimmed, known)
    }

    // MARK: Receiving

    private func receive(_ data: Data, via kind: PeerTransportKind) async -> Data? {
        guard let key, let onRequest else { return nil }
        let signer = PeerSigner(key: key)
        let request: PeerRequest
        do {
            request = try signer.openRequest(data)
            guard request.instance != instanceID else { return nil }  // our own echo
            try replay.check(request, now: wallClock())
        } catch {
            log.log("ignored a \(kind.rawValue) message: \(error)")
            return nil
        }
        lastHeardVia = kind
        noteName(request.from, known: request.known)
        let response = await onRequest(request)
        return try? signer.seal(response)
    }
}

