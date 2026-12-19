import Foundation
import Testing
@testable import Blablabla

/// The waveform's levels, played out on the clock of the frame being drawn.
struct LevelsTests {
    let origin = Date(timeIntervalSinceReferenceDate: 1000)

    func at(steps: Double) -> Date { origin.addingTimeInterval(steps * Levels.stepInterval) }

    @Test func playsOneLevelPerStepAndSlidesInBetween() {
        let levels = Levels(origin: origin)
        for level: Float in [0.1, 0.2, 0.3, 0.4] { levels.push(level) }
        let frame = levels.frame(at: at(steps: 2.5))
        #expect(frame.levels.suffix(2) == [0.1, 0.2])
        #expect(abs(frame.slide - 0.5) < 1e-6)
        #expect(levels.frame(at: at(steps: 4.25)).levels.suffix(4) == [0.1, 0.2, 0.3, 0.4])
    }

    @Test func anEarlierFrameChangesNothing() {
        let levels = Levels(origin: origin)
        for level: Float in [0.1, 0.2, 0.3] { levels.push(level) }
        let later = levels.frame(at: at(steps: 2.5))
        let earlier = levels.frame(at: at(steps: 1.5))
        #expect(earlier.levels == later.levels)
        #expect(earlier.slide == 0)
        #expect(levels.frame(at: at(steps: 3.2)).levels.last == 0.3)
    }

    @Test func silenceWhenNothingIsQueued() {
        let levels = Levels(origin: origin)
        levels.push(0.8)
        levels.clear()
        #expect(levels.frame(at: at(steps: 1.1)).levels.last == 0)
    }

    @Test func neverFallsFarBehindTheVoice() {
        let levels = Levels(origin: origin)
        for i in 0..<20 { levels.push(Float(i) / 20) }
        // Only the newest five are kept: the 16th is played first.
        #expect(levels.frame(at: at(steps: 1.1)).levels.last == Float(15) / 20)
    }

    @Test func aLongGapStartsOverFromSilence() {
        let levels = Levels(origin: origin)
        levels.push(0.9)
        let frame = levels.frame(at: at(steps: 1000.5))
        #expect(frame.levels == [Float](repeating: 0, count: Levels.count))
        #expect(abs(frame.slide - 0.5) < 1e-6)
    }
}
