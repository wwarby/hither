import Foundation

/// Monotonic seconds (system uptime in the real app).
public protocol Clock: AnyObject, Sendable {
    var now: TimeInterval { get }
}

/// Waits. The fake in the tests advances its clock instead.
public protocol Sleeper: Sendable {
    func sleep(seconds: TimeInterval) async throws
}

public protocol EventLog: Sendable {
    func log(_ message: String)
}

/// What a device looks like from this Mac right now.
public struct LocalState: Equatable, Sendable {
    public var paired: Bool
    public var connected: Bool
    public init(paired: Bool, connected: Bool) {
        self.paired = paired
        self.connected = connected
    }
    public var isHere: Bool { paired && connected }
}

/// Bluetooth, as the coordinator needs it. Reads are cheap and in-process;
/// every change goes through a fresh helper process (see HelperCommand).
@MainActor
public protocol BluetoothControlling: AnyObject {
    func state(of address: String) -> LocalState
    func list(extra: [String]) async -> HelperListResult?
    /// Nearby devices found by a Bluetooth inquiry, paired or not.
    func discover(seconds: Int) async -> HelperListResult?
    func release(_ addresses: [String]) async -> HelperReleaseResult?
    func claim(_ address: String, mode: ClaimMode, answerWithin: TimeInterval) async -> HelperClaimResult
}

extension BluetoothControlling {
    public func discover(seconds: Int) async -> HelperListResult? { nil }
}

public enum PeerTransportKind: String, Sendable {
    case network = "network"
    case bluetooth = "Bluetooth"
}

public enum PeerSendResult: Equatable, Sendable {
    case reply(PeerResponse, via: PeerTransportKind)
    /// No answer on any transport in time: asleep, off, away, or not running.
    case unreachable
}

/// The other Mac. Requests go out on every transport at once; the first
/// signed reply wins.
@MainActor
public protocol PeerMessaging: AnyObject {
    var isLinked: Bool { get }
    var peerName: String? { get }
    func send(_ op: PeerOp, devices: [String], known: [ManagedDevice]?, timeout: TimeInterval) async -> PeerSendResult
}
