import AppKit
import HitherCore

/// Carries out InstallLocation's decision.
@MainActor
public enum SelfInstaller {
    public static var installDirectory: URL { HitherPaths.supportDirectory }

    /// Returns true if a copy was installed and launched, in which case this
    /// process should quit straight away.
    public static func relocateIfNeeded(log: EventLog) -> Bool {
        let bundle = Bundle.main.bundleURL
        let decision = InstallLocation.decide(bundlePath: bundle.path, installDirectory: installDirectory.path,
                                              environment: ProcessInfo.processInfo.environment)
        guard case let .move(_, to) = decision else { return false }
        let fm = FileManager.default
        let target = URL(fileURLWithPath: to)
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Quit an older copy that's already running there.
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            where app.processIdentifier != getpid() && app.bundleURL?.standardizedFileURL == target.standardizedFileURL {
                app.terminate()
            }
            if fm.fileExists(atPath: target.path) {
                try fm.trashItem(at: target, resultingItemURL: nil)
            }
            // ditto keeps the signature and the stapled notarisation ticket intact.
            try run("/usr/bin/ditto", [bundle.path, target.path])
            // Downloaded copies carry a quarantine flag; this copy has already
            // passed Gatekeeper, so the installed one doesn't need it.
            _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", target.path])
            log.log("installed to \(target.path)")
        } catch {
            log.log("couldn't install to \(target.path): \(error); running from \(bundle.path)")
            return false
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.createsNewApplicationInstance = true
        let original = originalLocation(of: bundle)
        NSWorkspace.shared.openApplication(at: target, configuration: config) { _, error in
            if let error { log.log("couldn't start the installed copy: \(error)") }
        }
        // Tidy the download away so Spotlight and Launchpad only know one Hither.
        if let original, original.path != target.path, fm.isDeletableFile(atPath: original.path) {
            try? fm.trashItem(at: original, resultingItemURL: nil)
        }
        return true
    }

    /// An app opened from Downloads runs from a randomised read-only copy
    /// (App Translocation). The original is what should go to the Bin.
    static func originalLocation(of url: URL) -> URL? {
        typealias IsTranslocated = @convention(c) (CFURL, UnsafeMutablePointer<DarwinBoolean>, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> DarwinBoolean
        typealias OriginalPath = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        guard let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let isSym = dlsym(handle, "SecTranslocateIsTranslocatedURL"),
              let origSym = dlsym(handle, "SecTranslocateCreateOriginalPathForURL") else { return url }
        let isTranslocated = unsafeBitCast(isSym, to: IsTranslocated.self)
        var flag = DarwinBoolean(false)
        guard isTranslocated(url as CFURL, &flag, nil).boolValue, flag.boolValue else { return url }
        let original = unsafeBitCast(origSym, to: OriginalPath.self)
        return original(url as CFURL, nil)?.takeRetainedValue() as URL?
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
