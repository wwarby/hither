import Foundation
import HitherCore
import os

public final class SystemClock: Clock, @unchecked Sendable {
    public init() {}
    public var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}

public struct TaskSleeper: Sleeper {
    public init() {}
    public func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }
}

/// Unified log (`log stream --predicate 'subsystem == "com.wwarby.hither"'`)
/// plus a small rolling file at ~/Library/Logs/Hither/Hither.log, so a
/// switch that misbehaved yesterday can still be read today.
public final class HitherLog: EventLog, @unchecked Sendable {
    private let logger: Logger
    private let fileURL: URL?
    private let queue = DispatchQueue(label: "com.wwarby.hither.log")
    private static let maxBytes = 1_000_000

    public init(subsystem: String = "com.wwarby.hither", category: String, fileURL: URL? = HitherLog.defaultFileURL) {
        logger = Logger(subsystem: subsystem, category: category)
        self.fileURL = fileURL
        if let dir = fileURL?.deletingLastPathComponent() {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Hither/Hither.log")
    }

    public func log(_ message: String) {
        logger.log("\(message, privacy: .public)")
        guard let fileURL else { return }
        let line = "\(ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime, .withFractionalSeconds])) \(message)\n"
        queue.async {
            let fm = FileManager.default
            if let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size]) as? Int, size > Self.maxBytes {
                let old = fileURL.deletingPathExtension().appendingPathExtension("old.log")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: fileURL, to: old)
            }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: fileURL)
            }
        }
    }
}

/// Resumes a continuation exactly once, whichever of a callback, a
/// timeout or a cancellation gets there first.
final class OneShot<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    init(_ continuation: CheckedContinuation<T, Never>) { self.continuation = continuation }

    @discardableResult
    func resume(_ value: T) -> Bool {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
        return c != nil
    }
}

/// The application support folder: settings live in UserDefaults; the link
/// secret and the install live here.
public enum HitherPaths {
    public static var supportDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["HITHER_HOME"] { return URL(fileURLWithPath: override) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Hither")
    }
}
