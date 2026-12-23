import Foundation
import Testing

struct AppLanguageTests {
    @Test func listsEnglishOnceAndNamesLanguagesInTheirOwnWords() {
        let choices = AppLanguage.choices(from: ["Base", "en", "en-GB", "en-AU", "de", "fr-CA", "ja"])
        #expect(Set(choices.map(\.code)) == ["en", "de", "fr-CA", "ja"])
        #expect(choices.first { $0.code == "de" }?.name == "Deutsch")
        #expect(choices.first { $0.code == "ja" }?.name == "日本語")
        #expect(choices.first { $0.code == "fr-CA" }?.name.hasPrefix("Français") == true)
    }

    @Test func matchesWhatSystemSettingsStores() {
        let codes = ["en", "de", "es", "es-419", "no", "pt-BR", "zh-Hans", "zh-Hant", "zh-HK"]
        #expect(AppLanguage.match(nil, in: codes) == nil)
        #expect(AppLanguage.match([], in: codes) == nil)
        #expect(AppLanguage.match(["de"], in: codes) == "de")
        #expect(AppLanguage.match(["de-GB"], in: codes) == "de")
        #expect(AppLanguage.match(["es-MX"], in: codes) == "es-419")
        #expect(AppLanguage.match(["nb-NO"], in: codes) == "no")
        #expect(AppLanguage.match(["zh-Hant-HK"], in: codes) == "zh-HK")
    }

    @Test func knowsWhichLanguagesReadRightToLeft() {
        #expect(["ar", "he", "fa", "ur"].allSatisfy(AppLanguage.isRightToLeft))
        #expect(!["en", "de", "ja", "hi", "zh-Hans"].contains(where: AppLanguage.isRightToLeft))
    }
}
