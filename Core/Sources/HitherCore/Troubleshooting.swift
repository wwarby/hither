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
        let noun = devices.spokenList.lowercased()
        let it = devices.count == 1 ? "it" : "them"
        let isKeyboard = devices.contains { $0.kind == .keyboard }
        var steps: [Step] = []

        let powerCycle = Step(kind: .powerCycle, title: "Switch the \(noun) off and on",
                              detail: "Use the switch on the \(isKeyboard ? "back edge" : "underside"), wait a moment, then \(isKeyboard ? "press a key" : "click"). After being let go for more than about 30 seconds, the \(noun) stops answering until it's restarted.")
        if probablyQuiet {
            steps.append(powerCycle)
        } else {
            steps.append(Step(kind: .wake,
                              title: isKeyboard ? "Press a key" : "Click or touch the \(noun)",
                              detail: "Bluetooth devices doze off to save power, and only answer once they're woken."))
        }

        switch otherMac {
        case .holds(let name):
            steps.append(Step(kind: .otherMac, title: "\(name) still has \(it)",
                              detail: "Hither asked it to let go, and it didn't. On \(name), choose Let Go in Hither's menu."))
        case .notLinked:
            steps.append(Step(kind: .otherMac, title: "Free \(it) on your other Mac",
                              detail: "While another Mac has the \(noun), even asleep, the \(noun) ignores this one. If your other Mac is nearby, wake it and choose Let Go in Hither's menu there. If it's off or away, use the cable below. (Linking your Macs makes this automatic when both are awake.)"))
        case .unreachable(let name):
            steps.append(Step(kind: .otherMac, title: "Is \(name) nearby?",
                              detail: "Hither can't reach it, so it's probably asleep, off or away, and may still have \(it). If it's nearby, open it or press a key on it to wake it: Hither then asks it to let go. If it's off or away, use the cable below."))
        case .doesNotHold:
            break
        }

        if !probablyQuiet { steps.append(powerCycle) }

        steps.append(Step(kind: .cable, title: "Plug \(it) into this Mac with \(devices.count == 1 ? "its" : "their") cable",
                          detail: "A few seconds on the cable pairs the \(noun) with this Mac, whatever any other Mac is doing: even one that's asleep with \(it), switched off, or in a bag at work. Then unplug \(it)."))

        steps.append(Step(kind: .settings, title: "Still nothing?",
                          detail: "Open Bluetooth settings. If the \(noun) is listed, click Connect. If it isn't, switch it off and on and look under Nearby Devices."))
        return steps
    }
}
