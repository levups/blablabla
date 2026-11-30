@preconcurrency import AVFoundation
import Foundation
import Speech

/// What the overlay shows while listening: the voice level history for the
/// waveform, and the live text (`final` never changes once written, `volatile`
/// is the engine's current guess for the audio after it).
@Observable
final class LiveText {
    static let levelCount = 40

    var final = ""
    var volatile = ""
    var levels = [Float](repeating: 0, count: LiveText.levelCount)
    var text: String { final + volatile }

    func push(_ level: Float) {
        levels.removeFirst()
        levels.append(level)
    }
}

/// One dictation: microphone → Apple's on-device SpeechAnalyzer, streamed.
final class Dictation {
    let live = LiveText()

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var levels: AsyncStream<Float>.Continuation?
    private var tasks: [Task<Void, Never>] = []
    private var results: Task<Void, Never>?

    static let analyzerOptions = SpeechAnalyzer.Options(
        priority: .userInitiated, modelRetention: .processLifetime)

    static func makeTranscriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale, transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    /// Loads the model ahead of the first dictation and keeps it for the
    /// process lifetime, so a shortcut press never waits for it.
    static func preheat(locale: Locale) async {
        let transcriber = makeTranscriber(locale)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                Log.write("downloading speech assets for \(locale.identifier)")
                try await request.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber], options: analyzerOptions)
            if let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) {
                try await analyzer.prepareToAnalyze(in: format)
            }
            await analyzer.cancelAndFinishNow()
        } catch {
            Log.write("preheat failed: \(error)")
        }
    }

    func start(locale: Locale, vocabulary: [String]) async throws {
        let transcriber = Self.makeTranscriber(locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: Self.analyzerOptions)
        self.analyzer = analyzer

        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = vocabulary
            do {
                try await analyzer.setContext(context)
            } catch {
                Log.write("vocabulary ignored: \(error)")
            }
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw DictationError.noFormat
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        let (levelStream, levelContinuation) = AsyncStream<Float>.makeStream(bufferingPolicy: .bufferingNewest(64))
        levels = levelContinuation

        let live = self.live
        results = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    if result.isFinal {
                        live.final += text
                        live.volatile = ""
                    } else {
                        live.volatile = text
                    }
                }
            } catch {
                Log.write("results ended: \(error)")
            }
        }
        tasks.append(Task {
            for await level in levelStream { live.push(level) }
        })

        try await analyzer.start(inputSequence: stream)

        let node = engine.inputNode
        let micFormat = node.outputFormat(forBus: 0)
        let feeder = Feeder(from: micFormat, to: format, into: continuation, levels: levelContinuation)
        // 100 ms is the smallest buffer macOS 27's tap accepts.
        try node.installThrowingTap(onBus: 0, bufferSize: AVAudioFrameCount(micFormat.sampleRate / 10),
                            format: micFormat, block: feeder.tap)
        engine.prepare()
        try engine.start()
    }

    /// Stops listening and returns the full text once the engine has
    /// finalised everything it heard.
    func finish() async -> String {
        stopMic()
        do {
            try await analyzer?.finalizeAndFinishThroughEndOfInput()
        } catch {
            Log.write("finalize failed: \(error)")
        }
        await results?.value
        return live.final.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        stopMic()
        results?.cancel()
        await analyzer?.cancelAndFinishNow()
    }

    private func stopMic() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        input?.finish()
        levels?.finish()
        tasks.forEach { $0.cancel() }
    }
}

enum DictationError: Error { case noFormat }

extension AVAudioNode {
    /// macOS 27's throwing tap. The Command Line Tools SDK only exposes it
    /// under its unrefined name; this gives it the shape Swift will have.
    func installThrowingTap(onBus bus: AVAudioNodeBus, bufferSize: AVAudioFrameCount,
                    format: AVAudioFormat?, block: @escaping AVAudioNodeTapBlock) throws {
        try __installTap(onBus: bus, bufferSize: bufferSize, format: format, error: (), block: block)
    }
}

/// Runs on the realtime audio thread: converts microphone buffers to the
/// analyzer's format and measures the voice level for the waveform.
nonisolated final class Feeder: @unchecked Sendable {
    /// Level readings per tap buffer, so the waveform moves every 25 ms.
    private static let slices = 4

    private let converter: AVAudioConverter?
    private let target: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let levels: AsyncStream<Float>.Continuation

    init(from source: AVAudioFormat, to target: AVAudioFormat,
         into input: AsyncStream<AnalyzerInput>.Continuation,
         levels: AsyncStream<Float>.Continuation) {
        converter = source == target ? nil : AVAudioConverter(from: source, to: target)
        self.target = target
        self.input = input
        self.levels = levels
    }

    var tap: AVAudioNodeTapBlock {
        { [self] buffer, _ in
            self.measure(buffer)
            self.feed(buffer)
        }
    }

    /// RMS per slice, mapped from dBFS (-55…-5) to 0…1.
    private func measure(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        let count = Int(buffer.frameLength)
        let size = max(1, count / Self.slices)
        var start = 0
        while start < count {
            let end = min(count, start + size)
            var sum: Float = 0
            for i in start..<end { sum += samples[i] * samples[i] }
            let rms = (sum / Float(end - start)).squareRoot()
            let db = 20 * log10(max(rms, 1e-7))
            levels.yield(min(1, max(0, (db + 55) / 50)))
            start = end
        }
    }

    private func feed(_ buffer: AVAudioPCMBuffer) {
        guard let converter else {
            input.yield(AnalyzerInput(buffer: buffer))
            return
        }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, out.frameLength > 0 {
            input.yield(AnalyzerInput(buffer: out))
        }
    }
}
