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

/// Line breaks said aloud.
struct SpokenBreakTests {
    @Test(arguments: [
        ("Bonjour. À la ligne. Comment ça va ?", "Bonjour.\nComment ça va ?"),
        ("bonjour, à la ligne, comment ça va", "bonjour\nComment ça va"),
        ("Première idée, à la ligne deuxième idée", "Première idée\nDeuxième idée"),
        ("À la ligne, suite", "\nSuite"),
        ("Fin, à la ligne, à la ligne, nouveau paragraphe, suite", "Fin\n\n\n\nSuite"),
        ("Bonjour. À la ligne... Suite", "Bonjour.\nSuite"),
        ("Courses\u{202F}: à la ligne\u{202F}: lait", "Courses\u{202F}:\nLait"),
        ("Note, à la ligne iPhone", "Note\niPhone"),
        ("Bonjour, a\u{300} la ligne, merci", "Bonjour\nMerci"),
        ("Il n'y a pas de nouvelle ligne ici.", "Il n'y a pas de nouvelle ligne ici."),
        ("Ajoute des retours à la ligne entre les paragraphes.", "Ajoute des retours à la ligne entre les paragraphes."),
        ("Ne touche pas à la ligne rouge.", "Ne touche pas à la ligne rouge."),
        ("Cours jusqu'à la ligne blanche.", "Cours jusqu'à la ligne blanche."),
        ("On va pêcher à la ligne ce week-end.", "On va pêcher à la ligne ce week-end."),
        ("À la ligne zéro il y a un bug.", "À la ligne zéro il y a un bug."),
        ("Merci. À la ligne 12, il manque un point.", "Merci. À la ligne 12, il manque un point."),
        ("Merci. À la ligne numéro 12, rien.", "Merci. À la ligne numéro 12, rien."),
        ("Regarde. À la ligne ci-dessous, le total.", "Regarde. À la ligne ci-dessous, le total."),
        ("Paramètres : retour à la ligne automatique désactivé.", "Paramètres : retour à la ligne automatique désactivé."),
        ("Bonjour, à\u{A0}la ligne, merci", "Bonjour\nMerci"),
        ("Rien\u{FA10} à signaler", "Rien\u{FA10} à signaler"),
        ("Il a la ligne directe du patron.", "Il a la ligne directe du patron."),
        ("Passe à la ligne suivante.", "Passe à la ligne suivante."),
        ("Le code est à la ligne trois.", "Le code est à la ligne trois."),
        ("J'aime la pêche à la ligne.", "J'aime la pêche à la ligne."),
        ("La nouvelle ligne est ouverte.", "La nouvelle ligne est ouverte."),
        ("Le retour à la ligne ne marche pas.", "Le retour à la ligne ne marche pas."),
        ("J'ai ajouté un nouveau paragraphe sur les prix.", "J'ai ajouté un nouveau paragraphe sur les prix."),
        ("Bonjour, à la ligne De plus il pleut", "Bonjour\nDe plus il pleut"),
        ("Merci. Nouveau paragraphe. Clément", "Merci.\n\nClément"),
        ("Liste, retour à la ligne, pain", "Liste\nPain"),
        ("Fin. À la ligne.", "Fin.\n"),
        ("Courses : à la ligne : lait", "Courses :\nLait"),
        ("L'erreur est à la ligne 12", "L'erreur est à la ligne 12"),
        ("Ils sont à la ligne de départ", "Ils sont à la ligne de départ"),
        ("Rien à signaler", "Rien à signaler"),
    ])
    func breaksFrenchLines(said: String, expected: String) {
        #expect(TextPolish.breakingLines(said, language: "fr") == expected)
    }

    @Test func breaksEnglishLinesOnlyInEnglish() {
        #expect(TextPolish.breakingLines("Hi. New line. Thanks", language: "en") == "Hi.\nThanks")
        #expect(TextPolish.breakingLines("Hi. New paragraph. Thanks", language: "en") == "Hi.\n\nThanks")
        #expect(TextPolish.breakingLines("Bonjour, à la ligne", language: "en") == "Bonjour, à la ligne")
        for sentence in ["a new line of code", "We added a new line for each item.", "Press enter for a new line.",
                         "The new line's color is red.", "Remove the trailing new line.", "Use new line characters.",
                         "Put it on new line.", "Fix: new line handling on Windows.", "Hi. New line one is wrong.",
                         "Big news. New line-up for the festival."] {
            #expect(TextPolish.breakingLines(sentence, language: "en") == sentence)
        }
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
        ("mot", "\nIl faut", "\nIl faut"),                // a spoken line break first: no space
    ] as [(String?, String, String)])
    func fitsTheContext(before: String?, text: String, expected: String) {
        #expect(Inserter.adapt(text, after: before) == expected)
    }
}
