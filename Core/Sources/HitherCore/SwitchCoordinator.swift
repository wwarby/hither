import Foundation

/// Moves devices between this Mac and the other one.
///
/// The Bluetooth facts it's built on (measured by the projects in the
/// README's credits, and on William's Macs):
/// - A Magic Keyboard, Mouse or Trackpad keeps one pairing. While the Mac
///   it's paired with can be reached, it ignores every other Mac. A
///   sleeping MacBook can still be reached.
/// - So the Mac that has it must forget it first. Then any Mac can pair it
///   afresh, in a second or two if the device is awake, with no PIN.
/// - A device only answers while awake. One that was in use when it was
///   let go is awake and comes over by itself; one that has dozed off needs
///   a key press. One stuck waiting for a Mac that died without letting go
///   needs switching off and on.
///
/// Hence: a pull asks the other Mac to let go (if it can be reached), then
/// pages each device in turn until it answers, fast at first, then more
/// slowly, for a while. A Mac that sleeps or shuts down lets go on the way
/// down, so a Mac that's asleep or off never blocks a pull.
@MainActor
public final class SwitchCoordinator {
    public struct Timing: Sendable {
        /// How long the other Mac gets to answer "let go".
        public var peerTimeout: TimeInterval = 2.5
        /// How long one device gets to answer a page before the next one's turn.
        public var answerWithin: TimeInterval = 4
        public var roundPause: TimeInterval = 0.3
        /// Fast retries for this long; the owner is usually right there.
        public var fastWindow: TimeInterval = 60
        /// After this, ask for a key press: the device has probably dozed off.
        public var wakeHintAfter: TimeInterval = 8
        /// While a pull the owner asked for waits, ask the linked other Mac
        /// to let go again this often: it may have just been woken.
        public var reaskEvery: TimeInterval = 5
        /// After this, suggest switching it off and on.
        public var powerCycleHintAfter: TimeInterval = 25
        /// Then keep watching, more slowly, until this long has passed in all.
        public var watchFor: TimeInterval = 15 * 60
        /// Pause between watching rounds, by time since the pull began.
        public var watchPause: @Sendable (TimeInterval) -> TimeInterval = { elapsed in elapsed < 300 ? 4 : 15 }
        public init() {}
    }

    public enum Reason: String, Sendable {
        /// The owner chose Pull (menu, URL).
        case user
        /// The other Mac let go and asked us to take them.
        case peerHandedOver
        /// This Mac woke up, and had let go on the way to sleep.
        case wake
    }

    public enum Hint: Equatable, Sendable {
        case none
        case pressAKey
        case powerCycle
    }

    public enum Phase: Equatable, Sendable {
        case idle
        case askingPeer
        case pulling(waitingFor: [ManagedDevice], hint: Hint)
        case releasing
    }

    public enum Result: Equatable, Sendable {
        case arrived([ManagedDevice], seconds: Double)
        case alreadyHere
        /// Stopped watching; these never answered.
        case gaveUp([ManagedDevice])
        case released([ManagedDevice])
        /// Couldn't forget the devices here (private API missing?).
        case releaseFailed([ManagedDevice])
        case needsPIN(ManagedDevice)
        case cancelled
    }

    public private(set) var phase: Phase = .idle { didSet { if phase != oldValue { onChange?() } } }
    public private(set) var lastResult: Result? { didSet { if lastResult != oldValue { onChange?() } } }
    /// Devices the running pull still wants; the other Mac is told about them.
    public private(set) var wanted: [ManagedDevice] = []
    public var onChange: (() -> Void)?
    /// Called when a pull ends (for a notification).
    public var onResult: ((Result, Reason) -> Void)?

    public var timing = Timing()
    private let bluetooth: BluetoothControlling
    private let peer: PeerMessaging
    private let clock: Clock
    private let sleeper: Sleeper
    private let log: EventLog
    private var task: Task<Void, Never>?
    private var generation = 0

    public init(bluetooth: BluetoothControlling, peer: PeerMessaging, clock: Clock, sleeper: Sleeper, log: EventLog) {
        self.bluetooth = bluetooth
        self.peer = peer
        self.clock = clock
        self.sleeper = sleeper
        self.log = log
    }

    public var isBusy: Bool { task != nil }

    /// Devices from `devices` that are paired and connected here.
    public func held(_ devices: [ManagedDevice]) -> [ManagedDevice] {
        devices.filter { bluetooth.state(of: $0.address).isHere }
    }

    // MARK: - Pull

    /// Bring `devices` to this Mac. Replaces any pull in progress.
    public func pull(_ devices: [ManagedDevice], reason: Reason) {
        cancel()
        guard !devices.isEmpty else { return }
        generation += 1
        let gen = generation
        task = Task { [weak self] in
            await self?.runPull(devices, reason: reason, generation: gen)
        }
    }

    /// Waits for the current pull (if any) to finish. For tests and for
    /// "let go" after a cancel: nothing may still be pairing afterwards.
    public func waitForCurrentWork() async {
        await task?.value
    }

    public func cancel() {
        guard let running = task else { return }
        running.cancel()
        task = nil
        wanted = []
        if case .pulling = phase { lastResult = .cancelled }
        phase = .idle
    }

    /// Cancels, then waits until the Bluetooth step in flight has ended, so a
    /// pairing that was already under way can't complete after a release.
    public func cancelAndWait() async {
        let running = task
        cancel()
        await running?.value
    }

    private func runPull(_ devices: [ManagedDevice], reason: Reason, generation gen: Int) async {
        let started = clock.now
        let names = devices.spokenList
        log.log("pull \(names) (\(reason.rawValue))")
        var targets = devices.filter { !bluetooth.state(of: $0.address).isHere }
        guard !targets.isEmpty else {
            finish(.alreadyHere, reason: reason, generation: gen)
            return
        }
        wanted = targets

        // 1. Ask the other Mac to let go. If it can't be reached it's
        //    asleep, off or away, and let go on its way there.
        var releasedThere = Set<String>()
        if reason == .peerHandedOver {
            releasedThere = Set(targets.map(\.address))
        } else if peer.isLinked {
            phase = .askingPeer
            // Waking up only asks what the other Mac has; it never takes
            // anything from it. A pull the owner asked for asks it to let go.
            let op: PeerOp = reason == .wake ? .status : .release
            let result = await peer.send(op, devices: targets.map(\.address), known: nil, timeout: timing.peerTimeout)
            guard !Task.isCancelled, gen == generation else { return }
            switch result {
            case let .reply(response, via):
                releasedThere = Set(response.released)
                let stillThere = targets.filter { response.held.contains($0.address) }
                log.log("other Mac (\(via.rawValue)) released \(response.released), still holds \(stillThere.map(\.address))")
                if reason == .wake {
                    targets.removeAll { response.held.contains($0.address) || response.claiming.contains($0.address) }
                }
            case .unreachable:
                log.log("other Mac unreachable; assuming it let go")
            }
        }
        guard !targets.isEmpty else {
            finish(.alreadyHere, reason: reason, generation: gen)
            return
        }

        var lastAsked = clock.now

        // 2. Choose how to approach each device. A record here for a device
        //    the other Mac just let go of is stale: the device would refuse
        //    it. A record we can't vouch for gets one native reconnect first,
        //    because it may be ours and simply asleep.
        var mode: [String: ClaimMode] = [:]
        for d in targets {
            let local = bluetooth.state(of: d.address)
            mode[d.address] = (local.paired && !releasedThere.contains(d.address)) ? .reconnect : .pairFresh
        }

        // 3. Page each device in turn until it answers.
        var remaining = targets
        var rounds = 0
        while !remaining.isEmpty {
            if Task.isCancelled || gen != generation { return }
            let elapsed = clock.now - started
            if elapsed >= timing.watchFor {
                log.log("gave up on \(remaining.spokenList) after \(Int(elapsed)) s")
                finish(.gaveUp(remaining), reason: reason, generation: gen)
                return
            }
            let hint: Hint = elapsed >= timing.powerCycleHintAfter ? .powerCycle
                : elapsed >= timing.wakeHintAfter ? .pressAKey : .none
            phase = .pulling(waitingFor: remaining, hint: hint)
            rounds += 1
            // The other Mac may have been asleep with them, and woken since
            // (the guide suggests waking it): ask again now and then.
            if reason == .user, peer.isLinked, clock.now - lastAsked >= timing.reaskEvery {
                lastAsked = clock.now
                if case let .reply(response, _) = await peer.send(.release, devices: remaining.map(\.address), known: nil,
                                                                  timeout: timing.peerTimeout) {
                    if Task.isCancelled || gen != generation { return }
                    for a in response.released { mode[a] = .pairFresh }
                    if !response.released.isEmpty { log.log("other Mac let go of \(response.released) when asked again") }
                }
                if Task.isCancelled || gen != generation { return }
            }
            for d in remaining {
                if Task.isCancelled || gen != generation { return }
                if bluetooth.state(of: d.address).isHere {
                    remaining.removeAll { $0 == d }
                    continue
                }
                let m = mode[d.address] ?? .pairFresh
                let r = await bluetooth.claim(d.address, mode: m, answerWithin: timing.answerWithin)
                if Task.isCancelled || gen != generation { return }
                switch r.outcome {
                case .connected:
                    log.log("\(d.name) connected in round \(rounds), \(String(format: "%.1f", clock.now - started)) s")
                    remaining.removeAll { $0 == d }
                case .noAnswer:
                    // The native reconnect failed: our record must be stale.
                    if m == .reconnect { mode[d.address] = .pairFresh }
                case .needsPIN:
                    log.log("\(d.name) asked for a PIN")
                    finish(.needsPIN(d), reason: reason, generation: gen)
                    return
                case .failed:
                    log.log("\(d.name): \(r.detail)")
                    if m == .reconnect { mode[d.address] = .pairFresh }
                }
            }
            wanted = remaining
            if remaining.isEmpty { break }
            let pause = (clock.now - started) < timing.fastWindow ? timing.roundPause : timing.watchPause(clock.now - started)
            do { try await sleeper.sleep(seconds: pause) } catch { return }
        }
        finish(.arrived(targets, seconds: clock.now - started), reason: reason, generation: gen)
    }

    private func finish(_ result: Result, reason: Reason, generation gen: Int) {
        guard gen == generation else { return }
        task = nil
        wanted = []
        phase = .idle
        lastResult = result
        onResult?(result, reason)
    }

    // MARK: - Let go

    /// Forget `devices` on this Mac. Cancels any pull first.
    @discardableResult
    public func release(_ devices: [ManagedDevice]) async -> [ManagedDevice] {
        await cancelAndWait()
        let pairedHere = devices.filter { bluetooth.state(of: $0.address).paired }
        guard !pairedHere.isEmpty else { return [] }
        phase = .releasing
        let result = await bluetooth.release(pairedHere.map(\.address))
        phase = .idle
        let released = pairedHere.filter { result?.released.contains($0.address) ?? false }
        let failed = pairedHere.filter { !released.contains($0) }
        log.log("released \(released.map(\.address)); failed \(failed.map(\.address))")
        lastResult = failed.isEmpty ? .released(released) : .releaseFailed(failed)
        return released
    }

    /// Let go here, then tell the other Mac to take them. If it can't be
    /// reached the devices are still free for whichever Mac pulls next.
    public func send(_ devices: [ManagedDevice]) async -> PeerSendResult {
        let released = await release(devices)
        let addresses = (released.isEmpty ? devices : released).map(\.address)
        return await peer.send(.take, devices: addresses, known: nil, timeout: timing.peerTimeout)
    }

    // MARK: - The other Mac asking

    public func handle(_ request: PeerRequest, devices managed: [ManagedDevice], myName: String, now: Double) async -> PeerResponse {
        // Addresses are normalised; anything else in a signed request is ignored.
        let asked = request.devices.compactMap(BluetoothAddress.normalize)
        var released: [String] = []
        switch request.op {
        case .hello, .status:
            break
        case .release:
            let targets = managed.filter { asked.contains($0.address) }
                + asked.filter { a in !managed.contains { $0.address == a } }.map { ManagedDevice(address: $0, name: $0, kind: .other) }
            log.log("other Mac asked us to let go of \(asked)")
            released = await release(targets).map(\.address)
        case .take:
            let targets = managed.filter { asked.contains($0.address) }
            if !targets.isEmpty { pull(targets, reason: .peerHandedOver) }
        }
        let held = managed.filter { bluetooth.state(of: $0.address).isHere }.map(\.address)
        return PeerResponse(re: request.id, ok: true, from: myName, ts: now, held: held, released: released,
                            claiming: wanted.map(\.address), known: request.op == .hello ? managed : nil)
    }
}
