import Foundation

/// Menu wording, kept out of the view so it can be tested. The text lives in
/// Localizable.xcstrings (English text as the key).
public enum StatusText {
    public enum Whereabouts: Equatable, Sendable {
        case here
        case otherMac(String?)
        case notConnected
    }

    public static func whereabouts(of device: ManagedDevice, local: LocalState, peerHeld: Set<String>?, peerName: String?) -> Whereabouts {
        if local.isHere { return .here }
        if let peerHeld, peerHeld.contains(device.address) { return .otherMac(peerName) }
        return .notConnected
    }

    public static func line(for device: ManagedDevice, _ w: Whereabouts) -> String {
        let name = device.displayName
        switch w {
        case .here:
            return String(localized: "\(name): on this Mac", bundle: .module, comment: "Menu status line. Argument: device name.")
        case .otherMac(let mac?):
            return String(localized: "\(name): on \(mac)", bundle: .module, comment: "Menu status line. Arguments: device name, the other Mac's name.")
        case .otherMac(nil):
            return String(localized: "\(name): on your other Mac", bundle: .module, comment: "Menu status line. Argument: device name.")
        case .notConnected:
            return String(localized: "\(name): not connected", bundle: .module, comment: "Menu status line. Argument: device name.")
        }
    }

    /// One menu item that brings a set of devices to this Mac.
    public struct BringChoice: Equatable, Sendable, Identifiable {
        public let title: String
        public let devices: [ManagedDevice]
        public var id: String { title }
    }

    /// "Bring Keyboard Here" for one device. For several: one item each, then
    /// "Bring Both Here" (or "Bring All Here") first, as the usual choice.
    public static func bringChoices(_ away: [ManagedDevice]) -> [BringChoice] {
        let sorted = away.sorted { ($0.kind.sortOrder, $0.name) < ($1.kind.sortOrder, $1.name) }
        guard !sorted.isEmpty else { return [] }
        let nouns = sorted.map(\.kind.noun)
        let nounsAreUnique = Set(nouns).count == nouns.count
        let singles = sorted.map { d in
            let what = nounsAreUnique ? d.kind.noun : d.spokenName
            return BringChoice(title: String(localized: "Bring \(what) Here", bundle: .module,
                                             comment: "Menu item. Argument: a device type (Keyboard) or a device's name."),
                               devices: [d])
        }
        guard sorted.count > 1 else { return singles }
        let title = sorted.count == 2
            ? String(localized: "Bring Both Here", bundle: .module, comment: "Menu item: bring two devices to this Mac.")
            : String(localized: "Bring All Here", bundle: .module, comment: "Menu item: bring three or more devices to this Mac.")
        return [BringChoice(title: title, devices: sorted)] + singles
    }

    public static func progress(_ phase: SwitchCoordinator.Phase, peerName: String?) -> String? {
        switch phase {
        case .idle: return nil
        case .askingPeer:
            if let peerName {
                return String(localized: "Asking \(peerName) to let go…", bundle: .module, comment: "Menu progress. Argument: the other Mac's name.")
            }
            return String(localized: "Asking your other Mac to let go…", bundle: .module, comment: "Menu progress.")
        case .releasing:
            return String(localized: "Letting go…", bundle: .module, comment: "Menu progress: this Mac is releasing its devices.")
        case let .pulling(waiting, hint):
            let noun = waiting.spokenListInSentence
            switch hint {
            case .none:
                return String(localized: "Connecting \(noun)…", bundle: .module, comment: "Menu progress. Argument: devices in a sentence.")
            case .pressAKey:
                return waiting.contains { $0.kind == .keyboard }
                    ? String(localized: "Press a key on the keyboard to wake it", bundle: .module, comment: "Menu hint while connecting.")
                    : waiting.count == 1
                        ? String(localized: "Click the \(noun) to wake it", bundle: .module, comment: "Menu hint while connecting. Argument: the device in a sentence.")
                        : String(localized: "Click the \(noun) to wake them", bundle: .module, comment: "Menu hint while connecting. Argument: devices in a sentence.")
            case .powerCycle:
                return String(localized: "Still waiting. Switch the \(noun) off and on", bundle: .module,
                              comment: "Menu hint while connecting. Argument: devices in a sentence.")
            }
        }
    }

    public static func result(_ result: SwitchCoordinator.Result?) -> String? {
        switch result {
        case nil, .cancelled?, .alreadyHere?: return nil
        case let .arrived(devices, seconds)?:
            let list = devices.spokenList
            let time = seconds.formatted(.number.precision(.fractionLength(1)))
            return String(localized: "\(list) connected in \(time) s", bundle: .module,
                          comment: "Menu result. Arguments: devices (capitalised list), seconds taken.")
        case let .gaveUp(devices)?:
            let list = devices.spokenList
            return String(localized: "\(list) didn't answer", bundle: .module, comment: "Menu result. Argument: devices (capitalised list).")
        case let .released(devices)?:
            guard !devices.isEmpty else { return nil }
            let noun = devices.spokenListInSentence
            return String(localized: "Let go of \(noun)", bundle: .module, comment: "Menu result. Argument: devices in a sentence.")
        case let .releaseFailed(devices)?:
            let noun = devices.spokenListInSentence
            return String(localized: "Couldn't let go of \(noun)", bundle: .module, comment: "Menu result. Argument: devices in a sentence.")
        case let .needsPIN(device)?:
            let name = device.spokenName
            return String(localized: "\(name) asked for a PIN. Pair it once in System Settings", bundle: .module,
                          comment: "Menu result. Argument: device name.")
        }
    }
}
