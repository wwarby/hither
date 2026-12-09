import Foundation
import HitherCore

/// Linking without a code: while the link window is open on both Macs, they
/// meet on a public pairing service (Bonjour and Bluetooth LE), swap public
/// keys and each show the same six-digit check. When the owner has clicked
/// Link on both, `onAgreed` hands over the shared key, which the PeerLink
/// then tries like a typed code. See PairingHello for the protocol.
@MainActor
public final class NearbyLink {
    public struct Found: Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let check: String
        /// The owner clicked Link for this Mac over there.
        public let theyConfirmed: Bool

        public init(id: String, name: String, check: String, theyConfirmed: Bool) {
            self.id = id
            self.name = name
            self.check = check
            self.theyConfirmed = theyConfirmed
        }
    }

    public private(set) var found: [Found] = []
    public private(set) var confirmed: String?
    public private(set) var isRunning = false
    public var onChange: (() -> Void)?
    /// Both owners clicked Link: the key to try, and the other Mac's name.
    public var onAgreed: ((LinkKey, String) -> Void)?

    private let myName: String
    private let instanceID: String
    private let transports: [PeerTransport]
    private let log: EventLog
    private var secret = PairingSecret()
    private var keys: [String: LinkKey] = [:]
    private var lastSeen: [String: Date] = [:]
    private var loop: Task<Void, Never>?
    private var finishing = false

    public init(myName: String, instanceID: String, transports: [PeerTransport], log: EventLog) {
        self.myName = myName
        self.instanceID = instanceID
        self.transports = transports
        self.log = log
        for t in transports {
            t.onRequest = { [weak self] data in await self?.receive(data) }
        }
    }

    public func start() {
        stop()
        secret = PairingSecret()
        isRunning = true
        for t in transports { t.start(linkID: PairingRendezvous.linkID, serviceUUID: PairingRendezvous.serviceUUID) }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sayHello()
                self?.forgetQuietPeers()
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
        log.log("looking for a nearby Mac to link with")
        onChange?()
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        for t in transports { t.stop() }
        isRunning = false
        finishing = false
        found = []
        keys = [:]
        lastSeen = [:]
        confirmed = nil
    }

    /// The owner clicked Link for this Mac here.
    public func confirm(_ id: String) {
        guard keys[id] != nil else { return }
        confirmed = id
        onChange?()
        finishIfAgreed()
        Task { await sayHello() }
    }

    // MARK: Talking

    private var myHello: PairingHello {
        PairingHello(instance: instanceID, name: myName, publicKey: secret.publicKey, confirmed: confirmed)
    }

    private func receive(_ data: Data) async -> Data? {
        guard isRunning, let hello = PairingHello.decode(data), hello.instance != instanceID else { return nil }
        let reply = myHello.encoded()
        note(hello)
        return reply
    }

    private func sayHello() async {
        let request = myHello.encoded()
        let reply = await firstResult(of: transports.count) { [weak self] index -> Data? in
            guard let self else { return nil }
            return await self.transports[index].exchange(request, timeout: 3)
        }
        guard isRunning, let reply, let hello = PairingHello.decode(reply), hello.instance != instanceID else { return }
        note(hello)
    }

    private func note(_ hello: PairingHello) {
        guard let agreed = secret.agree(with: hello.publicKey) else { return }
        let name = String(hello.name.prefix(64))
        let entry = Found(id: hello.instance, name: name, check: agreed.check,
                          theyConfirmed: hello.confirmed == instanceID)
        if keys[hello.instance] != agreed.key, confirmed == hello.instance {
            confirmed = nil  // they started over with a new key: check the number again
        }
        keys[hello.instance] = agreed.key
        lastSeen[hello.instance] = Date()
        if let i = found.firstIndex(where: { $0.id == entry.id }) {
            if found[i] != entry { found[i] = entry; onChange?() }
        } else {
            found.append(entry)
            log.log("found \(name) nearby")
            onChange?()
        }
        finishIfAgreed()
    }

    private func forgetQuietPeers() {
        let cutoff = Date().addingTimeInterval(-10)
        let quiet = lastSeen.filter { $0.value < cutoff && $0.key != confirmed }.map(\.key)
        guard !quiet.isEmpty else { return }
        for id in quiet { lastSeen[id] = nil; keys[id] = nil }
        found.removeAll { quiet.contains($0.id) }
        onChange?()
    }

    /// Both sides clicked Link for each other. Keep answering a moment so the
    /// other Mac hears it too, then hand the key over.
    private func finishIfAgreed() {
        guard !finishing, let id = confirmed, let key = keys[id],
              let peer = found.first(where: { $0.id == id }), peer.theyConfirmed else { return }
        finishing = true
        log.log("agreed a link with \(peer.name)")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.finishing else { return }
            self.stop()
            self.onAgreed?(key, peer.name)
            self.onChange?()
        }
    }
}
