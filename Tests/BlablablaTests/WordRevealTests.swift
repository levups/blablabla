import Foundation
import Testing
@testable import Blablabla

/// The live text appears word by word, never behind what the engine sent.
struct WordRevealTests {
    let now = Date(timeIntervalSinceReferenceDate: 1000)

    private func starts(_ words: [WordReveal.Word]) -> [TimeInterval] {
        words.map { $0.start.timeIntervalSince(now) }
    }

    @Test func wordsAreRunsOfNonWhitespaceInUTF16Units() {
        #expect(WordReveal.ranges(in: "Bonjour à tous") == [0..<7, 8..<9, 10..<14])
        #expect(WordReveal.ranges(in: " Salut,\nça va ?") == [1..<7, 8..<10, 11..<13, 14..<15])
        // An emoji counts two UTF-16 units, like the layout's indices.
        #expect(WordReveal.ranges(in: "ok 👍 merci") == [0..<2, 3..<5, 6..<11])
        #expect(WordReveal.ranges(in: "  ").isEmpty)
    }

    @Test func oneWordAppearsAtOnce() {
        let words = WordReveal.schedule("Bonjour", after: "", words: [], at: now)
        #expect(starts(words) == [0])
    }

    @Test func aBlockFollowsWordAfterWord() throws {
        let words = WordReveal.schedule("Bonjour à tous", after: "", words: [], at: now)
        let times = starts(words)
        #expect(times.first == 0)
        for (earlier, later) in zip(times, times.dropFirst()) {
            #expect(later > earlier)
            #expect(later - earlier <= WordReveal.stagger + 1e-9)
        }
        #expect(try #require(times.last) + WordReveal.fade <= WordReveal.budget + 1e-9)
    }

    @Test func twoWordsAreAStaggerApart() {
        let words = WordReveal.schedule("pull request", after: "", words: [], at: now)
        #expect(abs(starts(words)[1] - WordReveal.stagger) < 1e-9)
    }

    @Test func aLongBlockIsStillFullyShownWithinBudget() throws {
        let text = "Une phrase un peu plus longue que les autres pour voir les mots arriver vite"
        let words = WordReveal.schedule(text, after: "", words: [], at: now)
        #expect(words.count == 15)
        let last = try #require(words.last)
        #expect(WordReveal.progress(of: last, at: now.addingTimeInterval(WordReveal.budget + 1e-6)) == 1)
    }

    @Test func revisedGuessReplaysOnlyFromTheFirstChangedWord() {
        let first = WordReveal.schedule("la poule request", after: "", words: [], at: now)
        let later = now.addingTimeInterval(1)
        let revised = WordReveal.schedule("la pull request", after: "la poule request", words: first, at: later)
        #expect(revised[0] == first[0])
        // "request" moved: it fades in again, after "pull".
        #expect(revised[1].start == later)
        #expect(revised[2].start > later)
        #expect(revised.map(\.range) == [0..<2, 3..<7, 8..<15])
        // They replace words on screen: the line holds still for them.
        #expect(revised.map(\.inPlace) == [false, true, true])
        let longer = WordReveal.schedule("la pull request ok", after: "la pull request", words: revised,
                                         at: later.addingTimeInterval(1))
        #expect(longer.last?.inPlace == false)
    }

    @Test func aWordWithTheSameRangeButOtherLettersFadesInAgain() {
        let first = WordReveal.schedule("le chat", after: "", words: [], at: now)
        let later = now.addingTimeInterval(1)
        let revised = WordReveal.schedule("le chou", after: "le chat", words: first, at: later)
        #expect(revised[0] == first[0])
        #expect(revised[1].start == later)
    }

    @Test func newWordsWaitForTheBlockStillFadingIn() throws {
        let first = WordReveal.schedule("un deux trois", after: "", words: [], at: now)
        let soon = now.addingTimeInterval(0.01)
        let next = WordReveal.schedule("un deux trois quatre", after: "un deux trois", words: first, at: soon)
        #expect(Array(next.prefix(3)) == first)
        // In reading order, yet never later than the budget allows.
        let last = try #require(next.last)
        #expect(last.start > first[2].start)
        #expect(last.start.timeIntervalSince(soon) + WordReveal.fade <= WordReveal.budget + 1e-9)
    }

    @Test func finalTextKeepsTheWordsOfTheGuessItConfirms() {
        let live = LiveText()
        live.receive("Bonjour à tous", isFinal: false)
        let guessed = live.words
        #expect(live.guessStart == 0)
        live.receive("Bonjour à tous", isFinal: true)
        #expect(live.words == guessed)
        #expect(live.guessStart == "Bonjour à tous".utf16.count)
        live.receive(" et la suite", isFinal: false)
        #expect(Array(live.words.prefix(3)) == guessed)
        #expect(live.words.count == 6)
        #expect(live.shown == "Bonjour à tous et la suite")
    }

    @Test func liveTextIsAnimatingOnlyWhileWordsFadeIn() async throws {
        let live = LiveText()
        live.receive("Bonjour", isFinal: false)
        #expect(live.animating)
        // It settles about 200 ms later; a loaded test machine may run the
        // settling task late, so wait for it rather than for a fixed time.
        let deadline = ContinuousClock.now + .seconds(2)
        while live.animating, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!live.animating)
    }
}
