import Foundation

/// Hither installs the standard way: drag it from the disk image to
/// /Applications, as Gloaming and SpectraSpace do. Versions up to 2026.12.3
/// installed themselves into ~/Library/Application Support/Hither/Hither.app
/// instead; this moves those copies across.
///
/// - A legacy copy (one Sparkle has just updated in place) copies itself to
///   Applications, starts that copy and quits.
/// - Any other copy that finds a legacy copy quits it, removes its login
///   item and deletes it (only the app: link.json and the log stay).
public enum InstallLocation {
    public enum Decision: Equatable, Sendable {
        case stay
        /// This is the legacy copy: copy it to Applications, start that, quit.
        case moveToApplications(from: String, to: String)
        /// A legacy copy exists elsewhere: quit it, remove its login item, delete it.
        case removeLegacy(String)
    }

    public static func decide(bundlePath: String, legacyAppPath: String, applicationsDirectory: String,
                              legacyExists: Bool, environment: [String: String]) -> Decision {
        let here = standardized(bundlePath)
        let legacy = standardized(legacyAppPath)
        if environment["HITHER_NO_RELOCATE"] == "1" { return .stay }
        guard here.hasSuffix(".app") else { return .stay }
        // Built by Xcode or a script: leave everything alone.
        if here.contains("/DerivedData/") || here.contains("/scratch/") || here.contains("/Build/Products/") { return .stay }
        if here == legacy {
            return .moveToApplications(from: here, to: (standardized(applicationsDirectory) as NSString).appendingPathComponent("Hither.app"))
        }
        return legacyExists ? .removeLegacy(legacy) : .stay
    }

    /// The moving copy starts the new one with this argument and its own PID,
    /// so the new copy waits for it to quit instead of taking it for a second
    /// Hither and quitting itself.
    public static let relocatedFromFlag = "--hither-relocated-from"

    public static func relaunchArguments(pid: Int32) -> [String] { [relocatedFromFlag, String(pid)] }

    public static func relocatedFromPID(arguments: [String]) -> Int32? {
        guard let i = arguments.firstIndex(of: relocatedFromFlag), i + 1 < arguments.count,
              let pid = Int32(arguments[i + 1]), pid > 0 else { return nil }
        return pid
    }

    static func standardized(_ path: String) -> String {
        var p = (path as NSString).standardizingPath
        if p.hasPrefix("/private/var/") { p = String(p.dropFirst("/private".count)) }
        while p.hasSuffix("/") && p.count > 1 { p.removeLast() }
        return p
    }
}
