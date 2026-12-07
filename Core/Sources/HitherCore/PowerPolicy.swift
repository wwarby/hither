import Foundation

/// The lid, as IOKit reports it.
public struct LidState: Equatable, Sendable {
    public var closed: Bool
    /// False in clamshell mode with an external display: the lid is shut but
    /// the Mac is in use, and the keyboard is how it gets woken.
    public var causesSleep: Bool
    public init(closed: Bool, causesSleep: Bool) {
        self.closed = closed
        self.causesSleep = causesSleep
    }
    public static let open = LidState(closed: false, causesSleep: true)
}

/// Why this Mac is going down.
public enum PowerEvent: String, Sendable {
    case sleep
    case powerOff
}

public enum PowerPolicy {
    /// What to forget as this Mac sleeps or shuts down: every managed device
    /// paired here, so a Mac that isn't awake never holds the keyboard
    /// hostage. Not in clamshell mode, where the keyboard must be able to
    /// wake the Mac, and not if the owner turned it off.
    public static func letGo(on event: PowerEvent, settings: HitherSettings, lid: LidState,
                             pairedHere: [ManagedDevice]) -> [ManagedDevice] {
        guard settings.letGoWhenAsleep, !pairedHere.isEmpty else { return [] }
        if event == .sleep && lid.closed && !lid.causesSleep { return [] }
        return pairedHere
    }

    /// What to take back on wake (or at the next launch, after a shutdown):
    /// what this Mac let go of on the way down, minus anything the owner has
    /// stopped managing since.
    public static func takeBack(letGo: [ManagedDevice], settings: HitherSettings) -> [ManagedDevice] {
        let managed = Set(settings.devices.map(\.address))
        return letGo.filter { managed.contains($0.address) }
    }
}
