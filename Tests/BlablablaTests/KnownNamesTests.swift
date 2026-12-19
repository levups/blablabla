import Testing
@testable import Blablabla

/// The names found on the Mac, used like custom words.
struct KnownNamesTests {
    @Test(arguments: ["Mimestream", "Audio Hijack", "Jean-Pierre", "O’Connor", "Tailscale"])
    func takesAPlainName(name: String) {
        #expect(KnownNames.plain(name))
    }

    @Test(arguments: ["Alerte sur les sites GenAI", "Foo (Beta)", "1Password", "Claude 2"])
    func leavesOutWhatIsNoName(name: String) {
        #expect(!KnownNames.plain(name))
    }

    @Test(arguments: [("DUPONT", "Dupont"), ("JEAN-PIERRE", "Jean-Pierre"), ("SNCF", "SNCF"), ("McDonald", "McDonald")])
    func writesANameInCapitalsTheUsualWay(card: String, expected: String) {
        #expect(KnownNames.normalised(card) == expected)
    }

    @Test func writesANameAsItIsSpelt() {
        let rules = TextPolish.rules(from: ["Mimestream", "Tailscale"])
        let isWord: (String) -> Bool = { ["ouvre", "et", "lance"].contains($0.lowercased()) }
        #expect(TextPolish.apply("ouvre mimestream et lance Tailskale", rules: rules, isWord: isWord)
            == "ouvre Mimestream et lance Tailscale")
    }
}
