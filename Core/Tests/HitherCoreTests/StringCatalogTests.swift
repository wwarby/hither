import Foundation
import Testing
@testable import HitherCore

/// HitherCore's wording comes from Resources/Localizable.xcstrings, keyed by
/// its English text. These tests keep the catalog and the code in step
/// (scripts/sync-strings.sh refreshes the catalog) and check that what the
/// menu and the troubleshooter show is finished English, never a key or a
/// half-filled template.
struct StringCatalogTests {
    static let coreSources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/HitherCore")

    static func catalog() throws -> [String: Any] {
        let data = try Data(contentsOf: coreSources.appendingPathComponent("Resources/Localizable.xcstrings"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["sourceLanguage"] as? String == "en")
        return try #require(json["strings"] as? [String: Any])
    }

    /// Every `String(localized: "…"` literal in HitherCore's sources, with
    /// each interpolation written as the compiler writes it in the key (%@:
    /// every argument is a String).
    static func keysInSource() throws -> Set<String> {
        let files = try FileManager.default.contentsOfDirectory(at: coreSources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        var keys: Set<String> = []
        let literal = /String\(localized: "((?:[^"\\]|\\.)*)"/
        let interpolation = /\\\([^)]*\)/
        for file in files {
            for match in try String(contentsOf: file, encoding: .utf8).matches(of: literal) {
                keys.insert(String(match.1).replacing(interpolation, with: "%@"))
            }
        }
        return keys
    }

    @Test func catalogMatchesTheCode() throws {
        let catalog = try Self.catalog()
        let used = try Self.keysInSource()
        #expect(used.count > 40)
        let missing = used.subtracting(catalog.keys)
        #expect(missing.isEmpty, "Not in the catalog (run scripts/sync-strings.sh): \(missing.sorted())")
        let unused = Set(catalog.keys).subtracting(used)
        #expect(unused.isEmpty, "In the catalog but no longer used (run scripts/sync-strings.sh): \(unused.sorted())")
        for (key, entry) in catalog {
            let state = (entry as? [String: Any])?["extractionState"] as? String
            #expect(state != "stale", "Stale catalog entry: \(key)")
        }
    }

    /// Every entry's English (its own value, or the key when the English is
    /// the key itself) is non-empty and fills the same arguments as the code
    /// passes. A key with no value is looked up as itself at run time.
    @Test func everyEntryHasEnglishWithMatchingArguments() throws {
        let specifier = /%(?:\d+\$)?@/
        for (key, entry) in try Self.catalog() {
            let unit = ((entry as? [String: Any])?["localizations"] as? [String: Any])?["en"] as? [String: Any]
            let english = (unit?["stringUnit"] as? [String: Any])?["value"] as? String ?? key
            #expect(!english.trimmingCharacters(in: .whitespaces).isEmpty, "Empty English for \(key)")
            #expect(english.matches(of: specifier).count == key.matches(of: specifier).count, "Arguments differ: \(key) → \(english)")
        }
    }

    /// Everything StatusText and Troubleshooting can say, over every device
    /// mix and situation, comes out filled in.
    @Test func everyWordingIsFinishedEnglish() {
        let k = ManagedDevice(address: "aa-bb-cc-dd-ee-01", name: "Magic Keyboard", kind: .keyboard)
        let m = ManagedDevice(address: "aa-bb-cc-dd-ee-02", name: "Magic Mouse", kind: .mouse)
        let p = ManagedDevice(address: "aa-bb-cc-dd-ee-03", name: "Magic Trackpad", kind: .trackpad)
        let o = ManagedDevice(address: "aa-bb-cc-dd-ee-04", name: "Gadget", kind: .other)
        var said: [String] = []
        for set in [[k], [m], [p], [o], [k, m], [k, m, p], [k, m, p, o]] {
            said += [set.spokenList, set.spokenListInSentence]
            for other in [Troubleshooting.OtherMac.notLinked, .unreachable(name: "Work"), .holds(name: "Work"), .doesNotHold(name: "Work")] {
                for quiet in [false, true] {
                    said += Troubleshooting.steps(for: set, otherMac: other, probablyQuiet: quiet).flatMap { [$0.title, $0.detail] }
                }
            }
            said += StatusText.bringChoices(set).map(\.title)
            for hint in [SwitchCoordinator.Hint.none, .pressAKey, .powerCycle] {
                said.append(StatusText.progress(.pulling(waitingFor: set, hint: hint), peerName: nil) ?? "")
            }
            for r in [SwitchCoordinator.Result.arrived(set, seconds: 2.345), .gaveUp(set), .released(set), .releaseFailed(set), .needsPIN(set[0])] {
                said.append(StatusText.result(r) ?? "")
            }
            for d in set {
                for w in [StatusText.Whereabouts.here, .otherMac(nil), .otherMac("Work"), .notConnected] {
                    said.append(StatusText.line(for: d, w))
                }
            }
        }
        said += [StatusText.progress(.askingPeer, peerName: nil), StatusText.progress(.askingPeer, peerName: "Work"),
                 StatusText.progress(.releasing, peerName: nil)].map { $0 ?? "" }
        said.append([ManagedDevice]().spokenList)

        let template = /%(\d+\$)?[@dfs]|%ll[du]|%arg/
        for text in said {
            #expect(!text.isEmpty)
            #expect(text.firstMatch(of: template) == nil, "Unfilled template: \(text)")
        }
    }
}
