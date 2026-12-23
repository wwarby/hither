import Foundation

/// The language Hither speaks. macOS picks the best match for the Mac's own
/// languages by itself; the Language menu overrides that for Hither alone.
/// The choice is macOS's own per-app setting (AppleLanguages in the app's
/// defaults), so System Settings › Language & Region › Applications shows
/// and changes the same thing. It takes effect when the app next starts.
enum AppLanguage {
    struct Choice: Identifiable, Equatable {
        let code: String
        /// The language's name in that language.
        let name: String
        var id: String { code }
    }

    private static let key = "AppleLanguages"

    /// Every language Hither has, sorted by name. The regional kinds of
    /// English read the same, so English is listed once.
    static let choices = choices(from: Bundle.main.localizations)

    static func choices(from localizations: [String]) -> [Choice] {
        localizations
            .filter { $0 != "Base" && !$0.hasPrefix("en-") }
            .map { Choice(code: $0, name: name(of: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func name(of code: String) -> String {
        let locale = Locale(identifier: code)
        let name = locale.localizedString(forIdentifier: code) ?? code
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    /// The chosen language's code, nil when Hither follows the Mac.
    static var chosen: String? {
        let own = UserDefaults.standard.persistentDomain(forName: AppController.bundleID)?[key] as? [String]
        return match(own, in: choices.map(\.code))
    }

    /// System Settings stores a region too ("de-GB"): find the language it means.
    static func match(_ stored: [String]?, in codes: [String]) -> String? {
        guard let stored, !stored.isEmpty else { return nil }
        return Bundle.preferredLocalizations(from: codes, forPreferences: stored).first
    }

    static func store(_ code: String?) {
        if let code {
            UserDefaults.standard.set([code], forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// macOS lays an app out in the direction of the Mac's own language, not
    /// the app's: without this, Arabic chosen for Hither alone on an English
    /// Mac reads left to right (and English on an Arabic Mac right to left).
    /// Set for this run only, before any window or menu exists.
    static func followTextDirection() {
        let defaults = UserDefaults.standard
        var domain = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        domain["AppleTextDirection"] = isRightToLeft(Bundle.main.preferredLocalizations.first ?? "en")
        defaults.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    static func isRightToLeft(_ code: String) -> Bool {
        Locale.Language(identifier: code).characterDirection == .rightToLeft
    }
}
