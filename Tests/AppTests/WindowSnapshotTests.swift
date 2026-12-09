import Foundation
import HitherCore
import HitherSystem
import SwiftUI
import Testing

/// Every window in each state that looks different, light and dark, against
/// the references in Tests/Snapshots/. A failure means the window changed:
/// open the actual and diff images it names, and either fix the change or,
/// if it was meant, re-record (TEST_RUNNER_RECORD_SNAPSHOTS=1).
@MainActor
@Suite(.serialized)
struct WindowSnapshotTests {
    static let keyboard = ManagedDevice(address: "aa-bb-cc-dd-ee-01", name: "Magic Keyboard", kind: .keyboard)
    static let mouse = ManagedDevice(address: "aa-bb-cc-dd-ee-02", name: "Magic Mouse", kind: .mouse)
    static let code = LinkCode("7K3M-9QXP-2RTV-H4WZ")!
    static let otherMac = NearbyLink.Found(id: "work", name: "Work MacBook", check: "482 913", theyConfirmed: false)

    /// A controller that never starts: no Bluetooth, no helper, no network.
    /// Its link file and log go to a temporary folder.
    static func controller() -> AppController {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("hither-snapshots-\(ProcessInfo.processInfo.processIdentifier)")
        setenv("HITHER_HOME", home.path, 1)
        let controller = AppController(checksBluetoothPermission: false)
        Snapshot.keepAlive.append(controller)
        return controller
    }

    // MARK: Help Me Connect It…

    static let troubleshootWidth: CGFloat = 500

    func troubleshoot(_ name: String, stage: (AppController) -> Void) throws {
        let c = Self.controller()
        stage(c)
        try Snapshot.assertMatches(TroubleshootView(controller: c) {}, named: "troubleshoot-\(name)", width: Self.troubleshootWidth)
    }

    @Test func troubleshootTryingNotLinked() throws {
        try troubleshoot("trying-not-linked") {
            $0.stageForSnapshot(devices: [Self.keyboard], phase: .pulling(waitingFor: [Self.keyboard], hint: .pressAKey),
                                troubleDevices: [Self.keyboard])
        }
    }

    @Test func troubleshootOtherMacHoldsBoth() throws {
        try troubleshoot("other-mac-holds-both") {
            $0.stageForSnapshot(devices: [Self.keyboard, Self.mouse], phase: .pulling(waitingFor: [Self.keyboard, Self.mouse], hint: .none),
                                troubleDevices: [Self.keyboard, Self.mouse], isLinked: true, peerName: "Work MacBook",
                                peerVia: .network, peerHeld: [Self.keyboard.address, Self.mouse.address])
        }
    }

    @Test func troubleshootGaveUpOtherMacUnreachable() throws {
        try troubleshoot("gave-up-unreachable") {
            $0.stageForSnapshot(devices: [Self.keyboard], lastResult: .gaveUp([Self.keyboard]), troubleDevices: [Self.keyboard],
                                isLinked: true, peerName: "Work MacBook")
        }
    }

    @Test func troubleshootMouseStoppedTrying() throws {
        try troubleshoot("mouse-stopped") {
            $0.stageForSnapshot(devices: [Self.mouse], troubleDevices: [Self.mouse], isLinked: true, peerName: "Work MacBook",
                                peerVia: .bluetooth, peerHeld: [])
        }
    }

    @Test func troubleshootArrived() throws {
        try troubleshoot("arrived") {
            $0.stageForSnapshot(devices: [Self.keyboard], hereAddresses: [Self.keyboard.address],
                                lastResult: .arrived([Self.keyboard], seconds: 4.2), troubleDevices: [Self.keyboard])
        }
    }

    // MARK: Link Your Other Mac

    static let linkWidth: CGFloat = 460

    func link(_ name: String, mode: LinkView.Mode = .nearby, typed: String = "", attempt: LinkView.Attempt = .idle,
              stage: (AppController) -> Void = { $0.stageForSnapshot() }) throws {
        let c = Self.controller()
        stage(c)
        try Snapshot.assertMatches(LinkView(controller: c, mode: mode, typed: typed, attempt: attempt, live: false),
                                   named: "link-\(name)", width: Self.linkWidth)
    }

    @Test func linkNearbySearching() throws { try link("nearby-searching") }

    @Test func linkNearbyFound() throws {
        try link("nearby-found") { $0.stageForSnapshot(nearbyFound: [Self.otherMac]) }
    }

    @Test func linkNearbyConfirmedHere() throws {
        try link("nearby-confirmed-here") { $0.stageForSnapshot(nearbyFound: [Self.otherMac], nearbyConfirmed: Self.otherMac.id) }
    }

    /// A long name wraps under itself and the next step keeps its own full-width line.
    @Test func linkNearbyConfirmedHereLongName() throws {
        let long = NearbyLink.Found(id: "studio", name: "William's MacBook Pro (16-inch, Nov 2023)", check: "482 913", theyConfirmed: false)
        try link("nearby-confirmed-here-long-name") { $0.stageForSnapshot(nearbyFound: [long], nearbyConfirmed: long.id) }
    }

    @Test func linkNearbyConfirmedThere() throws {
        let theirs = NearbyLink.Found(id: "work", name: "Work MacBook", check: "482 913", theyConfirmed: true)
        try link("nearby-confirmed-there") { $0.stageForSnapshot(nearbyFound: [theirs]) }
    }

    @Test func linkNearbyLinking() throws {
        try link("nearby-linking") { $0.stageForSnapshot(nearbyFound: [Self.otherMac], nearbyOutcome: .linking("Work MacBook")) }
    }

    @Test func linkNearbyLinked() throws {
        try link("nearby-linked") {
            $0.stageForSnapshot(isLinked: true, peerName: "Work MacBook", nearbyOutcome: .linked("Work MacBook"))
        }
    }

    @Test func linkNearbyFailed() throws {
        try link("nearby-failed") { $0.stageForSnapshot(nearbyOutcome: .failed("Work MacBook")) }
    }

    @Test func linkChoose() throws { try link("choose", mode: .choose) }

    @Test func linkChooseWhenAlreadyLinked() throws {
        try link("choose-already-linked", mode: .choose) { $0.stageForSnapshot(isLinked: true, peerName: "Work MacBook", peerVia: .network) }
    }

    @Test func linkShowCodeWaiting() throws {
        try link("show-code-waiting", mode: .show(Self.code)) { $0.stageForSnapshot(isTryingCode: true) }
    }

    @Test func linkShowCodeLinked() throws {
        try link("show-code-linked", mode: .show(Self.code)) { $0.stageForSnapshot(isLinked: true, peerName: "Work MacBook") }
    }

    @Test func linkEnterCodeTyping() throws { try link("enter-typing", mode: .enter, typed: "7K3M-9QXP") }

    @Test func linkEnterCodeLooking() throws {
        try link("enter-looking", mode: .enter, typed: Self.code.description, attempt: .looking)
    }

    @Test func linkEnterCodeFailed() throws {
        try link("enter-failed", mode: .enter, typed: Self.code.description, attempt: .failed)
    }

    @Test func linkEnterCodeLinked() throws {
        try link("enter-linked", mode: .enter, typed: Self.code.description, attempt: .linked("Work MacBook"))
    }
}
