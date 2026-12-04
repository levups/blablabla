@preconcurrency import AVFoundation
import Foundation
import Speech
import Synchronization

/// What the overlay shows while listening: the voice level history for the
/// waveform, and the live text (`final` never changes once written, `volatile`
/// is the engine's current guess for the audio after it).
@Observable
final class LiveText {
    var final = "" { didSet { retarget() } }
    var volatile = "" { didSet { retarget() } }
    /// Not observed: the waveform reads it on every frame anyway, and 40
    /// changes a second would re-render every other view that reads it.
    let levels = Levels()
    var text: String { final + volatile }
    /// Listening suspended from the overlay: the waveform goes flat and dims.
    var paused = false { didSet { if paused { levels.clear() } } }

    /// The text being typed out on screen (`text` as of its last change).
    private(set) var target = ""
    /// Whether the cursor is still moving: the overlay redraws the text
    /// every frame only then, and rests between the engine's blocks.
    private(set) var typing = false
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// Characters over which a typed character fades in.
    static let fadeSpan = 2.0
    /// Stiffness of the typing cursor's spring (per second): a new block is
    /// about 90 % typed after 4 / `stiffness` seconds (0.4 s).
    static let stiffness = 10.0

    // The typing cursor, in UTF-16 units like the text layout's character
    // indices, follows a critically damped spring towards the end of
    // `target`: it speeds up, then settles, like a window opening. Each
    // segment is a closed form in time, so the overlay can draw it at the
    // display's full frame rate; a new block starts a new segment from the
    // current position and speed, so the motion never jerks.
    @ObservationIgnored private var segmentStart = Date.now
    @ObservationIgnored private var segmentFrom = 0.0
    @ObservationIgnored private var segmentSpeed = 0.0
    @ObservationIgnored private var segmentTo = 0.0

    private func cursor(at date: Date) -> (position: Double, speed: Double) {
        let ω = Self.stiffness
        let τ = max(0, date.timeIntervalSince(segmentStart))
        let c1 = segmentFrom - segmentTo
        let c2 = segmentSpeed + ω * c1
        let decay = exp(-ω * τ)
        return (segmentTo + (c1 + c2 * τ) * decay, (c2 - ω * (c1 + c2 * τ)) * decay)
    }

    /// The typing cursor at `date`. It aims `fadeSpan` past the end, so the
    /// last characters always finish fading in and end up sharp.
    func revealed(at date: Date) -> Double {
        min(segmentTo, max(0, cursor(at: date).position))
    }

    /// The engine sends text in blocks about once a second. A revised guess
    /// keeps the characters that did not change; characters already sharp
    /// never step back into their fade.
    private func retarget() {
        let new = text
        guard new != target else { return }
        let now = Date.now
        let current = cursor(at: now)
        let kept = Double(new.commonPrefix(with: target).utf16.count) + Self.fadeSpan
        let position = min(revealed(at: now), kept)
        segmentStart = now
        segmentFrom = position
        segmentSpeed = position < current.position ? 0 : max(0, current.speed)
        segmentTo = Double(new.utf16.count) + Self.fadeSpan
        target = new
        typing = true
        settling?.cancel()
        // The spring is within a hundredth of a character after ~1 s.
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { self?.typing = false }
        }
    }
}

/// The voice level history behind the waveform. Levels arrive four at a time
/// every 100 ms; they are played out one per `stepInterval`, on the clock of
/// the frame being drawn rather than a timer's: a timer fires late (every
/// ~29 ms instead of 25 on the main actor), and the bars stood still until
/// it did, a hitch every step.
final class Levels {
    static let count = 48
    static let stepInterval: TimeInterval = 0.025

    private(set) var history = [Float](repeating: 0, count: Levels.count)
    private var queue: [Float] = []
    /// When step 0 was due, and how many steps have been played since.
    private let origin: Date
    private var played = 0

    init(origin: Date = .now) { self.origin = origin }

    func push(_ level: Float) {
        queue.append(level)
        // Never fall behind the voice by more than ~125 ms.
        if queue.count > 5 { queue.removeFirst(queue.count - 5) }
    }

    func clear() { queue.removeAll() }

    /// The levels to draw at `date`, and how far (0…1) they have slid
    /// towards the next step. Plays every step due by then (silence when
    /// nothing is queued); an earlier date than the last one changes nothing.
    func frame(at date: Date) -> (levels: [Float], slide: Double) {
        let position = max(0, date.timeIntervalSince(origin) / Self.stepInterval)
        let due = Int(position)
        if due - played >= Self.count {
            history = [Float](repeating: 0, count: Self.count)
            queue.removeAll()
        } else {
            for _ in played..<max(played, due) {
                history.removeFirst()
                history.append(queue.isEmpty ? 0 : queue.removeFirst())
            }
        }
        played = max(played, due)
        return (history, min(1, max(0, position - Double(played))))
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
    /// Shared by every feeder of this dictation (a device change makes a
    /// new one), and settable before the first exists.
    private let pausedFlag = PauseFlag()

    /// Suspends listening without ending the dictation: the microphone stays
    /// open but its audio is dropped, so the analyzer neither hears nor waits
    /// through the pause. Its input carries on as if there had been none:
    /// no silence goes in that it could punctuate (and so turn « à la ligne »
    /// said after the pause into a line break), and the text so far stays.
    var paused: Bool {
        get { pausedFlag.value.load(ordering: .relaxed) }
        set {
            guard newValue != paused else { return }
            pausedFlag.value.store(newValue, ordering: .relaxed)
            live.paused = newValue
            if newValue {
                pausedAt = .now
            } else if let pausedAt {
                pausedBefore += pausedAt.duration(to: .now)
                self.pausedAt = nil
            }
            Log.write(newValue ? "paused" : "resumed")
        }
    }

    private var pausedAt: ContinuousClock.Instant?
    private var pausedBefore = Duration.zero

    /// Time spent paused up to `instant`: not dictating, so left out of the
    /// dictation's duration in the history (and the time it saved).
    func pausedTime(until instant: ContinuousClock.Instant) -> Duration {
        pausedBefore + (pausedAt.map { max(.zero, $0.duration(to: instant)) } ?? .zero)
    }

    static let analyzerOptions = SpeechAnalyzer.Options(
        priority: .userInitiated, modelRetention: .processLifetime)

    static func makeTranscriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale, transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    /// Loads the model ahead of the first dictation and keeps it for the
    /// process lifetime, so a shortcut press never waits for it. On a Mac
    /// that never dictated in this language, macOS downloads the model
    /// first; `SpeechModel.shared` tells the UI where that stands.
    static func preheat(locale: Locale) async {
        // Builds the input unit and allocates its resources without starting
        // capture, so the microphone indicator stays off.
        let clock = ContinuousClock.now
        Microphone.apply(to: sharedEngine)
        _ = sharedEngine.inputNode.outputFormat(forBus: 0)
        sharedEngine.prepare()
        Log.write("preheat: audio engine ready in \(Int(clock.duration(to: .now) / .milliseconds(1))) ms")
        let model = SpeechModel.shared
        model.state = .preparing
        let transcriber = makeTranscriber(locale)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                Log.write("downloading speech assets for \(locale.identifier)")
                model.state = .downloading(request.progress)
                try await request.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber], options: analyzerOptions)
            if let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) {
                analyzerFormat = format
                try await analyzer.prepareToAnalyze(in: format)
            }
            await analyzer.cancelAndFinishNow()
            model.state = .ready
            Log.write("preheat: speech model ready after \(Int(clock.duration(to: .now) / .milliseconds(1))) ms")
        } catch {
            Log.write("preheat failed: \(error)")
            model.state = .failed(error.localizedDescription)
        }
    }

    /// The analyzer's input format, learnt at preheat so a dictation can open
    /// the microphone before the analyzer exists.
    private static var analyzerFormat: AVAudioFormat?

    /// After a language change: the next preheat learns the format again.
    static func forgetFormat() { analyzerFormat = nil }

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
            for await level in levelStream { live.levels.push(level) }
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

    /// The analyzer format, kept so the microphone can be reopened on
    /// another device mid-dictation.
    private var format: AVAudioFormat?
    /// Buffers delivered by earlier feeders (before a device change).
    private var earlierBuffers = 0
    private var deviceObserver: NSObjectProtocol?

    private var deliveredBuffers: Int {
        earlierBuffers + (feeder?.buffers.load(ordering: .relaxed) ?? 0)
    }

    private func startMic(format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation,
                          levels: AsyncStream<Float>.Continuation) throws {
        self.format = format
        do {
            try openMic(format: format, input: input, levels: levels)
        } catch let error as NSError where error.code == Int(kAudioUnitErr_FormatNotSupported) {
            // -10868: the hardware's rate moved between reading it and
            // starting (Bluetooth renegotiating, say). Once more, read afresh.
            Log.write("microphone format changed while opening: retrying")
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            try openMic(format: format, input: input, levels: levels)
        }
        // AirPods connecting, a USB mic unplugged: the engine stops itself.
        // Reopen on whatever input macOS now uses, in the same stream.
        if deviceObserver == nil {
            deviceObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reopenMic() }
            }
        }
    }

    private func openMic(format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation,
                         levels: AsyncStream<Float>.Continuation) throws {
        Microphone.apply(to: engine)
        let node = engine.inputNode
        let micFormat = Self.tapFormat(of: node)
        guard micFormat.sampleRate > 0, micFormat.channelCount > 0 else { throw DictationError.noMicrophone }
        earlierBuffers = deliveredBuffers
        let feeder = Feeder(from: micFormat, to: format, into: input, levels: levels, paused: pausedFlag)
        self.feeder = feeder
        let bufferSize = AVAudioFrameCount(micFormat.sampleRate / 10) // 100 ms, the new tap's minimum
        try node.installThrowingTap(onBus: 0, bufferSize: bufferSize, format: micFormat, block: feeder.tap)
        engine.prepare()
        try engine.start()
    }

    /// The input node's output side keeps the format of the device the engine
    /// first saw: switching `CurrentDevice` (Microphone.apply) doesn't update
    /// it, even on a new engine, so AirPods at 24 kHz and an interface at
    /// 44.1 kHz don't match. A tap must run at the hardware's rate, so the
    /// hardware side, which does follow the switch, decides.
    private static func tapFormat(of node: AVAudioInputNode) -> AVAudioFormat {
        let configured = node.outputFormat(forBus: 0)
        let hardware = node.inputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0,
              hardware.sampleRate != configured.sampleRate || hardware.channelCount != configured.channelCount
        else { return configured }
        Log.write("microphone format: \(Int(configured.sampleRate)) Hz × \(configured.channelCount) → "
                  + "\(Int(hardware.sampleRate)) Hz × \(hardware.channelCount)")
        // Past 2 channels there is no standard format without a layout; the
        // hardware side is already Float32, deinterleaved there.
        return AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate,
                             channels: hardware.channelCount) ?? hardware
    }

    private func reopenMic() {
        guard let format, let input, let levels else { return }
        Log.write("audio input changed: reopening the microphone")
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        do {
            try startMic(format: format, input: input, levels: levels)
        } catch {
            Log.write("microphone reopen failed: \(error)")
        }
    }

    /// Stops listening and returns the full text once the engine has
    /// finalised everything it heard. Never waits more than `limit`: past
    /// it, whatever text is already final is returned.
    func finish(limit: Duration = .seconds(2)) async -> String {
        // Under 300 ms of audio there is nothing to transcribe, and the
        // analyzer may never finalise an almost empty stream.
        if deliveredBuffers < 3 {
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
        if let deviceObserver { NotificationCenter.default.removeObserver(deviceObserver) }
        deviceObserver = nil
        if feeder != nil { Log.write("mic delivered \(deliveredBuffers) buffers") }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        input?.finish()
        levels?.finish()
        tasks.forEach { $0.cancel() }
    }
}

/// Whether a dictation is paused, read on the realtime audio thread.
nonisolated final class PauseFlag: Sendable {
    let value = Atomic<Bool>(false)
}

private final class Race {
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

    func finish(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

enum DictationError: LocalizedError {
    case noFormat, noMicrophone

    var errorDescription: String? {
        switch self {
        case .noFormat: String(localized: "the dictation model isn't ready yet")
        case .noMicrophone: String(localized: "no microphone is available")
        }
    }
}

/// Where the on-device speech model stands, for the welcome window and the
/// messages shown when a dictation cannot start.
@Observable
final class SpeechModel {
    static let shared = SpeechModel()

    enum State {
        case unknown, preparing, ready
        case downloading(Progress)
        case failed(String)
    }

    var state = State.unknown

    var isReady: Bool {
        if case .ready = state { true } else { false }
    }
}

extension AVAudioNode {
    /// macOS 27's throwing tap. The Command Line Tools SDK only exposes it
    /// under its unrefined name; this gives it the shape Swift will have.
    func installThrowingTap(onBus bus: AVAudioNodeBus, bufferSize: AVAudioFrameCount,
                    format: AVAudioFormat?, block: @escaping AVAudioNodeTapBlock) throws {
        try __installTap(onBus: bus, bufferSize: bufferSize, format: format, error: (), block: block)
    }
}

/// Runs on the realtime audio thread: mixes the microphone's channels down to
/// one, converts it to the analyzer's format and measures the voice level for
/// the waveform.
nonisolated final class Feeder: @unchecked Sendable {
    /// Level readings per tap buffer, so the waveform moves every 25 ms.
    private static let slices = 4
    /// Below about -80 dBFS a channel carries no sound: an audio interface's
    /// empty inputs, left out of the mix so they don't make the voice quieter.
    private static let silence: Float = 1e-4

    /// Mono at the microphone's rate, when it has several channels.
    private let mono: AVAudioFormat?
    private let converter: AVAudioConverter?
    private let target: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let levels: AsyncStream<Float>.Continuation
    private let reported = Atomic<Bool>(false)
    private let paused: PauseFlag
    /// Buffers passed on to the analyzer (not those dropped while paused).
    let buffers = Atomic<Int>(0)

    init(from source: AVAudioFormat, to target: AVAudioFormat,
         into input: AsyncStream<AnalyzerInput>.Continuation,
         levels: AsyncStream<Float>.Continuation, paused: PauseFlag = PauseFlag()) {
        self.paused = paused
        // An interface with 4 inputs (2 microphones and a loopback, say) has no
        // standard layout: AVAudioConverter can't take it down to the analyzer's
        // mono, and dictations came out empty. Mixed here instead.
        var source = source
        if source.channelCount > 1, !source.isInterleaved, source.commonFormat == .pcmFormatFloat32 {
            mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate,
                                 channels: 1, interleaved: false)
            source = mono ?? source
        } else {
            mono = nil
        }
        converter = source == target ? nil : AVAudioConverter(from: source, to: target)
        if source != target, converter == nil { Task { @MainActor [source] in Log.write("audio: no converter from \(source) to \(target)") } }
        self.target = target
        self.input = input
        self.levels = levels
    }

    var tap: AVAudioNodeTapBlock {
        { [self] buffer, _ in
            // Paused: dropped, so the analyzer and the waveform get nothing.
            if self.paused.value.load(ordering: .relaxed) { return }
            self.buffers.add(1, ordering: .relaxed)
            let buffer = self.mixed(buffer)
            self.measure(buffer)
            self.feed(buffer)
        }
    }

    /// The average of the channels that carry sound (the first one if none does).
    private func mixed(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        guard let mono, let channels = buffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let mix = out.floatChannelData?[0] else { return buffer }
        let count = Int(buffer.frameLength)
        out.frameLength = buffer.frameLength
        var live: [UnsafeMutablePointer<Float>] = []
        for c in 0..<Int(buffer.format.channelCount) {
            let samples = channels[c]
            var sum: Float = 0
            for i in 0..<count { sum += samples[i] * samples[i] }
            if count > 0, (sum / Float(count)).squareRoot() > Self.silence { live.append(samples) }
        }
        if live.isEmpty { live = [channels[0]] }
        let scale = 1 / Float(live.count)
        for i in 0..<count {
            var value: Float = 0
            for samples in live { value += samples[i] }
            mix[i] = value * scale
        }
        return out
    }

    /// RMS per slice, mapped from dBFS (-50…-10) to 0…1: room noise stays
    /// near the floor, normal speech (about -30 dBFS) fills half the
    /// waveform's height and a raised voice reaches the top.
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
            levels.yield(min(1, max(0, (db + 50) / 40)))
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
        if let error {
            // Once per dictation: the text would come out empty with no clue why.
            if !reported.exchange(true, ordering: .relaxed) { Task { @MainActor in Log.write("audio: conversion failed: \(error)") } }
        } else if out.frameLength > 0 {
            input.yield(AnalyzerInput(buffer: out))
        }
    }
}
