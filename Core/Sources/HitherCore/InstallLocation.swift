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

    static func standardized(_ path: String) -> String {
        var p = (path as NSString).standardizingPath
        if p.hasPrefix("/private/var/") { p = String(p.dropFirst("/private".count)) }
        while p.hasSuffix("/") && p.count > 1 { p.removeLast() }
        return p
    }
}
