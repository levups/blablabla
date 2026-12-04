import Foundation
import Testing
@testable import Blablabla

/// The pill's bars: springs solved exactly, so the frame rate doesn't change
/// the motion.
struct BarsTests {
    /// Runs `bars` from 0 to `duration` seconds at `rate` frames a second.
    func run(_ bars: VoiceBars, rate: Double, for duration: Double, from start: Double = 0,
             voice: (Double) -> Double, paused: Bool = false) -> VoiceBars.Frame {
        var frame = bars.advance(to: start, voice: voice(start), paused: paused)
        for n in 1...Int((duration * rate).rounded()) {
            let t = start + Double(n) / rate
            frame = bars.advance(to: t, voice: voice(t), paused: paused)
        }
        return frame
    }

    @Test func theSpringIsTheSameInOneStepOrMany() {
        let once = VoiceBars.spring(-1, 0, 1.0 / 30)
        var many = (offset: -1.0, velocity: 0.0)
        for _ in 0..<4 { many = VoiceBars.spring(many.offset, many.velocity, 1.0 / 120) }
        #expect(abs(once.offset - many.offset) < 1e-12)
        #expect(abs(once.velocity - many.velocity) < 1e-12)
    }

    @Test func movesAlikeAt30_60And120Hz() {
        // The voice rises and falls as it would while speaking.
        let voice = { (t: Double) in t < 0.3 ? 0 : 0.5 + 0.3 * sin(t * 7) }
        let frames = [30.0, 60, 120].map { run(VoiceBars(), rate: $0, for: 1.5, voice: voice) }
        for frame in frames.dropFirst() {
            for (a, b) in zip(frames[0].heights, frame.heights) { #expect(abs(a - b) < 0.05) }
            #expect(abs(frames[0].glow - frame.glow) < 0.02)
        }
    }

    /// The first mock-up's spring, frame by frame at 60 Hz: the same
    /// overshoot, settled as soon.
    @Test func bouncesLikeTheMockUp() {
        var (h, v, peak) = (0.0, 0.0, 0.0)
        var mockUp: [Double] = []
        for _ in 0..<60 {
            v = (v + (1 - h) * 0.35) * 0.62
            h += v
            peak = max(peak, h)
            mockUp.append(h)
        }
        var spring = (offset: -1.0, velocity: 0.0), springPeak = 0.0
        var ours: [Double] = []
        for _ in 0..<60 {
            spring = VoiceBars.spring(spring.offset, spring.velocity, 1.0 / 60)
            springPeak = max(springPeak, 1 + spring.offset)
            ours.append(1 + spring.offset)
        }
        #expect(abs(peak - springPeak) < 0.04)
        // Both within 2 % of the target after a quarter of a second.
        #expect(mockUp[15...].allSatisfy { abs($0 - 1) < 0.02 })
        #expect(ours[15...].allSatisfy { abs($0 - 1) < 0.02 })
    }

    @Test func silenceBreathesLow() {
        let frame = run(VoiceBars(), rate: 60, for: 3, voice: { _ in 0 })
        #expect(frame.heights.allSatisfy { $0 > 0.02 && $0 < 0.12 })
        #expect(frame.glow < 0.01)
    }

    @Test func theCentreMovesMost() {
        let bars = VoiceBars()
        var (centre, edge) = (0.0, 0.0)
        _ = bars.advance(to: 0, voice: 0.8, paused: false)
        for n in 1...120 {
            let frame = bars.advance(to: Double(n) / 60, voice: 0.8, paused: false)
            centre += frame.heights[VoiceBars.count / 2]
            edge += frame.heights[0]
        }
        #expect(centre > edge * 2)
    }

    @Test func aPauseLaysThemFlat() {
        let bars = VoiceBars()
        _ = run(bars, rate: 60, for: 1, voice: { _ in 0.9 })
        let frame = run(bars, rate: 60, for: 1, from: 1, voice: { _ in 0.9 }, paused: true)
        #expect(frame.heights.allSatisfy { abs($0) < 0.01 })
        #expect(frame.rest > 0.99)
        #expect(frame.glow < 0.01)
    }

    @Test func reduceMotionNeverBounces() {
        let bars = VoiceBars(reduced: true)
        var previous = bars.advance(to: 0, voice: 0.9, paused: false).heights
        for n in 1...60 {
            let heights = bars.advance(to: Double(n) / 60, voice: 0.9, paused: false).heights
            for i in heights.indices {
                #expect(heights[i] >= previous[i])
                #expect(heights[i] <= VoiceBars.strength(0.9) * VoiceBars.reach(i) * 0.875 + 1e-9)
            }
            previous = heights
        }
        #expect(bars.advance(to: 2, voice: 0, paused: false).drift == 0)
    }

    @Test func anEarlierOrSameFrameChangesNothing() {
        let bars = VoiceBars()
        let frame = run(bars, rate: 60, for: 0.5, voice: { _ in 0.7 })
        #expect(bars.advance(to: 0.5, voice: 0.1, paused: false).heights == frame.heights)
        #expect(bars.advance(to: 0.2, voice: 0.1, paused: true).heights == frame.heights)
    }
}
