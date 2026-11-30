@preconcurrency import AVFoundation
import Foundation
import Speech
import Synchronization

/// What the overlay shows while listening: the voice level history for the
/// waveform, and the live text (`final` never changes once written, `volatile`
/// is the engine's current guess for the audio after it).
@Observable
final class LiveText {
    static let levelCount = 48
    /// Levels arrive four at a time every 100 ms; they are played out one per
    /// step so the waveform scrolls at a steady pace.
    static let stepInterval: TimeInterval = 0.025

    var final = "" { didSet { retarget() } }
    var volatile = "" { didSet { retarget() } }
    var levels = [Float](repeating: 0, count: LiveText.levelCount)
    var lastStep = Date.now
    var text: String { final + volatile }

    /// The text being typed out on screen (`text` as of its last change).
    private(set) var target = ""
    // The typing cursor is a pure function of time, so the overlay can draw
    // it at the display's full frame rate: from `revealBase` characters at
    // `revealTime`, advancing `revealRate` characters per second.
    @ObservationIgnored private var revealBase = 0.0
    @ObservationIgnored private var revealTime = Date.now
    @ObservationIgnored private var revealRate = 30.0

    /// Characters over which a typed character fades in.
    static let fadeSpan = 3.0

    /// How many characters of `target` are typed at `date` (fractional: the
    /// next character is part-way in). It runs `fadeSpan` past the end, so
    /// the last characters always finish fading in and end up sharp.
    func revealed(at date: Date) -> Double {
        min(Double(target.count) + Self.fadeSpan,
            revealBase + revealRate * max(0, date.timeIntervalSince(revealTime)))
    }

    /// The engine sends text in blocks about once a second: type each block
    /// out so it is done just before the next one arrives. A revised guess
    /// keeps the characters that did not change.
    private func retarget() {
        let new = text
        guard new != target else { return }
        let now = Date.now
        let kept = Double(new.commonPrefix(with: target).count)
        // Characters already sharp stay sharp: never step back into their fade.
        revealBase = min(revealed(at: now), kept + Self.fadeSpan)
        revealTime = now
        revealRate = max(28, (Double(new.count) - revealBase) / 0.7)
        target = new
    }

    @ObservationIgnored private var queue: [Float] = []

    func push(_ level: Float) {
        queue.append(level)
        // Never fall behind the voice by more than ~200 ms.
        if queue.count > 8 { queue.removeFirst(queue.count - 8) }
    }

    /// Advances the waveform by one step (silence when nothing is queued).
    func step() {
        levels.removeFirst()
        levels.append(queue.isEmpty ? 0 : queue.removeFirst())
        lastStep = .now
    }
}

/// One dictation: microphone → Apple's on-device SpeechAnalyzer, streamed.
final class Dictation {
    let live = LiveText()

    /// One engine for the app's lifetime: creating and first starting one
    /// costs ~1.6 s of CoreAudio set-up, paid once at launch by `preheat`.
    private static let sharedEngine = AVAudioEngine()
    private var engine: AVAudioEngine { Self.sharedEngine }
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var levels: AsyncStream<Float>.Continuation?
    private var tasks: [Task<Void, Never>] = []
    private var results: Task<Void, Never>?
    private var feeder: Feeder?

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
        // Builds the input unit and allocates its resources without starting
        // capture, so the microphone indicator stays off.
        let clock = ContinuousClock.now
        _ = sharedEngine.inputNode.outputFormat(forBus: 0)
        sharedEngine.prepare()
        Log.write("preheat: audio engine ready in \(Int(clock.duration(to: .now) / .milliseconds(1))) ms")
        let transcriber = makeTranscriber(locale)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                Log.write("downloading speech assets for \(locale.identifier)")
                try await request.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber], options: analyzerOptions)
            if let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) {
                analyzerFormat = format
                try await analyzer.prepareToAnalyze(in: format)
            }
            await analyzer.cancelAndFinishNow()
        } catch {
            Log.write("preheat failed: \(error)")
        }
    }

    /// The analyzer's input format, learnt at preheat so a dictation can open
    /// the microphone before the analyzer exists.
    private static var analyzerFormat: AVAudioFormat?

    /// Opens the microphone first, so the waveform moves at once and no word
    /// is lost, then sets the analyzer up; audio waits in the stream meanwhile.
    func start(locale: Locale, vocabulary: [String]) async throws {
        let clock = ContinuousClock.now
        func step(_ name: String) { Log.write("start: \(name) at \(Int(clock.duration(to: .now) / .milliseconds(1))) ms") }

        let transcriber = Self.makeTranscriber(locale)
        guard let format = await Self.format(for: transcriber) else { throw DictationError.noFormat }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        let (levelStream, levelContinuation) = AsyncStream<Float>.makeStream(bufferingPolicy: .bufferingNewest(64))
        levels = levelContinuation
        let live = self.live
        tasks.append(Task {
            for await level in levelStream { live.push(level) }
        })
        tasks.append(Task {
            while !Task.isCancelled {
                live.step()
                try? await Task.sleep(for: .seconds(LiveText.stepInterval))
            }
        })
        try startMic(format: format, input: continuation, levels: levelContinuation)
        step("mic open")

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
            step("vocabulary set")
        }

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
        try await analyzer.start(inputSequence: stream)
        step("analyzer started")
    }

    private static func format(for transcriber: SpeechTranscriber) async -> AVAudioFormat? {
        if let analyzerFormat { return analyzerFormat }
        analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        return analyzerFormat
    }

    private func startMic(format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation,
                          levels: AsyncStream<Float>.Continuation) throws {
        let node = engine.inputNode
        let micFormat = node.outputFormat(forBus: 0)
        let feeder = Feeder(from: micFormat, to: format, into: input, levels: levels)
        self.feeder = feeder
        let bufferSize = AVAudioFrameCount(micFormat.sampleRate / 10) // 100 ms, the new tap's minimum
        try node.installThrowingTap(onBus: 0, bufferSize: bufferSize, format: micFormat, block: feeder.tap)
        engine.prepare()
        try engine.start()
    }

    /// Stops listening and returns the full text once the engine has
    /// finalised everything it heard. Never waits more than `limit`: past
    /// it, whatever text is already final is returned.
    func finish(limit: Duration = .seconds(2)) async -> String {
        // Under 300 ms of audio there is nothing to transcribe, and the
        // analyzer may never finalise an almost empty stream.
        if (feeder?.buffers.load(ordering: .relaxed) ?? 0) < 3 {
            await cancel()
            return ""
        }
        stopMic()
        let analyzer = self.analyzer
        let results = self.results
        let done = await firstOf(limit) {
            do {
                try await analyzer?.finalizeAndFinishThroughEndOfInput()
            } catch {
                Log.write("finalize failed: \(error)")
            }
            await results?.value
        }
        if !done {
            Log.write("finalize timed out after \(limit)")
            results?.cancel()
            Task { await analyzer?.cancelAndFinishNow() }
        }
        return live.final.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        stopMic()
        results?.cancel()
        let analyzer = self.analyzer
        _ = await firstOf(.seconds(1)) { await analyzer?.cancelAndFinishNow() }
    }

    /// Runs `work`, returning true if it finished within `limit`.
    /// Both tasks run on the main actor, so `Race` needs no lock.
    private func firstOf(_ limit: Duration, _ work: @escaping () async -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            let race = Race(continuation)
            Task { await work(); race.finish(true) }
            Task { try? await Task.sleep(for: limit); race.finish(false) }
        }
    }

    private func stopMic() {
        if let feeder { Log.write("mic delivered \(feeder.buffers.load(ordering: .relaxed)) buffers") }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        input?.finish()
        levels?.finish()
        tasks.forEach { $0.cancel() }
    }
}

private final class Race {
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

    func finish(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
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
    let buffers = Atomic<Int>(0)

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
            self.buffers.add(1, ordering: .relaxed)
            self.measure(buffer)
            self.feed(buffer)
        }
    }

    /// RMS per slice, mapped from dBFS (-55…0) to 0…1 on a gentle curve, so
    /// normal speech fills about two thirds and only loud peaks reach the top.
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
            let linear = min(1, max(0, (db + 55) / 55))
            levels.yield(pow(linear, 1.5))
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
