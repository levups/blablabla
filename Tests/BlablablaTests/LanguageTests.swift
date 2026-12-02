import Foundation
import Testing
@testable import Blablabla

/// The default dictation language: the Mac's own, among those macOS can
/// transcribe.
struct LanguageTests {
    private let supported = ["de_AT", "de_DE", "en_GB", "en_US", "fr_CA", "fr_FR", "pt_BR", "pt_PT"]
        .map(Locale.init(identifier:))

    @Test(arguments: [
        (["fr-FR"], "fr_FR"), (["fr-CA", "en-US"], "fr_CA"), (["en-GB"], "en_GB"),
        (["de-CH"], "de_DE"), (["de"], "de_DE"), (["pt-PT"], "pt_PT"), (["pt"], "pt_BR"),
        (["ja-JP", "fr-BE"], "fr_FR"),
    ])
    func matchesThePreferredLanguage(preferred: [String], expected: String) {
        #expect(Language.match(preferred: preferred, supported: supported)?.identifier == expected)
    }

    @Test func noMatchWithoutASupportedLanguage() {
        #expect(Language.match(preferred: ["ja-JP", "ko-KR"], supported: supported) == nil)
        #expect(Language.match(preferred: [], supported: supported) == nil)
    }

    @Test(arguments: [(["fr-FR"], "fr_FR"), (["de"], "de_DE"), (["en-GB", "fr"], "en_GB"), ([], "en_US")])
    func guessesBeforeTheListIsKnown(preferred: [String], expected: String) {
        #expect(Language.guess(preferred: preferred).identifier == expected)
    }

    @Test func earlierUsersKeepFrench() throws {
        let defaults = try #require(UserDefaults(suiteName: "LanguageTests-\(UUID())"))
        Language.keepEarlierDefault(defaults, usedBefore: true)
        #expect(defaults.string(forKey: "language") == "fr_FR")
    }

    @Test func aChosenLanguageStays() throws {
        let defaults = try #require(UserDefaults(suiteName: "LanguageTests-\(UUID())"))
        defaults.set("de_DE", forKey: "language")
        Language.keepEarlierDefault(defaults, usedBefore: true)
        #expect(defaults.string(forKey: "language") == "de_DE")
    }

    @Test func newUsersGetNothingSaved() throws {
        let defaults = try #require(UserDefaults(suiteName: "LanguageTests-\(UUID())"))
        Language.keepEarlierDefault(defaults, usedBefore: false)
        #expect(defaults.string(forKey: "language") == nil)
    }
}
