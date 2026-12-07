import Foundation

/// Menu wording, kept out of the view so it can be tested.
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
        let untested = device.kind.isTested ? "" : " (untested)"
        switch w {
        case .here: return "\(device.name)\(untested): on this Mac"
        case .otherMac(let name): return "\(device.name)\(untested): on \(name ?? "your other Mac")"
        case .notConnected: return "\(device.name)\(untested): not connected"
        }
    }

    public static func pullTitle(_ devices: [ManagedDevice]) -> String {
        devices.isEmpty ? "Pull Here" : "Pull \(devices.spokenList) Here"
    }

    public static func progress(_ phase: SwitchCoordinator.Phase, peerName: String?) -> String? {
        switch phase {
        case .idle: return nil
        case .askingPeer: return "Asking \(peerName ?? "your other Mac") to let go…"
        case .releasing: return "Letting go…"
        case let .pulling(waiting, hint):
            switch hint {
            case .none: return "Connecting \(waiting.spokenList.lowercased())…"
            case .pressAKey: return waiting.contains { $0.kind == .keyboard }
                ? "Press a key on the keyboard to wake it" : "Click the \(waiting.spokenList.lowercased()) to wake it"
            case .powerCycle: return "Still waiting. Switch the \(waiting.spokenList.lowercased()) off and on"
            }
        }
    }

    public static func result(_ result: SwitchCoordinator.Result?) -> String? {
        switch result {
        case nil, .cancelled?, .alreadyHere?: return nil
        case let .arrived(devices, seconds)?: return "\(devices.spokenList) connected in \(String(format: "%.1f", seconds)) s"
        case let .gaveUp(devices)?: return "\(devices.spokenList) didn't answer. Switch it off and on, then pull again"
        case let .released(devices)?: return devices.isEmpty ? nil : "Let go of \(devices.spokenList.lowercased())"
        case let .releaseFailed(devices)?: return "Couldn't let go of \(devices.spokenList.lowercased())"
        case let .needsPIN(device)?: return "\(device.name) asked for a PIN. Pair it once in System Settings"
        }
    }
}
