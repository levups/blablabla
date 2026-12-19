import AppKit

/// Makes the custom words count. Apple's `SpeechTranscriber` ignores the
/// vocabulary it is given (measured: identical output with and without),
/// so the final text is corrected afterwards, on the Mac:
///
/// 1. the user's replacements, lines like `poule request => pull request`;
/// 2. a word the engine misheard close to a custom word: `Graffana` becomes
///    `Grafana`, `bla-bla-bla` becomes `Blablabla`. Only when the heard word
///    is not in the dictionary (so `commis` never turns into `commit`), with
///    the same first letter and at most one edit per four letters.
enum TextPolish {
    struct Rules {
        var replacements: [(heard: String, written: String)] = []
        var terms: [String] = []
    }

    /// The vocabulary file's lines: `heard => written` is a replacement,
    /// anything else a custom word.
    nonisolated static func rules(from lines: [String]) -> Rules {
        var rules = Rules()
        for line in lines {
            let parts = line.components(separatedBy: "=>")
            if parts.count == 2 {
                let heard = parts[0].trimmingCharacters(in: .whitespaces)
                let written = parts[1].trimmingCharacters(in: .whitespaces)
                if !heard.isEmpty { rules.replacements.append((heard, written)) }
            } else {
                rules.terms.append(line)
            }
        }
        return rules
    }

    nonisolated static func apply(_ text: String, rules: Rules, isWord: (String) -> Bool) -> String {
        var text = text
        for (heard, written) in rules.replacements {
            text = replacing(heard, with: written, in: text)
        }
        return correctingTerms(text, terms: rules.terms, isWord: isWord)
    }

    /// Spoken line breaks, in the dictation language: « à la ligne » and
    /// « nouveau paragraphe » in French, "new line" and "new paragraph" in
    /// English. The engine writes them as words, often with punctuation of
    /// its own around them: a comma before and any punctuation after go with
    /// the command, a full stop or a colon before stays, and the next line
    /// starts with a capital.
    ///
    /// The same words also occur in ordinary sentences, which must stay
    /// whole (« il n'y a pas de nouvelle ligne », « la pêche à la ligne »,
    /// "remove the trailing new line"). So a command counts only where a
    /// pause puts it: at the start of the dictation or of a line, or right
    /// after punctuation. Even there, followed by a number, « de »,
    /// « suivante »… it names a line (« À la ligne 12, il manque… »).
    nonisolated static let spokenBreaks: [String: [(said: String, written: String)]] = [
        "fr": [("nouveau paragraphe", "\n\n"), ("retour à la ligne", "\n"), ("à la ligne", "\n"),
               ("nouvelle ligne", "\n")],
        "en": [("new paragraph", "\n\n"), ("new line", "\n")],
    ]

    private nonisolated static let notBefore = ["\\p{N}", "d'", "d’"] + [
        "de", "du", "des", "au", "en", "qui", "suivante", "précédente", "près", "zéro", "un", "deux", "trois",
        "quatre", "cinq", "six", "sept", "huit", "neuf", "dix", "onze", "douze", "treize", "quatorze", "quinze",
        "seize", "vingt", "trente", "quarante", "cinquante", "soixante", "cent", "mille", "numéro", "où", "après",
        "avant", "ci", "juste", "que", "dont", "sur", "avec", "pour", "automatique",
        "of", "for", "is", "was", "in", "at", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
        "ten", "handling", "characters?", "items?", "endings?", "breaks?",
    ].map { $0 + "(?![\\p{L}\\p{N}])" }

    nonisolated static func breakingLines(_ text: String, language: String) -> String {
        let space = "[\\p{Zs}\\t]"
        // After a pause: the start of a line, a full stop, a colon… (kept),
        // or a comma or a semicolon (dropped).
        let pause = "(?:(?:^|(?<=[.!?…:]))" + space + "*|" + space + "*[,;]" + space + "*)"
        let regexes = (spokenBreaks[language] ?? []).compactMap { said, written in
            (try? NSRegularExpression(
                pattern: pause + said.replacingOccurrences(of: " ", with: space + "+") + "(?![\\p{L}\\p{N}'’\\-‑])"
                    + "(?!" + space + "+(?-i:" + notBefore.joined(separator: "|") + "))"
                    + space + "*[.,;:!?…]*" + space + "*",
                options: [.caseInsensitive, .anchorsMatchLines])).map { ($0, written) }
        }
        // Composed accents for the match, but a dictation without a command
        // comes back exactly as it was.
        let original = text
        var text = text.precomposedStringWithCanonicalMapping
        // Again until nothing changes: a break starts a line, where the next
        // command can follow ("à la ligne, à la ligne").
        for _ in 0..<10 {
            let before = text
            for (regex, written) in regexes {
                for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                    guard let range = Range(match.range, in: text) else { continue }
                    text = String(text[..<range.lowerBound]) + written
                        + capitalizingFirstWord(text[range.upperBound...])
                }
            }
            if text == before { break }
        }
        return text == original.precomposedStringWithCanonicalMapping ? original : text
    }

    /// "comment" becomes "Comment", but "iPhone" and "ßtraße" stay as they are.
    private nonisolated static func capitalizingFirstWord(_ text: Substring) -> Substring {
        guard let first = text.first, first.isLowercase else { return text }
        let second = text.dropFirst().first
        let upper = first.uppercased()
        guard second?.isUppercase != true, upper.count == 1 else { return text }
        return Substring(upper) + text.dropFirst()
    }

    /// Case-insensitive, whole words only.
    nonisolated static func replacing(_ heard: String, with written: String, in text: String) -> String {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: heard) + "(?![\\p{L}\\p{N}])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: written))
    }

    private struct Token {
        let range: Range<String.Index>
        let text: String
    }

    nonisolated static func correctingTerms(_ text: String, terms: [String], isWord: (String) -> Bool) -> String {
        guard !terms.isEmpty, let regex = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}][\\p{L}\\p{N}'’-]*") else { return text }
        let tokens = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match -> Token? in
            guard let range = Range(match.range, in: text) else { return nil }
            return Token(range: range, text: String(text[range]))
        }
        // Folded once, not once per term: with every contact's name there may be hundreds.
        let foldedTokens = tokens.map { fold($0.text) }
        // Longest terms first, so "Claude Code" wins over "Claude".
        let sorted = terms.map { ($0, $0.split(separator: " ").count) }.sorted { $0.1 > $1.1 }
        // Index possible spans once per length, retaining the original match order.
        var indexedLength = 0
        var starts: [Character: [Int]] = [:]
        var edits: [(Range<String.Index>, String)] = []
        var used = Set<Int>()
        for (term, words) in sorted {
            let folded = fold(term)
            guard words > 0, let initial = folded.first, tokens.count >= words else { continue }
            if words != indexedLength {
                indexedLength = words
                starts.removeAll(keepingCapacity: true)
                for start in 0...(tokens.count - words) {
                    if let first = foldedTokens[start..<(start + words)].first(where: { !$0.isEmpty })?.first {
                        starts[first, default: []].append(start)
                    }
                }
            }
            for start in starts[initial] ?? [] {
                let span = start..<(start + words)
                guard span.allSatisfy({ !used.contains($0) }) else { continue }
                let candidate = span.map { foldedTokens[$0] }.joined()
                guard candidate.first == folded.first else { continue }
                let heard = span.map { tokens[$0].text }.joined(separator: " ")
                guard heard != term else { continue }
                let matches: Bool
                if candidate == folded {
                    // Only spelling or case differs ("github", "bla-bla-bla"),
                    // but leave a capital at the start of a sentence alone.
                    matches = heard.dropFirst() != term.dropFirst() || !heard.first!.isUppercase
                } else {
                    matches = folded.count >= 5
                        && distance(candidate, folded) <= max(1, folded.count / 4)
                        && span.contains { !isWord(tokens[$0].text) }
                }
                guard matches else { continue }
                edits.append((tokens[span.lowerBound].range.lowerBound..<tokens[span.upperBound - 1].range.upperBound, term))
                span.forEach { used.insert($0) }
            }
        }
        var result = text
        for (range, replacement) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }

    /// Lowercased, without accents, letters and digits only.
    nonisolated static func fold(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber })
    }

    /// Levenshtein distance between two short strings.
    nonisolated static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// The system dictionary of the dictation language.
    static func isWord(_ word: String) -> Bool {
        let language = Language.current.language.languageCode?.identifier ?? "fr"
        let misspelled = NSSpellChecker.shared.checkSpelling(
            of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        return misspelled.location == NSNotFound
    }
}
