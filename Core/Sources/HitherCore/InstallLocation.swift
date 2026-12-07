import Foundation

/// Where Hither lives: ~/Library/Application Support/Hither/Hither.app, out
/// of /Applications and the Dock, as its owner asked. Opened from anywhere
/// else (Downloads, a zip), it copies itself there, starts the copy and
/// quits.
public enum InstallLocation {
    public enum Decision: Equatable, Sendable {
        case stay
        case move(from: String, to: String)
    }

    public static func decide(bundlePath: String, installDirectory: String, environment: [String: String]) -> Decision {
        let target = (installDirectory as NSString).appendingPathComponent("Hither.app")
        let here = standardized(bundlePath)
        if environment["HITHER_NO_RELOCATE"] == "1" { return .stay }
        guard here.hasSuffix(".app") else { return .stay }
        // Built by Xcode or a script: leave it where it is.
        if here.contains("/DerivedData/") || here.contains("/scratch/") || here.contains("/Build/Products/") { return .stay }
        if here == standardized(target) { return .stay }
        return .move(from: here, to: target)
    }

    /// The relocating copy starts the installed one with this argument and
    /// its own PID, so the installed copy waits for it to quit instead of
    /// taking it for a second Hither and quitting itself.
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
