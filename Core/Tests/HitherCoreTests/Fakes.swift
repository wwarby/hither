import Foundation
@testable import HitherCore

final class FakeClock: Clock, @unchecked Sendable {
    private let lock = NSLock()
    private var _now: TimeInterval = 1000
    var now: TimeInterval { lock.withLock { _now } }
    func advance(_ s: TimeInterval) { lock.withLock { _now += s } }
}

/// Sleeping advances the fake clock at once.
struct FakeSleeper: Sleeper {
    let clock: FakeClock
    func sleep(seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        clock.advance(seconds)
        await Task.yield()
        try Task.checkCancellation()
    }
}

final class TestLog: EventLog, @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.withLock { _lines } }
    func log(_ message: String) { lock.withLock { _lines.append(message) } }
}

/// A small model of how Magic devices behave, from the hardware findings:
/// one pairing, kept by the device; a device paired with a reachable Mac
/// ignores everyone else; a device only answers while awake.
@MainActor
final class FakeBluetooth: BluetoothControlling {
    enum Owner: Equatable { case here, there, nobody }
    struct Device {
        var owner: Owner = .nobody
        /// This Mac has a pairing record (maybe stale).
        var recordHere = false
        var connected = false
        var awake = true
        /// The Mac it's paired with is reachable (awake or asleep, not off).
        var ownerReachable = true
        var asksForPIN = false
    }

    var devices: [String: Device] = [:]
    let clock: FakeClock
    var claims: [(String, ClaimMode)] = []
    var releases: [[String]] = []
    var claimCost: TimeInterval = 1.5
    var releaseWorks = true
    var onClaim: ((String) -> Void)?

    init(clock: FakeClock) { self.clock = clock }

    func state(of address: String) -> LocalState {
        let d = devices[address] ?? Device()
        return LocalState(paired: d.recordHere, connected: d.connected && d.owner == .here)
    }

    func list(extra: [String]) async -> HelperListResult? { HelperListResult(devices: [], poweredOn: true) }

    func release(_ addresses: [String]) async -> HelperReleaseResult? {
        releases.append(addresses)
        var released: [String] = [], still: [String] = []
        for a in addresses {
            guard releaseWorks else { still.append(a); continue }
            var d = devices[a] ?? Device()
            d.recordHere = false
            if d.owner == .here { d.owner = .nobody; d.connected = false }
            devices[a] = d
            released.append(a)
        }
        return HelperReleaseResult(released: released, stillPaired: still)
    }

    func claim(_ address: String, mode: ClaimMode, answerWithin: TimeInterval) async -> HelperClaimResult {
        claims.append((address, mode))
        onClaim?(address)
        clock.advance(claimCost)
        await Task.yield()
        var d = devices[address] ?? Device()
        defer { devices[address] = d }
        if mode == .pairFresh { d.recordHere = false }
        guard d.awake else { return .init(outcome: .noAnswer, detail: "asleep", milliseconds: 0) }
        switch d.owner {
        case .here:
            if mode == .reconnect && d.recordHere { d.connected = true; return .init(outcome: .connected, detail: "", milliseconds: 0) }
            // Our record was dropped: the device still wants us, but we
            // forgot it, so it accepts a fresh pairing.
            fallthrough
        case .nobody:
            if d.asksForPIN { return .init(outcome: .needsPIN, detail: "pin", milliseconds: 0) }
            if mode == .reconnect { return .init(outcome: .noAnswer, detail: "no record", milliseconds: 0) }
            d.owner = .here
            d.recordHere = true
            d.connected = true
            return .init(outcome: .connected, detail: "paired", milliseconds: 0)
        case .there:
            if d.ownerReachable { return .init(outcome: .noAnswer, detail: "held elsewhere", milliseconds: 0) }
            return .init(outcome: .noAnswer, detail: "waiting for its Mac", milliseconds: 0)
        }
    }
}

@MainActor
final class FakePeer: PeerMessaging {
    var isLinked = true
    var peerName: String? = "Work Mac"
    var reachable = true
    var sent: [(PeerOp, [String])] = []
    /// The other Mac's side of the world.
    weak var bluetooth: FakeBluetooth?
    var heldThere: Set<String> = []
    var claimingThere: Set<String> = []
    var releaseWorksThere = true
    /// The first this-many sends get no answer (asleep, then woken).
    var asleepForSends = 0

    func send(_ op: PeerOp, devices: [String], known: [ManagedDevice]?, timeout: TimeInterval) async -> PeerSendResult {
        sent.append((op, devices))
        guard reachable else { return .unreachable }
        if asleepForSends > 0 { asleepForSends -= 1; return .unreachable }
        var released: [String] = []
        if op == .release, releaseWorksThere {
            for a in devices where heldThere.contains(a) {
                heldThere.remove(a)
                released.append(a)
                if var d = bluetooth?.devices[a], d.owner == .there { d.owner = .nobody; bluetooth?.devices[a] = d }
            }
        }
        if op == .take { for a in devices { heldThere.insert(a) } }
        return .reply(PeerResponse(re: "x", ok: true, from: peerName ?? "", ts: 0, held: Array(heldThere),
                                   released: released, claiming: Array(claimingThere)), via: .network)
    }
}

let keyboard = ManagedDevice(address: "aa-bb-cc-dd-ee-01", name: "Magic Keyboard", kind: .keyboard)
let mouse = ManagedDevice(address: "aa-bb-cc-dd-ee-02", name: "Magic Mouse", kind: .mouse)
