import Foundation
import Testing
@testable import HitherCore

struct AddressTests {
    @Test(arguments: [
        ("AA:BB:CC:DD:EE:FF", "aa-bb-cc-dd-ee-ff"),
        ("aa-bb-cc-dd-ee-ff", "aa-bb-cc-dd-ee-ff"),
        (" 01-23-45-67-89-ab ", "01-23-45-67-89-ab"),
        ("0123456789AB", "01-23-45-67-89-ab"),
    ])
    func normalises(raw: String, expected: String) {
        #expect(BluetoothAddress.normalize(raw) == expected)
    }

    @Test(arguments: ["", "aa:bb", "aa:bb:cc:dd:ee:gg", "aa:bb:cc:dd:ee:ff:00", "aa;bb;cc;dd;ee;ff", "$(rm -rf)"])
    func rejects(raw: String) {
        #expect(BluetoothAddress.normalize(raw) == nil)
    }
}

struct DeviceKindTests {
    // Class of Device: major 0x05 (peripheral) << 8, minor << 2.
    static func cod(_ minor: UInt32) -> UInt32 { (0x05 << 8) | (minor << 2) }

    @Test func classifiesFromClassOfDevice() {
        #expect(DeviceInfo(address: "aa:bb:cc:dd:ee:01", name: "William's thing", paired: true, connected: true, classOfDevice: Self.cod(0x10)).kind == .keyboard)
        #expect(DeviceInfo(address: "aa:bb:cc:dd:ee:01", name: "Thing", paired: true, connected: true, classOfDevice: Self.cod(0x20)).kind == .mouse)
        #expect(DeviceInfo(address: "aa:bb:cc:dd:ee:01", name: "Thing", paired: true, connected: true, classOfDevice: Self.cod(0x30)).kind == .keyboard)
        #expect(DeviceInfo(address: "aa:bb:cc:dd:ee:01", name: "Magic Trackpad", paired: true, connected: true, classOfDevice: Self.cod(0x20)).kind == .trackpad)
    }

    @Test func classifiesFromNameWithoutClass() {
        #expect(DeviceInfo(address: "aa:bb:cc:dd:ee:01", name: "Magic Keyboard with Touch ID", paired: true, connected: false).kind == .keyboard)
        #expect(DeviceInfo(address: "aa:bb:cc:dd:ee:01", name: "Magic Mouse", paired: true, connected: false).kind == .mouse)
        #expect(DeviceInfo(address: "aa:bb:cc:dd:ee:01", name: "AirPods Pro", paired: true, connected: false).kind == .other)
    }

    @Test func appleInputDevicesOnly() {
        let apple = DeviceInfo(address: "aa:bb:cc:dd:ee:01", name: "Keys", paired: true, connected: true, classOfDevice: Self.cod(0x10), vendorID: 0x004C)
        let hp = DeviceInfo(address: "aa:bb:cc:dd:ee:02", name: "HP 420/425 BT Mouse", paired: true, connected: false, classOfDevice: Self.cod(0x20), vendorID: 0x03F0)
        let airpods = DeviceInfo(address: "aa:bb:cc:dd:ee:03", name: "AirPods Pro 3", paired: true, connected: false, vendorID: 0x004C)
        let unknownMagic = DeviceInfo(address: "aa:bb:cc:dd:ee:04", name: "Magic Keyboard", paired: true, connected: false)
        let unknownOther = DeviceInfo(address: "aa:bb:cc:dd:ee:05", name: "Keyboard K380", paired: true, connected: false)
        #expect(apple.isAppleInputDevice)
        #expect(!hp.isAppleInputDevice)
        #expect(!airpods.isAppleInputDevice)
        #expect(unknownMagic.isAppleInputDevice)
        #expect(!unknownOther.isAppleInputDevice)
    }

    @Test func spokenLists() {
        #expect([ManagedDevice]().spokenList == "Nothing")
        #expect([keyboard].spokenList == "Keyboard")
        #expect([mouse, keyboard].spokenList == "Keyboard and Mouse")
        let pad = ManagedDevice(address: "aa-bb-cc-dd-ee-03", name: "Pad", kind: .trackpad)
        #expect([pad, mouse, keyboard].spokenList == "Keyboard, Mouse and Trackpad")
        #expect([pad, mouse, keyboard].spokenListInSentence == "keyboard, mouse and trackpad")
        #expect([mouse, mouse].spokenListInSentence == "mouse")
    }

    @Test func untestedKindsAreMarkedInTheirName() {
        #expect(keyboard.displayName == "Magic Keyboard")
        #expect(ManagedDevice(address: "aa-bb-cc-dd-ee-03", name: "Pad", kind: .trackpad).displayName == "Pad (untested)")
    }
}

struct SettingsTests {
    @Test func defaultsAndTolerantDecoding() throws {
        let s = try JSONDecoder().decode(HitherSettings.self, from: Data("{}".utf8))
        #expect(s == HitherSettings())
        #expect(!s.letGoWhenAsleep)
        let t = try JSONDecoder().decode(HitherSettings.self, from: Data(#"{"letGoOnSleep":true,"devices":"junk"}"#.utf8))
        #expect(t.letGoWhenAsleep)
        // The old key (default on) is ignored: everyone starts with it off.
        let old = try JSONDecoder().decode(HitherSettings.self, from: Data(#"{"letGoWhenAsleep":true}"#.utf8))
        #expect(!old.letGoWhenAsleep)
        #expect(t.devices.isEmpty)
    }

    @Test func roundTrips() throws {
        var s = HitherSettings()
        s.devices = [keyboard]
        s.ignored = ["11-22-33-44-55-66"]
        let back = try JSONDecoder().decode(HitherSettings.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }

    @Test func sanitizeDropsBadAndDuplicateEntries() {
        var s = HitherSettings()
        s.devices = [keyboard, ManagedDevice(address: "AA:BB:CC:DD:EE:01", name: "dup", kind: .keyboard),
                     ManagedDevice(address: "nonsense", name: "bad", kind: .mouse), mouse,
                     ManagedDevice(address: "aa-bb-cc-dd-ee-09", name: "second keyboard", kind: .keyboard)]
        s.ignored = ["AA:BB:CC:DD:EE:07", "aa-bb-cc-dd-ee-07", "bad"]
        let clean = s.sanitized()
        #expect(clean.devices == [keyboard, mouse])
        #expect(clean.ignored == ["aa-bb-cc-dd-ee-07"])
    }

    @Test func adoptsOneAppleDeviceOfEachKindAndRespectsIgnored() {
        var s = HitherSettings()
        let cod = DeviceKindTests.cod(0x10)
        let seen = [
            DeviceInfo(address: "aa-bb-cc-dd-ee-01", name: "Magic Keyboard", paired: true, connected: true, classOfDevice: cod, vendorID: 0x4C),
            DeviceInfo(address: "aa-bb-cc-dd-ee-08", name: "Another Magic Keyboard", paired: true, connected: false, classOfDevice: cod, vendorID: 0x4C),
            DeviceInfo(address: "aa-bb-cc-dd-ee-02", name: "Magic Mouse", paired: true, connected: false, vendorID: 0x4C),
            DeviceInfo(address: "da-23-fd-9b-2a-f8", name: "HP 420/425 BT Mouse", paired: true, connected: false, vendorID: 0x3F0),
        ]
        s.ignored = ["aa-bb-cc-dd-ee-02"]
        let changed1 = s.adopt(seen)
        #expect(changed1)
        #expect(s.devices.map(\.address) == ["aa-bb-cc-dd-ee-01"])
        let changed2 = s.adopt(seen)
        #expect(!changed2)
    }

    @Test func adoptFollowsRenames() {
        var s = HitherSettings()
        s.devices = [keyboard]
        let renamed = DeviceInfo(address: keyboard.address, name: "Desk Keyboard", paired: true, connected: true, vendorID: 0x4C)
        let changed3 = s.adopt([renamed])
        #expect(changed3)
        #expect(s.devices.first?.name == "Desk Keyboard")
    }

    /// Every spelling of "no name" macOS or an earlier Hither can give.
    static let nameless = ["", " ", "aa-bb-cc-dd-ee-01", "AA-BB-CC-DD-EE-01", "AA:BB:CC:DD:EE:01"]

    @Test(arguments: nameless)
    func adoptKeepsTheSavedNameWhenBluetoothHasNone(name: String) {
        var s = HitherSettings()
        s.devices = [keyboard]
        let changed = s.adopt([DeviceInfo(address: keyboard.address, name: name, paired: true, connected: true, vendorID: 0x4C)])
        #expect(!changed)
        #expect(s.devices == [keyboard])
    }

    @Test(arguments: nameless)
    func adoptReplacesASavedAddressOnceTheNameIsKnown(saved: String) {
        var s = HitherSettings()
        s.devices = [ManagedDevice(address: keyboard.address, name: saved, kind: .keyboard)]
        let changed = s.adopt([DeviceInfo(address: keyboard.address, name: keyboard.name, paired: true, connected: true, vendorID: 0x4C)])
        #expect(changed)
        #expect(s.devices == [keyboard])
    }

    @Test(arguments: nameless)
    func aDeviceWithoutANameIsShownByItsKind(name: String) {
        let d = ManagedDevice(address: keyboard.address, name: name, kind: .keyboard)
        #expect(d.displayName == "Keyboard")
        #expect(StatusText.line(for: d, .here) == "Keyboard: on this Mac")
        #expect(ManagedDevice(address: d.address, name: name, kind: .trackpad).displayName == "Trackpad (untested)")
    }

    @Test func mergeTakesThePeersNameOnlyWhenThisMacHasNone() {
        var s = HitherSettings()
        s.devices = [ManagedDevice(address: keyboard.address, name: "AA:BB:CC:DD:EE:01", kind: .keyboard)]
        let healed = s.merge(fromPeer: [keyboard])
        #expect(healed)
        #expect(s.devices == [keyboard])
        let again = s.merge(fromPeer: [ManagedDevice(address: keyboard.address, name: "Theirs", kind: .keyboard)])
        #expect(!again)
        let nameless = s.merge(fromPeer: [ManagedDevice(address: keyboard.address, name: "AA:BB:CC:DD:EE:01", kind: .keyboard)])
        #expect(!nameless)
        #expect(s.devices == [keyboard])
    }

    @Test func mergeTakesThePeersDevicesItDoesNotKnow() {
        var s = HitherSettings()
        let changed4 = s.merge(fromPeer: [keyboard, mouse])
        #expect(changed4)
        #expect(s.devices == [keyboard, mouse])
        let changed5 = s.merge(fromPeer: [keyboard])
        #expect(!changed5)
        var t = HitherSettings()
        t.ignored = [mouse.address]
        t.merge(fromPeer: [mouse, ManagedDevice(address: "bad", name: "x", kind: .trackpad)])
        #expect(t.devices.isEmpty)
    }

    @Test func setManagedReplacesTheSameKindAndRemembersOptOuts() {
        var s = HitherSettings()
        s.setManaged(mouse, true)
        s.setManaged(keyboard, true)
        #expect(s.devices == [keyboard, mouse])
        let other = ManagedDevice(address: "aa-bb-cc-dd-ee-09", name: "Other", kind: .keyboard)
        s.setManaged(other, true)
        #expect(s.devices == [other, mouse])
        s.setManaged(mouse, false)
        #expect(s.devices == [other])
        #expect(s.ignored == [mouse.address])
        s.setManaged(mouse, true)
        #expect(s.ignored.isEmpty)
    }
}

struct PowerPolicyTests {
    var settings: HitherSettings {
        var s = HitherSettings()
        s.devices = [keyboard, mouse]
        s.letGoWhenAsleep = true
        return s
    }

    @Test func letsGoOfEverythingPairedOnSleepAndPowerOff() {
        #expect(PowerPolicy.letGo(on: .sleep, settings: settings, lid: .open, pairedHere: [keyboard]) == [keyboard])
        #expect(PowerPolicy.letGo(on: .sleep, settings: settings, lid: LidState(closed: true, causesSleep: true), pairedHere: [keyboard, mouse]) == [keyboard, mouse])
        #expect(PowerPolicy.letGo(on: .powerOff, settings: settings, lid: .open, pairedHere: [keyboard]) == [keyboard])
    }

    @Test func keepsTheKeyboardInClamshellModeSoItCanWakeTheMac() {
        let clamshell = LidState(closed: true, causesSleep: false)
        #expect(PowerPolicy.letGo(on: .sleep, settings: settings, lid: clamshell, pairedHere: [keyboard]).isEmpty)
        #expect(PowerPolicy.letGo(on: .powerOff, settings: settings, lid: clamshell, pairedHere: [keyboard]) == [keyboard])
    }

    @Test func respectsTheSettingAndNothingPaired() {
        var s = settings
        s.letGoWhenAsleep = false
        #expect(PowerPolicy.letGo(on: .sleep, settings: s, lid: .open, pairedHere: [keyboard]).isEmpty)
        #expect(PowerPolicy.letGo(on: .sleep, settings: settings, lid: .open, pairedHere: []).isEmpty)
    }

    @Test func takesBackOnlyWhatIsStillManaged() {
        var s = settings
        s.devices = [keyboard]
        #expect(PowerPolicy.takeBack(letGo: [keyboard, mouse], settings: s) == [keyboard])
    }
}

struct StatusTextTests {
    @Test func whereabouts() {
        #expect(StatusText.whereabouts(of: keyboard, local: .init(paired: true, connected: true), peerHeld: nil, peerName: nil) == .here)
        #expect(StatusText.whereabouts(of: keyboard, local: .init(paired: true, connected: false), peerHeld: [keyboard.address], peerName: "Work") == .otherMac("Work"))
        #expect(StatusText.whereabouts(of: keyboard, local: .init(paired: false, connected: false), peerHeld: nil, peerName: "Work") == .notConnected)
    }

    @Test func lines() {
        #expect(StatusText.line(for: keyboard, .here) == "Magic Keyboard: on this Mac")
        #expect(StatusText.line(for: mouse, .otherMac(nil)) == "Magic Mouse: on your other Mac")
        #expect(StatusText.line(for: keyboard, .otherMac("Work Mac")) == "Magic Keyboard: on Work Mac")
        #expect(StatusText.line(for: keyboard, .notConnected) == "Magic Keyboard: not connected")
    }

    @Test func bringChoices() {
        #expect(StatusText.bringChoices([]).isEmpty)
        #expect(StatusText.bringChoices([keyboard]).map(\.title) == ["Bring Keyboard Here"])
        let both = StatusText.bringChoices([mouse, keyboard])
        #expect(both.map(\.title) == ["Bring Both Here", "Bring Keyboard Here", "Bring Mouse Here"])
        #expect(both[0].devices == [keyboard, mouse])
        #expect(both[1].devices == [keyboard])
        #expect(both[2].devices == [mouse])
        let pad = ManagedDevice(address: "aa-bb-cc-dd-ee-03", name: "Magic Trackpad", kind: .trackpad)
        #expect(StatusText.bringChoices([keyboard, mouse, pad]).first?.title == "Bring All Here")
        let second = ManagedDevice(address: "aa-bb-cc-dd-ee-04", name: "Office Keyboard", kind: .keyboard)
        #expect(StatusText.bringChoices([keyboard, second]).map(\.title)
                == ["Bring Both Here", "Bring Magic Keyboard Here", "Bring Office Keyboard Here"])
    }

    @Test func mouseIsSupported() {
        #expect(DeviceKind.keyboard.isTested && DeviceKind.mouse.isTested)
        #expect(!DeviceKind.trackpad.isTested)
        #expect(StatusText.line(for: ManagedDevice(address: "aa-bb-cc-dd-ee-03", name: "Magic Trackpad", kind: .trackpad), .here)
                == "Magic Trackpad (untested): on this Mac")
    }

    @Test func progress() {
        #expect(StatusText.progress(.idle, peerName: nil) == nil)
        #expect(StatusText.progress(.askingPeer, peerName: "Work Mac") == "Asking Work Mac to let go…")
        #expect(StatusText.progress(.pulling(waitingFor: [keyboard], hint: .none), peerName: nil) == "Connecting keyboard…")
        #expect(StatusText.progress(.pulling(waitingFor: [keyboard], hint: .pressAKey), peerName: nil) == "Press a key on the keyboard to wake it")
        #expect(StatusText.progress(.pulling(waitingFor: [mouse], hint: .pressAKey), peerName: nil) == "Click the mouse to wake it")
        let pad = ManagedDevice(address: "aa-bb-cc-dd-ee-03", name: "Pad", kind: .trackpad)
        #expect(StatusText.progress(.pulling(waitingFor: [mouse, pad], hint: .pressAKey), peerName: nil) == "Click the mouse and trackpad to wake them")
        #expect(StatusText.progress(.pulling(waitingFor: [keyboard], hint: .powerCycle), peerName: nil) == "Still waiting. Switch the keyboard off and on")
        #expect(StatusText.progress(.releasing, peerName: nil) == "Letting go…")
    }

    @Test func results() {
        #expect(StatusText.result(.arrived([keyboard], seconds: 2.345)) == "Keyboard connected in 2.3 s")
        #expect(StatusText.result(.gaveUp([keyboard])) == "Keyboard didn't answer")
        #expect(StatusText.result(.released([keyboard])) == "Let go of keyboard")
        #expect(StatusText.result(.released([])) == nil)
        #expect(StatusText.result(.releaseFailed([keyboard])) == "Couldn't let go of keyboard")
        #expect(StatusText.result(.needsPIN(keyboard))?.contains("PIN") == true)
        #expect(StatusText.result(.cancelled) == nil)
        #expect(StatusText.result(nil) == nil)
    }
}

struct HelperProtocolTests {
    @Test func commandsRoundTrip() {
        let commands: [HelperCommand] = [
            .list(extra: []), .list(extra: [keyboard.address]),
            .release([keyboard.address, mouse.address]),
            .claim(address: keyboard.address, mode: .reconnect, answerWithin: 4),
            .claim(address: keyboard.address, mode: .pairFresh, answerWithin: 2.5),
        ]
        for c in commands { #expect(HelperCommand.parse(c.arguments) == c) }
    }

    @Test func parsesHumanInput() {
        #expect(HelperCommand.parse(["claim", "AA:BB:CC:DD:EE:01"]) == .claim(address: keyboard.address, mode: .pairFresh, answerWithin: 4))
        #expect(HelperCommand.parse(["release", "AA:BB:CC:DD:EE:01"]) == .release([keyboard.address]))
    }

    @Test(arguments: [[String](), ["frobnicate"], ["release"], ["release", "nope"], ["claim"], ["claim", "x"],
                      ["claim", "aa:bb:cc:dd:ee:01", "--mode"], ["claim", "aa:bb:cc:dd:ee:01", "--mode", "steal"],
                      ["claim", "aa:bb:cc:dd:ee:01", "--answer-within", "0"], ["claim", "aa:bb:cc:dd:ee:01", "--answer-within", "999"],
                      ["claim", "aa:bb:cc:dd:ee:01", "--bogus", "1"], ["list", "nope"]])
    func rejectsBadInput(args: [String]) {
        #expect(HelperCommand.parse(args) == nil)
    }

    @Test(arguments: [(Int32(0x02), ClaimOutcome.noAnswer), (0x04, .noAnswer), (0x05, .noAnswer),
                      (0x1F, .noAnswer), (-99, .noAnswer), (0x18, .failed), (0x06, .failed), (0, .connected)])
    func mapsPairingStatus(status: Int32, expected: ClaimOutcome) {
        #expect(ClaimOutcome.forPairingStatus(status, timeout: -99) == expected)
    }

    @Test func decodesTheLastJSONLine() {
        let result = HelperClaimResult(outcome: .connected, detail: "paired", milliseconds: 1234)
        let output = "2026-12-07 noise from a framework\n" + HelperJSON.encode(result) + "\n"
        #expect(HelperJSON.decodeLast(HelperClaimResult.self, from: output) == result)
        #expect(HelperJSON.decodeLast(HelperClaimResult.self, from: "garbage") == nil)
    }
}

struct InstallLocationTests {
    let legacy = "/Users/w/Library/Application Support/Hither/Hither.app"
    let apps = "/Applications"

    func decide(_ path: String, legacyExists: Bool = false, env: [String: String] = [:]) -> InstallLocation.Decision {
        InstallLocation.decide(bundlePath: path, legacyAppPath: legacy, applicationsDirectory: apps,
                               legacyExists: legacyExists, environment: env)
    }

    @Test func aLegacyCopyMovesItselfToApplications() {
        #expect(decide(legacy, legacyExists: true) == .moveToApplications(from: legacy, to: "/Applications/Hither.app"))
        #expect(decide(legacy + "/", legacyExists: true) == .moveToApplications(from: legacy, to: "/Applications/Hither.app"))
        #expect(InstallLocation.decide(bundlePath: legacy, legacyAppPath: legacy, applicationsDirectory: "/Users/w/Applications/",
                                       legacyExists: true, environment: [:])
                == .moveToApplications(from: legacy, to: "/Users/w/Applications/Hither.app"))
    }

    @Test func theApplicationsCopyRemovesALegacyCopy() {
        #expect(decide("/Applications/Hither.app", legacyExists: true) == .removeLegacy(legacy))
        #expect(decide("/Applications/Hither.app") == .stay)
    }

    @Test func otherCopiesStayWhereTheyAre() {
        // Standard install: nothing moves itself; you drag it to Applications.
        #expect(decide("/Volumes/Hither/Hither.app") == .stay)
        #expect(decide("/Users/w/Downloads/Hither.app") == .stay)
        #expect(decide("/private/var/folders/x/T/AppTranslocation/ABC/d/Hither.app") == .stay)
    }

    @Test func theInstalledCopyKnowsWhichCopyToWaitFor() {
        let args = ["/x/Hither"] + InstallLocation.relaunchArguments(pid: 4242)
        #expect(InstallLocation.relocatedFromPID(arguments: args) == 4242)
        #expect(InstallLocation.relocatedFromPID(arguments: ["/x/Hither"]) == nil)
        #expect(InstallLocation.relocatedFromPID(arguments: ["/x/Hither", InstallLocation.relocatedFromFlag]) == nil)
        #expect(InstallLocation.relocatedFromPID(arguments: ["/x/Hither", InstallLocation.relocatedFromFlag, "nope"]) == nil)
        #expect(InstallLocation.relocatedFromPID(arguments: ["/x/Hither", InstallLocation.relocatedFromFlag, "-3"]) == nil)
    }

    @Test func staysWhenBuiltOrToldTo() {
        #expect(decide("/Users/w/GIT/hither/scratch/DerivedData/Build/Products/Debug/Hither.app", legacyExists: true) == .stay)
        #expect(decide(legacy, legacyExists: true, env: ["HITHER_NO_RELOCATE": "1"]) == .stay)
        #expect(decide("/usr/local/bin/hither-bt", legacyExists: true) == .stay)
    }
}

struct TroubleshootingTests {
    @Test func severalDevicesGetPluralWording() {
        let detail = { (devices: [ManagedDevice], kind: Troubleshooting.Step.Kind) in
            Troubleshooting.steps(for: devices, otherMac: .notLinked).first { $0.kind == kind }?.detail ?? ""
        }
        let both = [keyboard, mouse]
        #expect(detail(both, .powerCycle).contains("the keyboard and mouse stop answering until they're restarted"))
        #expect(detail(both, .powerCycle).contains("the keyboard's is on its back edge"))
        #expect(detail(both, .otherMac).contains("the keyboard and mouse ignore this one"))
        #expect(detail(both, .settings) == "Open Bluetooth settings and click Connect beside each of the keyboard and mouse. If one isn't listed, switch it off and on and look under Nearby Devices.")
        let pad = ManagedDevice(address: "aa-bb-cc-dd-ee-03", name: "Pad", kind: .trackpad)
        #expect(detail([mouse, pad], .powerCycle).hasPrefix("Use the switch on the underside of each"))
        #expect(detail([mouse, pad], .powerCycle).contains("the mouse and trackpad stop answering"))
        // One device keeps the singular wording.
        #expect(detail([keyboard], .powerCycle).contains("the keyboard stops answering until it's restarted"))
        #expect(detail([keyboard], .otherMac).contains("the keyboard ignores this one"))
        #expect(detail([mouse], .settings).hasPrefix("Open Bluetooth settings. If the mouse is listed, click Connect."))
    }

    @Test func introOnlyPromisesTryingWhileHitherIsTrying() {
        #expect(Troubleshooting.intro(isTrying: true)?.contains("keeps trying") == true)
        #expect(Troubleshooting.intro(isTrying: false) == nil)
    }

    @Test func stepsFollowWhatHitherKnowsAboutTheOtherMac() {
        let kinds = { (o: Troubleshooting.OtherMac) in Troubleshooting.steps(for: [keyboard], otherMac: o).map(\.kind) }
        #expect(kinds(.notLinked) == [.wake, .otherMac, .powerCycle, .cable, .settings])
        #expect(kinds(.doesNotHold(name: "Work")) == [.wake, .powerCycle, .cable, .settings])
        let held = Troubleshooting.steps(for: [keyboard], otherMac: .holds(name: "Work"))
        #expect(held[1].title == "Work still has it")
        #expect(held[0].title == "Press a key")
        let both = Troubleshooting.steps(for: [keyboard, mouse], otherMac: .unreachable(name: "Work"))
        #expect(both[1].title == "Is Work nearby?")
        #expect(both[3].title == "Plug them into this Mac with their cable")
        #expect(Troubleshooting.steps(for: [mouse], otherMac: .notLinked)[0].title.hasPrefix("Click"))
    }

    @Test func aDeviceLeftAloneIsSwitchedOffAndOnFirst() {
        let kinds = { (o: Troubleshooting.OtherMac) in
            Troubleshooting.steps(for: [keyboard], otherMac: o, probablyQuiet: true).map(\.kind)
        }
        #expect(kinds(.doesNotHold(name: "Work")) == [.powerCycle, .cable, .settings])
        #expect(kinds(.unreachable(name: "Work")) == [.powerCycle, .otherMac, .cable, .settings])
        #expect(Troubleshooting.steps(for: [keyboard], otherMac: .notLinked, probablyQuiet: true)[0].title == "Switch the keyboard off and on")
    }
}
