import Testing
@testable import Blablabla

/// Custom words, applied after transcription (the engine ignores them).
struct TextPolishTests {
    /// A tiny dictionary standing in for the system's.
    let isWord: (String) -> Bool = { word in
        ["poule", "commis", "branche", "merge", "pousser", "demain", "matin", "ouvre", "une", "pour", "et", "sur",
         "on", "déploie", "bla-bla-bla", "Il", "faut", "le", "la"].contains(word.lowercased()) || word == "Il"
    }
    let rules = TextPolish.rules(from: ["Grafana", "Supabase", "Kubernetes", "Blablabla", "GitHub", "pull request",
                                        "commit", "Claude", "Claude Code", "poule request => pull request"])

    @Test func readsReplacementsAndTerms() {
        #expect(rules.replacements.count == 1)
        #expect(rules.replacements[0].heard == "poule request")
        #expect(rules.terms.contains("Grafana"))
        #expect(!rules.terms.contains { $0.contains("=>") })
    }

    @Test(arguments: [
        // From the A/B test: what SpeechTranscriber wrote, what we want.
        ("On déploie Supabase et Graffana sur Kubernetes demain matin",
         "On déploie Supabase et Grafana sur Kubernetes demain matin"),
        ("ouvre une poule request pour bla-bla-bla", "ouvre une pull request pour Blablabla"),
        ("le code est sur github", "le code est sur GitHub"),
        ("j'ai lancé claude code", "j'ai lancé Claude Code"),
    ])
    func correctsMisheardCustomWords(heard: String, expected: String) {
        #expect(TextPolish.apply(heard, rules: rules, isWord: isWord) == expected)
    }

    @Test(arguments: [
        "Le commis arrive demain matin",  // a real word, even if close to "commit"
        "Il faut pousser la branche",     // nothing to do
        "Commit fait",                    // capital at the start of a sentence stays
    ])
    func leavesRealWordsAlone(text: String) {
        #expect(TextPolish.apply(text, rules: rules, isWord: isWord) == text)
    }

    @Test func measuresEditDistance() {
        #expect(TextPolish.distance("graffana", "grafana") == 1)
        #expect(TextPolish.distance("", "abc") == 3)
        #expect(TextPolish.distance("kitten", "sitting") == 3)
    }
}

/// The dictated text fitted to what precedes the caret.
struct AdaptTests {
    @Test(arguments: [
        (nil, "Il faut", "Il faut"),                       // unknown context: as is
        ("", "Il faut", "Il faut"),                        // start of the field
        ("fin.", "Il faut", " Il faut"),                   // after a full stop: space, capital kept
        ("et ", "Il faut", "il faut"),                     // mid-sentence after a space
        ("tout", "Il faut", " il faut"),                   // mid-sentence after a word
        ("oui,", "J'ai fini", " j'ai fini"),               // after a comma
        ("le ", "GitHub est en panne", "GitHub est en panne"), // never lowercases a name
        ("x\n", "Il faut", "Il faut"),                     // new line: a new sentence
        ("(", "Il faut", "il faut"),                       // opening bracket: no space
    ] as [(String?, String, String)])
    func fitsTheContext(before: String?, text: String, expected: String) {
        #expect(Inserter.adapt(text, after: before) == expected)
    }
}
