@preconcurrency import AVFoundation
import Speech
import Testing
@testable import Blablabla

/// Pausing from the overlay: the microphone's audio is dropped, so the
/// analyzer hears no silence it could punctuate, and the waveform gets nothing.
/// (The audio that does go through isn't checked here: creating an
/// `AnalyzerInput` traps in the test process.)
struct PauseTests {
    @Test func pausedFeederPassesNothingOn() async throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000,
                                                channels: 1, interleaved: false))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
        buffer.frameLength = 1600
        let (input, inputs) = AsyncStream<AnalyzerInput>.makeStream()
        let (levels, levelValues) = AsyncStream<Float>.makeStream()
        let paused = PauseFlag()
        paused.value.store(true, ordering: .relaxed)
        let feeder = Feeder(from: format, to: format, into: inputs, levels: levelValues, paused: paused)

        for frame in 0..<5 {
            feeder.tap(buffer, AVAudioTime(sampleTime: AVAudioFramePosition(frame * 1600), atRate: 16000))
        }
        #expect(feeder.buffers.load(ordering: .relaxed) == 0)

        // Finished streams hand back what was buffered, then end.
        inputs.finish()
        levelValues.finish()
        var fed = 0
        for await _ in input { fed += 1 }
        var measured = 0
        for await _ in levels { measured += 1 }
        #expect(fed == 0)
        #expect(measured == 0)
    }
}
