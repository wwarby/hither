import AppKit
import SwiftUI
import Testing

/// Renders a SwiftUI view the way a window shows it (real AppKit controls,
/// in an off-screen window) and compares it with a reference PNG in
/// Tests/Snapshots/. On a mismatch the actual image and a diff (changed
/// pixels in red over a faded reference) go to scratch/snapshots/ and the
/// test fails with their paths: look at them and decide whether the change
/// was meant. If it was, re-record:
///
///   TEST_RUNNER_RECORD_SNAPSHOTS=1 xcodebuild test … (see the PR / README)
///
/// A missing reference is recorded and fails, so a new snapshot is always
/// looked at once.
@MainActor
enum Snapshot {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let references = repo.appendingPathComponent("Tests/Snapshots")
    static let output = repo.appendingPathComponent("scratch/snapshots")
    /// Windows and hosting views are kept until the process ends: tearing
    /// them down mid-run over-released an object in a later autorelease pool.
    static var keepAlive: [AnyObject] = []
    static var recording: Bool { ProcessInfo.processInfo.environment["RECORD_SNAPSHOTS"] == "1" }

    /// A channel may differ by this much (0-255) before the pixel counts as changed.
    static let channelTolerance = 6
    /// The share of pixels that may change: antialiasing noise, not content.
    static let pixelTolerance = 0.0005

    enum Appearance: String, CaseIterable { case light, dark
        var nsAppearance: NSAppearance { NSAppearance(named: self == .light ? .aqua : .darkAqua)! }
    }

    static func render<V: View>(_ view: V, width: CGFloat, appearance: Appearance) -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance.nsAppearance
        window.contentView = host
        host.frame.size = NSSize(width: width, height: host.fittingSize.height)
        window.setContentSize(host.frame.size)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        window.orderOut(nil)
        keepAlive.append(window)
        return rep
    }

    static func assertMatches<V: View>(_ view: V, named name: String, width: CGFloat,
                                       sourceLocation: SourceLocation = #_sourceLocation) throws {
        for appearance in Appearance.allCases {
            let file = "\(name)-\(appearance.rawValue)"
            let actual = render(view.environment(\.colorScheme, appearance == .light ? .light : .dark),
                                width: width, appearance: appearance)
            let reference = references.appendingPathComponent("\(file).png")
            let fm = FileManager.default
            guard !recording, fm.fileExists(atPath: reference.path) else {
                try fm.createDirectory(at: references, withIntermediateDirectories: true)
                try png(actual).write(to: reference)
                if !recording {
                    Issue.record("No reference for \(file): recorded \(reference.path). Look at it, then run again.", sourceLocation: sourceLocation)
                }
                continue
            }
            let expected = try #require(NSBitmapImageRep(data: Data(contentsOf: reference)), sourceLocation: sourceLocation)
            if let (problem, diff) = compare(expected, actual) {
                try fm.createDirectory(at: output, withIntermediateDirectories: true)
                let actualURL = output.appendingPathComponent("\(file)-actual.png")
                try png(actual).write(to: actualURL)
                var message = "\(file): \(problem). Reference \(reference.path), actual \(actualURL.path)"
                if let diff {
                    let diffURL = output.appendingPathComponent("\(file)-diff.png")
                    try png(diff).write(to: diffURL)
                    message += ", diff \(diffURL.path)"
                }
                Issue.record(Comment(rawValue: message), sourceLocation: sourceLocation)
            }
        }
    }

    // MARK: Pixels

    /// RGBA, 8 bits a channel, premultiplied, sRGB: one layout for both images.
    static func pixels(_ rep: NSBitmapImageRep) -> (width: Int, height: Int, bytes: [UInt8]) {
        let w = rep.pixelsWide, h = rep.pixelsHigh
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        bytes.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (w, h, bytes)
    }

    /// Which pixels differ by more than the tolerance in any channel.
    static func changedPixels(_ e: [UInt8], _ a: [UInt8]) -> [Bool] {
        e.withUnsafeBufferPointer { e in
            a.withUnsafeBufferPointer { a in
                var changed = [Bool](repeating: false, count: e.count / 4)
                for p in 0..<changed.count {
                    let i = p * 4
                    let d = max(abs(Int(e[i]) - Int(a[i])), abs(Int(e[i + 1]) - Int(a[i + 1])),
                                abs(Int(e[i + 2]) - Int(a[i + 2])), abs(Int(e[i + 3]) - Int(a[i + 3])))
                    changed[p] = d > channelTolerance
                }
                return changed
            }
        }
    }

    /// nil when the images match; otherwise what changed and a diff image
    /// (changed pixels red over a faded reference) when the sizes agree.
    static func compare(_ expected: NSBitmapImageRep, _ actual: NSBitmapImageRep) -> (problem: String, diff: NSBitmapImageRep?)? {
        let e = pixels(expected), a = pixels(actual)
        guard e.width == a.width, e.height == a.height else {
            return ("size changed from \(e.width)×\(e.height) to \(a.width)×\(a.height) px", nil)
        }
        let changed = changedPixels(e.bytes, a.bytes)
        let count = changed.reduce(0) { $1 ? $0 + 1 : $0 }
        let share = Double(count) / Double(changed.count)
        guard share > pixelTolerance else { return nil }
        var out = [UInt8](repeating: 255, count: e.bytes.count)
        for p in 0..<changed.count {
            let i = p * 4
            if changed[p] {
                out[i + 1] = 0; out[i + 2] = 0
            } else {
                let grey = (Int(e.bytes[i]) + Int(e.bytes[i + 1]) + Int(e.bytes[i + 2])) / 3
                let faded = UInt8(255 - (255 - grey) / 4)
                out[i] = faded; out[i + 1] = faded; out[i + 2] = faded
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let image = out.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: e.width, height: e.height, bitsPerComponent: 8, bytesPerRow: e.width * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        }
        return ("\(count) pixels changed (\(String(format: "%.3f", share * 100))%)", NSBitmapImageRep(cgImage: image))
    }

    static func png(_ rep: NSBitmapImageRep) throws -> Data {
        try #require(rep.representation(using: .png, properties: [:]))
    }
}
