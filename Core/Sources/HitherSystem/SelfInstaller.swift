import AppKit
import HitherCore
import ServiceManagement

/// Moves people off the old self-installed location
/// (~/Library/Application Support/Hither/Hither.app) and onto the standard
/// /Applications install. See InstallLocation.
@MainActor
public enum SelfInstaller {
    /// Where versions up to 2026.12.3 installed themselves.
    public static var legacyApp: URL { HitherPaths.supportDirectory.appendingPathComponent("Hither.app", isDirectory: true) }

    /// /Applications, or ~/Applications for someone who can't write there.
    /// HITHER_APPLICATIONS overrides it (the functional test).
    public static var applicationsDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["HITHER_APPLICATIONS"] { return URL(fileURLWithPath: override) }
        let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if FileManager.default.isWritableFile(atPath: system.path) { return system }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    }

    static func decision() -> InstallLocation.Decision {
        InstallLocation.decide(bundlePath: Bundle.main.bundleURL.path, legacyAppPath: legacyApp.path,
                               applicationsDirectory: applicationsDirectory.path,
                               legacyExists: FileManager.default.fileExists(atPath: legacyApp.path),
                               environment: ProcessInfo.processInfo.environment)
    }

    /// Run first thing at launch. If this is the legacy copy (Sparkle has just
    /// updated it in place), copy it to Applications and start that copy.
    /// Returns true when this process should quit.
    public static func moveLegacyCopyIfNeeded(log: EventLog) -> Bool {
        guard case let .moveToApplications(from, to) = decision() else { return false }
        let fm = FileManager.default
        let target = URL(fileURLWithPath: to)
        if fm.fileExists(atPath: target.path) {
            // Already in Applications (dragged there too): use that copy.
            log.log("found \(target.path); handing over to it")
        } else {
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                // ditto keeps the signature and the stapled notarisation ticket intact.
                try run("/usr/bin/ditto", [from, target.path])
                log.log("moved to \(target.path)")
            } catch {
                log.log("couldn't move to \(target.path): \(error); running from \(from)")
                return false
            }
        }
        startAgain(at: target, log: log)
        return true
    }

    /// Starts the copy at `target`, which waits for this process to quit
    /// before doing anything. `started` runs only if it did start.
    public static func startAgain(at target: URL, log: EventLog, started: (@MainActor @Sendable () -> Void)? = nil) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.createsNewApplicationInstance = true
        config.arguments = InstallLocation.relaunchArguments(pid: getpid())
        // Pass on test overrides (HITHER_HOME, HITHER_APPLICATIONS).
        config.environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("HITHER_") }
        NSWorkspace.shared.openApplication(at: target, configuration: config) { _, error in
            if let error {
                log.log("couldn't start \(target.path): \(error)")
            } else if let started {
                Task { @MainActor in started() }
            }
        }
    }

    /// Run once any copy that started this one has quit. Quits a legacy copy
    /// that's still running, removes its login item and deletes the app (only
    /// the app: the link and the log in that folder stay). Returns true if it
    /// removed one, so the caller registers this copy to launch at login.
    public static func removeLegacyCopyIfPresent(log: EventLog) async -> Bool {
        guard case let .removeLegacy(path) = decision() else { return false }
        let legacy = URL(fileURLWithPath: path).standardizedFileURL
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() && $0.bundleURL?.standardizedFileURL == legacy }
        for app in running { app.terminate() }
        let deadline = Date().addingTimeInterval(10)
        while running.contains(where: { !$0.isTerminated }), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        for app in running where !app.isTerminated { app.forceTerminate() }
        // Its login item points at the same bundle ID; clear it so the caller
        // can register this copy afresh. (Not in the functional test, which
        // runs throwaway copies and mustn't touch the real login item.)
        let isTest = ProcessInfo.processInfo.environment["HITHER_APPLICATIONS"] != nil
        if !isTest { try? await SMAppService.mainApp.unregister() }
        do {
            try FileManager.default.removeItem(at: legacy)
            log.log("removed the old copy at \(legacy.path)")
        } catch {
            log.log("couldn't remove the old copy at \(legacy.path): \(error)")
        }
        return !isTest
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "Hither", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "\(tool) exited \(p.terminationStatus)"])
        }
        return p.terminationStatus
    }
}
