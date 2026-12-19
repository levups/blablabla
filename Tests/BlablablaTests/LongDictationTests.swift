import Foundation
import Testing
@testable import Blablabla

struct LongDictationTests {
    @Test func subtitleKeepsUTF16OffsetsAndRevealTimes() throws {
        let text = String(repeating: "🌊 ", count: 500) + "مرحبا\nParis"
        let words = WordReveal.schedule(text, after: "", words: [], at: .now)
        let window = SubtitleWindow(text: text, words: words)
        #expect(window.text.count == 512)
        #expect(window.text.hasSuffix("مرحبا Paris"))
        #expect(window.words.map(\.range) == WordReveal.ranges(in: window.text))
        #expect(window.words.last?.start == words.last?.start)
        #expect(window.offset + window.text.utf16.count == text.utf16.count)
    }

    @Test func subtitleClipsSingleLongWord() {
        let text = String(repeating: "語", count: 800)
        let words = WordReveal.schedule(text, after: "", words: [], at: .now)
        let window = SubtitleWindow(text: text, words: words)
        #expect(window.words.map(\.range) == [0..<512])
    }

    @Test func matchingPreservesLongerNamesAndRepeatedTerms() {
        let terms = (0..<1000).map { "Example\($0)" } + ["GitHub", "GitHub Copilot", "Raycast"]
        let result = TextPolish.correctingTerms("use github copilot in raycast with github",
                                               terms: terms, isWord: { _ in true })
        #expect(result == "use GitHub Copilot in Raycast with GitHub")
    }
}
