import Foundation
import Testing
@testable import Blablabla

/// The typing cursor of the live text: a spring in time, in UTF-16 units.
struct TypingTests {
    @Test func startsAtRestAndReachesTheEnd() {
        let live = LiveText()
        let start = Date.now
        live.final = "Bonjour à tous"
        let end = Double("Bonjour à tous".utf16.count) + LiveText.fadeSpan
        #expect(live.revealed(at: start) < 1)
        #expect(abs(live.revealed(at: start.addingTimeInterval(3)) - end) < 0.5)
    }

    @Test func neverMovesBackwardsWhileTyping() {
        let live = LiveText()
        let start = Date.now
        live.final = "Une phrase un peu plus longue pour voir le curseur avancer."
        var previous = 0.0
        for step in 0...200 {
            let position = live.revealed(at: start.addingTimeInterval(Double(step) * 0.01))
            #expect(position >= previous - 1e-9)
            previous = position
        }
    }

    @Test func newBlockContinuesFromTheCursor() async throws {
        let live = LiveText()
        live.final = "Bonjour, voici une première phrase"
        try await Task.sleep(for: .milliseconds(300))
        let before = live.revealed(at: .now)
        live.volatile = " et la suite"
        let after = live.revealed(at: .now)
        // Typing goes on from where it was: no jump back, no jump ahead.
        #expect(before > 1)
        #expect(abs(after - before) < 0.5)
    }

    @Test func revisedGuessRetypesOnlyWhatChanged() {
        let live = LiveText()
        live.volatile = "poule request"
        _ = live.revealed(at: .now.addingTimeInterval(5))
        live.volatile = "pull request"
        // "p" is kept (plus the fade span): the cursor is back near it.
        #expect(live.revealed(at: .now) <= 1 + LiveText.fadeSpan + 0.01)
    }
}
