import Foundation

/// What to tell the owner when a device won't come over by itself: an
/// ordered list of things to try, worded for what Hither knows about the
/// other Mac right now. Hither keeps trying while the owner works down it,
/// so every step ends with the device simply turning up.
///
/// The order follows what was measured (measured on hardware, see notes/manual-test-checklist.md): a
/// device that was just let go pairs within seconds; one left alone for
/// about 30 s stops answering until it's switched off and on; one still
/// held by another Mac within reach can only be freed by that Mac, or by
/// its cable, which pairs it to this Mac whatever any other Mac is doing.
///
/// Wording lives in Localizable.xcstrings (English text as the key). One
/// device and several get separate strings ("it"/"them"), so translations
/// don't have to splice pronouns.
public enum Troubleshooting {
    public struct Step: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case wake, otherMac, powerCycle, cable, settings }
        public let kind: Kind
        public let title: String
        public let detail: String
        public var id: String { kind.rawValue }
    }

    /// What Hither knows about the other Mac.
    public enum OtherMac: Equatable, Sendable {
        /// Not linked: Hither can't ask it anything.
        case notLinked
        /// Linked, but no answer: asleep, off, away or not running.
        case unreachable(name: String)
        /// Linked and answering, and says it still has these devices.
        case holds(name: String)
        /// Linked and answering, and doesn't have them.
        case doesNotHold(name: String)
    }

    /// `probablyQuiet`: the device has most likely been left alone for 30 s
    /// or more since a Mac let go of it. Then switching it off and on comes
    /// first and "press a key" is dropped: measured, a key press doesn't
    /// wake it by then.
    public static func steps(for devices: [ManagedDevice], otherMac: OtherMac, probablyQuiet: Bool = false) -> [Step] {
        let noun = devices.spokenListInSentence
        let one = devices.count == 1
        let isKeyboard = devices.contains { $0.kind == .keyboard }
        var steps: [Step] = []

        let powerCycleDetail: String = switch (one, isKeyboard) {
        case (true, true):
            String(localized: "Use the switch on the back edge, wait a moment, then press a key. After being let go for more than about 30 seconds, the \(noun) stops answering until it's restarted.", bundle: .module,
                   comment: "Troubleshooting step detail for a keyboard. Argument: the device in a sentence.")
        case (true, false):
            String(localized: "Use the switch on the underside, wait a moment, then click. After being let go for more than about 30 seconds, the \(noun) stops answering until it's restarted.", bundle: .module,
                   comment: "Troubleshooting step detail for a mouse or trackpad. Argument: the device in a sentence.")
        case (false, true):
            String(localized: "Use the switch on each: the keyboard's is on its back edge, the others' underneath. Wait a moment, then press a key. After being let go for more than about 30 seconds, the \(noun) stop answering until they're restarted.", bundle: .module,
                   comment: "Troubleshooting step detail for a keyboard and other devices. Argument: devices in a sentence, e.g. 'keyboard and mouse'.")
        case (false, false):
            String(localized: "Use the switch on the underside of each, wait a moment, then click. After being let go for more than about 30 seconds, the \(noun) stop answering until they're restarted.", bundle: .module,
                   comment: "Troubleshooting step detail for several mice or trackpads. Argument: devices in a sentence.")
        }
        let powerCycle = Step(
            kind: .powerCycle,
            title: String(localized: "Switch the \(noun) off and on", bundle: .module,
                          comment: "Troubleshooting step title. Argument: devices in a sentence, e.g. 'keyboard and mouse'."),
            detail: powerCycleDetail)
        if probablyQuiet {
            steps.append(powerCycle)
        } else {
            steps.append(Step(
                kind: .wake,
                title: isKeyboard
                    ? String(localized: "Press a key", bundle: .module, comment: "Troubleshooting step title: wake the keyboard.")
                    : String(localized: "Click or touch the \(noun)", bundle: .module,
                             comment: "Troubleshooting step title: wake a mouse or trackpad. Argument: devices in a sentence."),
                detail: String(localized: "Bluetooth devices doze off to save power, and only answer once they're woken.", bundle: .module,
                               comment: "Troubleshooting step detail for waking a device.")))
        }

        switch otherMac {
        case .holds(let name):
            steps.append(Step(
                kind: .otherMac,
                title: one
                    ? String(localized: "\(name) still has it", bundle: .module, comment: "Troubleshooting step title. Argument: the other Mac's name. One device.")
                    : String(localized: "\(name) still has them", bundle: .module, comment: "Troubleshooting step title. Argument: the other Mac's name. Several devices."),
                detail: String(localized: "Hither asked it to let go, and it didn't. On \(name), choose Let Go in Hither's menu.", bundle: .module,
                               comment: "Troubleshooting step detail. Argument: the other Mac's name. 'Let Go' is a menu item.")))
        case .notLinked:
            steps.append(Step(
                kind: .otherMac,
                title: one
                    ? String(localized: "Free it on your other Mac", bundle: .module, comment: "Troubleshooting step title. One device.")
                    : String(localized: "Free them on your other Mac", bundle: .module, comment: "Troubleshooting step title. Several devices."),
                detail: one
                    ? String(localized: "While another Mac has the \(noun), even asleep, the \(noun) ignores this one. If your other Mac is nearby, wake it and choose Let Go in Hither's menu there. If it's off or away, use the cable below. (Linking your Macs makes this automatic when both are awake.)", bundle: .module,
                             comment: "Troubleshooting step detail. Both arguments: the device in a sentence. 'Let Go' is a menu item.")
                    : String(localized: "While another Mac has the \(noun), even asleep, the \(noun) ignore this one. If your other Mac is nearby, wake it and choose Let Go in Hither's menu there. If it's off or away, use the cable below. (Linking your Macs makes this automatic when both are awake.)", bundle: .module,
                             comment: "Troubleshooting step detail. Both arguments: devices in a sentence. 'Let Go' is a menu item.")))
        case .unreachable(let name):
            steps.append(Step(
                kind: .otherMac,
                title: String(localized: "Is \(name) nearby?", bundle: .module, comment: "Troubleshooting step title. Argument: the other Mac's name."),
                detail: one
                    ? String(localized: "Hither can't reach it, so it's probably asleep, off or away, and may still have it. If it's nearby, open it or press a key on it to wake it: Hither then asks it to let go. If it's off or away, use the cable below.", bundle: .module,
                             comment: "Troubleshooting step detail about the other Mac. One device.")
                    : String(localized: "Hither can't reach it, so it's probably asleep, off or away, and may still have them. If it's nearby, open it or press a key on it to wake it: Hither then asks it to let go. If it's off or away, use the cable below.", bundle: .module,
                             comment: "Troubleshooting step detail about the other Mac. Several devices.")))
        case .doesNotHold:
            break
        }

        if !probablyQuiet { steps.append(powerCycle) }

        steps.append(Step(
            kind: .cable,
            title: one
                ? String(localized: "Plug it into this Mac with its cable", bundle: .module, comment: "Troubleshooting step title. One device.")
                : String(localized: "Plug them into this Mac with their cable", bundle: .module, comment: "Troubleshooting step title. Several devices."),
            detail: one
                ? String(localized: "A few seconds on the cable pairs the \(noun) with this Mac, whatever any other Mac is doing: even one that's asleep with it, switched off, or in a bag at work. Then unplug it.", bundle: .module,
                         comment: "Troubleshooting step detail. Argument: the device in a sentence. One device.")
                : String(localized: "A few seconds on the cable pairs the \(noun) with this Mac, whatever any other Mac is doing: even one that's asleep with them, switched off, or in a bag at work. Then unplug them.", bundle: .module,
                         comment: "Troubleshooting step detail. Argument: devices in a sentence. Several devices.")))

        steps.append(Step(
            kind: .settings,
            title: String(localized: "Still nothing?", bundle: .module, comment: "Troubleshooting last step title."),
            detail: one
                ? String(localized: "Open Bluetooth settings. If the \(noun) is listed, click Connect. If it isn't, switch it off and on and look under Nearby Devices.", bundle: .module,
                         comment: "Troubleshooting last step detail. Argument: the device in a sentence. 'Connect' and 'Nearby Devices' are System Settings labels.")
                : String(localized: "Open Bluetooth settings and click Connect beside each of the \(noun). If one isn't listed, switch it off and on and look under Nearby Devices.", bundle: .module,
                         comment: "Troubleshooting last step detail. Argument: devices in a sentence. 'Connect' and 'Nearby Devices' are System Settings labels.")))
        return steps
    }

    /// The line above the steps while Hither is still trying by itself. Once
    /// it has stopped, the status says to click Try Again instead, so there's
    /// no line: "keeps trying" would contradict it.
    public static func intro(isTrying: Bool) -> String? {
        isTrying
            ? String(localized: "Work down this list. Hither keeps trying the whole time, so there's nothing to click after each step.", bundle: .module,
                     comment: "Troubleshooting window, above the steps, while Hither is still trying to connect.")
            : nil
    }
}
