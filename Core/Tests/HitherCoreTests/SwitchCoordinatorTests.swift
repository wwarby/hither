import Foundation
import Testing
@testable import HitherCore

@MainActor
struct SwitchCoordinatorTests {
    let clock = FakeClock()
    let bt: FakeBluetooth
    let peer = FakePeer()
    let log = TestLog()
    let coordinator: SwitchCoordinator
    var results: [SwitchCoordinator.Result] = []

    init() {
        bt = FakeBluetooth(clock: clock)
        peer.bluetooth = bt
        coordinator = SwitchCoordinator(bluetooth: bt, peer: peer, clock: clock, sleeper: FakeSleeper(clock: clock), log: log)
    }

    func pullAndWait(_ devices: [ManagedDevice], reason: SwitchCoordinator.Reason = .user) async -> SwitchCoordinator.Result? {
        coordinator.pull(devices, reason: reason)
        await coordinator.waitForCurrentWork()
        return coordinator.lastResult
    }

    func heldThere(_ d: ManagedDevice) {
        bt.devices[d.address] = .init(owner: .there, recordHere: false, connected: false)
        peer.heldThere.insert(d.address)
    }

    // MARK: Pulling

    @Test func pullFromAnAwakeOtherMacAsksItToLetGoThenPairs() async {
        heldThere(keyboard)
        let result = await pullAndWait([keyboard])
        #expect(peer.sent.first?.0 == .release)
        #expect(peer.sent.first?.1 == [keyboard.address])
        #expect(bt.claims.map(\.1) == [.pairFresh])
        guard case .arrived(let devices, let seconds)? = result else { Issue.record("\(String(describing: result))"); return }
        #expect(devices == [keyboard])
        #expect(seconds < 3)
        #expect(bt.state(of: keyboard.address).isHere)
        #expect(coordinator.phase == .idle)
        #expect(!coordinator.isBusy)
    }

    @Test func staleRecordHereIsReplacedWhenTheOtherMacLetGo() async {
        heldThere(keyboard)
        bt.devices[keyboard.address]!.recordHere = true  // left over from last time
        _ = await pullAndWait([keyboard])
        #expect(bt.claims.map(\.1) == [.pairFresh])
        #expect(bt.state(of: keyboard.address).isHere)
    }

    @Test func otherMacAsleepOrOffMeansItAlreadyLetGo() async {
        // The other Mac released on its way to sleep; it can't be reached.
        peer.reachable = false
        bt.devices[keyboard.address] = .init(owner: .nobody)
        let result = await pullAndWait([keyboard])
        #expect(peer.sent.map(\.0) == [.release])
        guard case .arrived? = result else { Issue.record("\(String(describing: result))"); return }
        #expect(bt.state(of: keyboard.address).isHere)
    }

    @Test func anOtherMacWokenDuringAPullIsAskedAgain() async {
        heldThere(keyboard)
        peer.asleepForSends = 1  // asleep with the keyboard at first
        let result = await pullAndWait([keyboard])
        guard case .arrived? = result else { Issue.record("\(String(describing: result))"); return }
        #expect(peer.sent.map(\.0) == [.release, .release])
        #expect(bt.state(of: keyboard.address).isHere)
    }

    @Test func ownRecordAndNoPeerTriesANativeReconnectFirst() async {
        peer.reachable = false
        bt.devices[keyboard.address] = .init(owner: .here, recordHere: true, connected: false)
        _ = await pullAndWait([keyboard])
        #expect(bt.claims.map(\.1) == [.reconnect])
        #expect(bt.state(of: keyboard.address).isHere)
    }

    @Test func failedNativeReconnectFallsBackToAFreshPairing() async {
        peer.reachable = false
        // Our record is stale: the device was paired elsewhere and let go.
        bt.devices[keyboard.address] = .init(owner: .nobody, recordHere: true, connected: false)
        _ = await pullAndWait([keyboard])
        #expect(bt.claims.map(\.1) == [.reconnect, .pairFresh])
        #expect(bt.state(of: keyboard.address).isHere)
    }

    @Test func alreadyHereDoesNothing() async {
        bt.devices[keyboard.address] = .init(owner: .here, recordHere: true, connected: true)
        let result = await pullAndWait([keyboard])
        #expect(result == .alreadyHere)
        #expect(peer.sent.isEmpty)
        #expect(bt.claims.isEmpty)
    }

    @Test func unlinkedPullSkipsThePeer() async {
        peer.isLinked = false
        bt.devices[keyboard.address] = .init(owner: .nobody)
        _ = await pullAndWait([keyboard])
        #expect(peer.sent.isEmpty)
        #expect(bt.state(of: keyboard.address).isHere)
    }

    @Test func asleepDeviceGetsHintsAndArrivesWhenWoken() async {
        bt.devices[keyboard.address] = .init(owner: .nobody, awake: false)
        var hints: [SwitchCoordinator.Hint] = []
        coordinator.onChange = { [coordinator] in
            if case let .pulling(_, hint) = coordinator.phase, hints.last != hint { hints.append(hint) }
        }
        bt.onClaim = { [bt, clock] address in
            if clock.now > 1030 { bt.devices[address]!.awake = true }  // the owner pressed a key
        }
        let result = await pullAndWait([keyboard])
        #expect(hints == [.none, .pressAKey, .powerCycle])
        guard case .arrived(_, let seconds)? = result else { Issue.record("\(String(describing: result))"); return }
        #expect(seconds > 25 && seconds < 40)
    }

    @Test func givesUpAfterWatchingLongEnough() async {
        bt.devices[keyboard.address] = .init(owner: .nobody, awake: false)
        let result = await pullAndWait([keyboard])
        #expect(result == .gaveUp([keyboard]))
        #expect(clock.now - 1000 >= coordinator.timing.watchFor)
        // Slower rounds once the fast window is over: far fewer attempts
        // than fast rounds for the whole time would make.
        #expect(bt.claims.count < 400)
        #expect(bt.claims.count > 50)
    }

    @Test func oneSleepingDeviceDoesNotHoldUpTheOther() async {
        bt.devices[keyboard.address] = .init(owner: .nobody, awake: true)
        bt.devices[mouse.address] = .init(owner: .nobody, awake: false)
        coordinator.pull([keyboard, mouse], reason: .user)
        // Let a few rounds run, then check the keyboard is already here.
        while bt.claims.count < 4 { await Task.yield() }
        #expect(bt.state(of: keyboard.address).isHere)
        bt.devices[mouse.address]!.awake = true
        await coordinator.waitForCurrentWork()
        #expect(bt.state(of: mouse.address).isHere)
        guard case .arrived(let devices, _)? = coordinator.lastResult else { Issue.record("not arrived"); return }
        #expect(Set(devices) == [keyboard, mouse])
    }

    @Test func deviceAskingForAPINStopsThePull() async {
        bt.devices[keyboard.address] = .init(owner: .nobody, asksForPIN: true)
        let result = await pullAndWait([keyboard])
        #expect(result == .needsPIN(keyboard))
    }

    @Test func cancelStopsPagingAndReportsCancelled() async {
        bt.devices[keyboard.address] = .init(owner: .nobody, awake: false)
        coordinator.pull([keyboard], reason: .user)
        while bt.claims.count < 2 { await Task.yield() }
        await coordinator.cancelAndWait()
        let count = bt.claims.count
        for _ in 0..<20 { await Task.yield() }
        #expect(bt.claims.count == count)
        #expect(coordinator.lastResult == .cancelled)
        #expect(coordinator.phase == .idle)
    }

    @Test func aNewPullReplacesTheOldOne() async {
        bt.devices[keyboard.address] = .init(owner: .nobody, awake: false)
        bt.devices[mouse.address] = .init(owner: .nobody, awake: true)
        coordinator.pull([keyboard], reason: .user)
        while bt.claims.count < 1 { await Task.yield() }
        coordinator.pull([mouse], reason: .user)
        await coordinator.waitForCurrentWork()
        guard case .arrived(let devices, _)? = coordinator.lastResult else { Issue.record("not arrived"); return }
        #expect(devices == [mouse])
    }

    // MARK: Waking

    @Test func wakeNeverTakesWhatTheOtherMacIsUsing() async {
        heldThere(keyboard)
        bt.devices[mouse.address] = .init(owner: .nobody)
        let result = await pullAndWait([keyboard, mouse], reason: .wake)
        #expect(peer.sent.map(\.0) == [.status])
        #expect(peer.heldThere.contains(keyboard.address))
        guard case .arrived(let devices, _)? = result else { Issue.record("\(String(describing: result))"); return }
        #expect(devices == [mouse])
        #expect(!bt.claims.contains { $0.0 == keyboard.address })
    }

    @Test func wakeLeavesDevicesTheOtherMacIsClaiming() async {
        bt.devices[keyboard.address] = .init(owner: .nobody)
        peer.claimingThere = [keyboard.address]
        let result = await pullAndWait([keyboard], reason: .wake)
        #expect(result == .alreadyHere)
        #expect(bt.claims.isEmpty)
    }

    @Test func handedOverDevicesAreTakenWithoutAskingBack() async {
        bt.devices[keyboard.address] = .init(owner: .nobody, recordHere: true)
        _ = await pullAndWait([keyboard], reason: .peerHandedOver)
        #expect(peer.sent.isEmpty)
        #expect(bt.claims.map(\.1) == [.pairFresh])
    }

    // MARK: Letting go

    @Test func releaseForgetsOnlyWhatIsPairedHere() async {
        bt.devices[keyboard.address] = .init(owner: .here, recordHere: true, connected: true)
        let released = await coordinator.release([keyboard, mouse])
        #expect(released == [keyboard])
        #expect(bt.releases == [[keyboard.address]])
        #expect(coordinator.lastResult == .released([keyboard]))
        #expect(!bt.state(of: keyboard.address).paired)
    }

    @Test func releaseFailureIsReported() async {
        bt.devices[keyboard.address] = .init(owner: .here, recordHere: true, connected: true)
        bt.releaseWorks = false
        _ = await coordinator.release([keyboard])
        #expect(coordinator.lastResult == .releaseFailed([keyboard]))
    }

    @Test func releaseCancelsAPullFirst() async {
        bt.devices[keyboard.address] = .init(owner: .nobody, awake: false)
        coordinator.pull([keyboard], reason: .user)
        while bt.claims.count < 1 { await Task.yield() }
        _ = await coordinator.release([keyboard])
        #expect(!coordinator.isBusy)
        let count = bt.claims.count
        for _ in 0..<20 { await Task.yield() }
        #expect(bt.claims.count == count)
    }

    @Test func sendLetsGoThenTellsTheOtherMacToTake() async {
        bt.devices[keyboard.address] = .init(owner: .here, recordHere: true, connected: true)
        let result = await coordinator.send([keyboard])
        #expect(peer.sent.map(\.0) == [.take])
        #expect(peer.sent.first?.1 == [keyboard.address])
        guard case .reply = result else { Issue.record("no reply"); return }
        #expect(!bt.state(of: keyboard.address).paired)
    }

    // MARK: The other Mac asking

    @Test func releaseRequestLetsGoAndSaysSo() async {
        bt.devices[keyboard.address] = .init(owner: .here, recordHere: true, connected: true)
        let request = PeerRequest(op: .release, devices: [keyboard.address.uppercased()], from: "Work Mac", ts: 5)
        let response = await coordinator.handle(request, devices: [keyboard], myName: "Air", now: 6)
        #expect(response.re == request.id)
        #expect(response.released == [keyboard.address])
        #expect(response.held.isEmpty)
        #expect(response.from == "Air")
        #expect(!bt.state(of: keyboard.address).paired)
    }

    @Test func releaseRequestStopsOurOwnPull() async {
        bt.devices[keyboard.address] = .init(owner: .nobody, awake: false)
        coordinator.pull([keyboard], reason: .user)
        while bt.claims.count < 1 { await Task.yield() }
        let request = PeerRequest(op: .release, devices: [keyboard.address], from: "Work Mac", ts: 5)
        let response = await coordinator.handle(request, devices: [keyboard], myName: "Air", now: 6)
        #expect(response.claiming.isEmpty)
        #expect(!coordinator.isBusy)
    }

    @Test func statusReportsHeldAndClaiming() async {
        bt.devices[keyboard.address] = .init(owner: .here, recordHere: true, connected: true)
        bt.devices[mouse.address] = .init(owner: .nobody, awake: false)
        coordinator.pull([mouse], reason: .user)
        while bt.claims.count < 1 { await Task.yield() }
        let response = await coordinator.handle(PeerRequest(op: .status, from: "W", ts: 1), devices: [keyboard, mouse], myName: "Air", now: 1)
        #expect(response.held == [keyboard.address])
        #expect(response.claiming == [mouse.address])
        #expect(response.known == nil)
        coordinator.cancel()
    }

    @Test func helloSharesTheDeviceList() async {
        let response = await coordinator.handle(PeerRequest(op: .hello, from: "W", ts: 1), devices: [keyboard], myName: "Air", now: 1)
        #expect(response.known == [keyboard])
    }

    @Test func takeRequestStartsAPull() async {
        bt.devices[keyboard.address] = .init(owner: .nobody)
        _ = await coordinator.handle(PeerRequest(op: .take, devices: [keyboard.address], from: "W", ts: 1), devices: [keyboard], myName: "Air", now: 1)
        await coordinator.waitForCurrentWork()
        #expect(bt.state(of: keyboard.address).isHere)
        #expect(peer.sent.isEmpty)
    }

    @Test func takeRequestForUnknownDevicesIsIgnored() async {
        _ = await coordinator.handle(PeerRequest(op: .take, devices: ["11-22-33-44-55-66"], from: "W", ts: 1), devices: [keyboard], myName: "Air", now: 1)
        #expect(!coordinator.isBusy)
    }
}
