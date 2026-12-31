import Foundation
import Testing
@testable import Blablabla

struct LongDictationTests {
    @Test func noSubtitleStillKeepsTheTranscript() {
        let live = LiveText(showsSubtitle: false)
        live.receive("Bonjour", isFinal: true)
        live.receive(" le monde", isFinal: false)
        #expect(live.text == "Bonjour le monde")
        #expect(live.final == "Bonjour")
        #expect(live.shown.isEmpty)
        #expect(!live.animating)
    }

    @Test func longDictationKeepsOnlyTheVisibleFinalWords() {
        let live = LiveText()
        let block = " Bonjour 🌊 ici Paris, 東京 говорит.\n"
        let transcript = String(repeating: block, count: 100)
        for _ in 0..<100 {
            live.receive(block, isFinal: false)
            let last = live.words.last?.start
            live.receive(block, isFinal: true)
            #expect(live.words.last?.start == last)
        }
        #expect(live.final == transcript)
        #expect(live.shown == String(transcript.suffix(512)))
        #expect(live.guessStart == live.shown.utf16.count)
        #expect(live.words.map(\.range) == WordReveal.ranges(in: live.shown))
        live.receive(String(repeating: " tentative", count: 80), isFinal: false)
        live.receive(" voilà", isFinal: false)
        #expect(live.text == transcript + " voilà")
        #expect(live.shown == String(transcript.suffix(512)) + " voilà")
        #expect(live.words.last?.range.lowerBound == live.guessStart + 1)
    }

    @Test func canonicalSpellingChangeUpdatesUTF16Ranges() {
        let live = LiveText()
        live.receive("café", isFinal: false)
        live.receive("cafe\u{301}", isFinal: true)
        #expect(live.words.last?.range.upperBound == live.final.utf16.count)
        #expect(live.guessStart == live.shown.utf16.count)
    }

    @Test func movingWindowMatchesLayoutOfFullTranscript() async {
        var seed: UInt64 = 1234
        let blocks = [" café", " 東京", "晴れ", "\nParis", " Français", " 🌊", " 🧑🏽‍💻", "cafe\u{301}", "   ", " مرحبا"]
        let live = LiveText()
        var confirmed = ""
        for i in 0..<1000 {
            seed = seed &* 6364136223846793005 &+ 1
            let block = blocks[Int(seed >> 32) % blocks.count]
            let final = i.isMultiple(of: 3)
            live.receive(block, isFinal: final)
            let window = SubtitleWindow(text: live.shown, words: live.words)
            let expected = String((confirmed + block).suffix(512))
            if final { confirmed += block }
            #expect(window.raw.utf8.elementsEqual(expected.utf8))
            #expect(window.words.map(\.range) == WordReveal.ranges(in: expected))
            #expect(live.guessStart - window.offset == expected.utf16.count - (final ? 0 : block.utf16.count))
            // Let other main-actor tests run their animation timers between updates.
            await Task.yield()
        }
    }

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
