@preconcurrency import AVFoundation
import Foundation
import Speech
import Synchronization

/// What the overlay shows while listening: the voice level history for the
/// bars, and the live text (`final` never changes once written, `volatile`
/// is the engine's current guess for the audio after it).
@Observable
final class LiveText {
    let showsSubtitle: Bool

    init(showsSubtitle: Bool = true) { self.showsSubtitle = showsSubtitle }

    private(set) var final = ""
    private(set) var volatile = ""
    /// Not observed: the bars read it on every frame anyway, and 40
    /// changes a second would re-render every other view that reads it.
    let levels = Levels()
    var text: String { final + volatile }
    /// Listening suspended from the overlay: the bars settle flat and dim.
    var paused = false { didSet { if paused { levels.clear() } } }

    /// Keep the visible end of the confirmed text for the next guess. A guess
    /// can shrink again, revealing words it had pushed off screen.
    @ObservationIgnored private var confirmedTail = ""
    private(set) var shown = ""
    private(set) var revision = 0
    private(set) var words: [WordReveal.Word] = []
    /// Where the guess starts in `shown`, in UTF-16 units: its words are
    /// drawn dimmer, so a rewritten guess doesn't read as a jump.
    private(set) var guessStart = 0
    /// Whether words are still fading in: the overlay redraws the text every
    /// frame only then, and rests between the engine's blocks.
    private(set) var animating = false
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// The engine's latest result. A final one is appended and clears the
    /// guess in one step, so the words it confirms keep their place on
    /// screen instead of fading in again.
    func receive(_ result: String, isFinal: Bool) {
        if isFinal {
            final += result
            volatile = ""
        } else {
            volatile = result
        }
        guard showsSubtitle else { return }

        let new = confirmedTail + result
        // A composed and a decomposed accent compare equal in Swift, but
        // occupy different ranges in the layout.
        let changed = !new.utf8.elementsEqual(shown.utf8)
        let now = Date.now
        let next = changed ? WordReveal.schedule(new, after: shown, words: words, at: now) : words
        if isFinal {
            let window = SubtitleWindow(text: new, words: next)
            confirmedTail = window.raw
            guessStart = confirmedTail.utf16.count
            shown = confirmedTail
            words = window.words
        } else {
            shown = new
            words = next
        }
        guard changed else { return }
        revision += 1
        let end = (words.last?.start ?? now) + WordReveal.fade
        settling?.cancel()
        guard end > now else { animating = false; return }
        animating = true
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(end.timeIntervalSince(now) + 0.05))
            if !Task.isCancelled { self?.animating = false }
        }
    }
}

/// The voice level history behind the bars. Levels arrive four at a time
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

/// The live text appears word by word, as soon as the engine sends it: the
/// engine sends a block of words at a time, and each word fades in on its
/// own, a few tens of milliseconds after the one before, so a block reads as
/// words being spoken yet is fully shown within `budget`. (Typing characters
/// out at a steady pace always ran behind the engine, then caught up in
/// bursts.)
enum WordReveal {
    struct Word: Equatable {
        /// Its place in the text, in UTF-16 units like the text layout's
        /// character indices.
        var range: Range<Int>
        /// When it starts fading in.
        var start: Date
        /// It takes the place of a word of a rewritten guess: it fades in
        /// where it stands, without the line gliding back and forth for it.
        var inPlace = false
    }

    /// How long a word takes to fade in.
    static let fade: TimeInterval = 0.2
    /// The gap between two words of the same block.
    static let stagger: TimeInterval = 0.07
    /// Every word of a block is fully shown this long after the block came.
    static let budget: TimeInterval = 0.4

    /// The words of `text`: runs of non-whitespace, punctuation included.
    static func ranges(in text: String) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start: Int?
        var offset = 0
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                if let start { ranges.append(start..<offset) }
                start = nil
            } else if start == nil {
                start = offset
            }
            offset += scalar.utf16.count
        }
        if let start { ranges.append(start..<offset) }
        return ranges
    }

    /// The words of `new`, each with when it appears. The leading words
    /// unchanged since `old` keep their times, so a rewritten guess only
    /// fades in from the first word that changed; the words after it follow
    /// `stagger` apart, closer when there are many, never behind `budget`.
    static func schedule(_ new: String, after old: String, words: [Word], at now: Date) -> [Word] {
        let ranges = ranges(in: new)
        let (before, after) = (Array(old.utf16), Array(new.utf16))
        var kept = 0
        while kept < min(words.count, ranges.count), words[kept].range == ranges[kept],
              ranges[kept].upperBound <= before.count,
              before[ranges[kept]] == after[ranges[kept]] {
            kept += 1
        }
        let added = ranges.count - kept
        let latest = now + (budget - fade)
        // In reading order, even when the previous block is still fading in.
        let first = kept > 0 ? min(latest, max(now, words[kept - 1].start + stagger)) : now
        let step = added > 1 ? min(stagger, latest.timeIntervalSince(first) / Double(added - 1)) : 0
        return Array(words.prefix(kept)) + ranges[kept...].enumerated().map { index, range in
            Word(range: range, start: first + Double(index) * step, inPlace: kept + index < words.count)
        }
    }

    /// How far `word` has faded in at `date`, from 0 to 1.
    static func progress(of word: Word, at date: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(word.start) / fade))
    }
}

/// One dictation: microphone → Apple's on-device SpeechAnalyzer, streamed.
final class Dictation {
    let live = LiveText(showsSubtitle: Preferences.showText)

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
    private var stopped = false
    private var recovery: Task<Void, Never>?
    var interrupted: ((Error) -> Void)?

    private func interrupt(_ error: Error) {
        guard !stopped else { return }
        Log.write("audio interrupted: \(error)")
        stopMic()
        interrupted?(error)
    }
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
        let generation = model.generation
        model.state = .preparing
        let transcriber = makeTranscriber(locale)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                Log.write("downloading speech assets for \(locale.identifier)")
                try Task.checkCancellation()
                model.publish(.downloading(request.progress), for: generation)
                try await request.downloadAndInstall()
            }
            try Task.checkCancellation()
            let analyzer = SpeechAnalyzer(modules: [transcriber], options: analyzerOptions)
            if let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) {
                try Task.checkCancellation()
                if generation == model.generation { analyzerFormat = format }
                try await analyzer.prepareToAnalyze(in: format)
            }
            await analyzer.cancelAndFinishNow()
            try Task.checkCancellation()
            model.publish(.ready, for: generation)
            Log.write("preheat: speech model ready after \(Int(clock.duration(to: .now) / .milliseconds(1))) ms")
        } catch {
            guard !Task.isCancelled else { return }
            Log.write("preheat failed: \(error)")
            model.publish(.failed(error.localizedDescription), for: generation)
        }
    }

    /// The analyzer's input format, learnt at preheat so a dictation can open
    /// the microphone before the analyzer exists.
    private static var analyzerFormat: AVAudioFormat?

    /// After a language change: the next preheat learns the format again.
    static func forgetFormat() { analyzerFormat = nil }

    /// Opens the microphone first, so the bars move at once and no word
    /// is lost, then sets the analyzer up; audio waits in the stream meanwhile.
    func start(locale: Locale) async throws {
        let watchdog = Task { [weak self] in
            try await Task.sleep(for: .seconds(5))
            self?.interrupt(POSIXError(.ETIMEDOUT))
        }
        defer { watchdog.cancel() }
        let clock = ContinuousClock.now
        func step(_ name: String) { Log.write("start: \(name) at \(Int(clock.duration(to: .now) / .milliseconds(1))) ms") }

        let transcriber = Self.makeTranscriber(locale)
        guard let format = await Self.format(for: transcriber) else { throw DictationError.noFormat }
        // A cancelled format lookup must never reopen the shared engine.
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        let (stream, continuation) = Self.audioStream(of: AnalyzerInput.self)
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
        // No custom words here: SpeechTranscriber ignores `AnalysisContext.contextualStrings`
        // (measured, #15). `TextPolish` applies them to the text instead.

        results = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    live.receive(String(result.text.characters), isFinal: result.isFinal)
                }
            } catch {
                Log.write("results ended: \(error)")
                self?.interrupt(error)
            }
        }
        try await analyzer.start(inputSequence: stream)
        step("analyzer started")
    }

    private static func format(for transcriber: SpeechTranscriber) async -> AVAudioFormat? {
        if let analyzerFormat { return analyzerFormat }
        let generation = SpeechModel.shared.generation
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        if generation == SpeechModel.shared.generation { analyzerFormat = format }
        return format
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
        let feeder = Feeder(from: micFormat, to: format, into: input, levels: levels, paused: pausedFlag) { [weak self] in
            self?.interrupt(POSIXError(.ETIMEDOUT))
        }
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

    // About five seconds at the tap's 100 ms cadence. Never silently skip
    // a section of speech if the analyzer stops consuming its input.
    static func audioStream<Element>(of type: Element.Type) -> (AsyncStream<Element>, AsyncStream<Element>.Continuation) {
        AsyncStream.makeStream(bufferingPolicy: .bufferingOldest(50))
    }

    static func retryInput(delays: [Duration] = [.milliseconds(150), .milliseconds(400), .seconds(1)],
                           open: () throws -> Void) async throws {
        for delay in delays {
            try Task.checkCancellation()
            do { return try open() } catch {
                try await Task.sleep(for: delay)
            }
        }
        try Task.checkCancellation()
        try open()
    }

    private func reopenMic() {
        guard !stopped, recovery == nil, let format, let input, let levels else { return }
        Log.write("audio input changed: reopening the microphone")
        recovery = Task {
            defer { recovery = nil }
            do {
                try await Self.retryInput {
                    engine.inputNode.removeTap(onBus: 0)
                    engine.stop()
                    try startMic(format: format, input: input, levels: levels)
                }
            } catch {
                if !Task.isCancelled { interrupt(DictationError.noMicrophone) }
            }
        }
    }

    /// Stops listening and returns the full text once the engine has
    /// finalised everything it heard. Never waits more than `limit`: past
    /// it, whatever text is already final is returned.
    func finish(starting: Task<Void, Never>?, limit: Duration = .seconds(2)) async -> String {
        stopMic()
        // Under 300 ms of audio there is nothing to transcribe, and the
        // analyzer may never finalise an almost empty stream.
        if deliveredBuffers < 3 {
            starting?.cancel()
            await cancel()
            return ""
        }
        let analyzer = self.analyzer
        let results = self.results
        let done = await Self.firstOf(limit) {
            await starting?.value
            guard !Task.isCancelled else { return }
            do {
                try await analyzer?.finalizeAndFinishThroughEndOfInput()
            } catch {
                Log.write("finalize failed: \(error)")
            }
            await results?.value
        }
        if !done {
            starting?.cancel()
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
        _ = await Self.firstOf(.seconds(1)) { await analyzer?.cancelAndFinishNow() }
    }

    /// Runs `work`, returning true if it finished within `limit`.
    /// Both tasks run on the main actor, so `Race` needs no lock.
    static func firstOf(_ limit: Duration, _ work: @escaping () async -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            let race = Race(continuation)
            let worker = Task { await work(); race.finish(true) }
            Task {
                try? await Task.sleep(for: limit)
                worker.cancel()
                race.finish(false)
            }
        }
    }

    private func stopMic() {
        guard !stopped else { return }
        stopped = true
        recovery?.cancel()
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
    private(set) var generation = 0

    func reset() {
        generation += 1
        state = .unknown
        Dictation.forgetFormat()
    }

    func publish(_ value: State, for generation: Int) {
        guard generation == self.generation else { return }
        state = value
    }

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
/// the bars.
nonisolated final class Feeder: @unchecked Sendable {
    /// Level readings per tap buffer, so the bars move every 25 ms.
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
    private let overflow: @MainActor @Sendable () -> Void
    private let overloaded = Atomic<Bool>(false)
    private let paused: PauseFlag
    /// Buffers passed on to the analyzer (not those dropped while paused).
    let buffers = Atomic<Int>(0)

    init(from source: AVAudioFormat, to target: AVAudioFormat,
         into input: AsyncStream<AnalyzerInput>.Continuation,
         levels: AsyncStream<Float>.Continuation, paused: PauseFlag,
         overflow: @escaping @MainActor @Sendable () -> Void = {}) {
        self.overflow = overflow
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
            // Paused: dropped, so the analyzer and the bars get nothing.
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
    /// bars' height and a raised voice reaches the top.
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

    private func submit(_ buffer: AVAudioPCMBuffer) {
        if case .dropped = input.yield(AnalyzerInput(buffer: buffer)),
           !overloaded.exchange(true, ordering: .relaxed) {
            Task { @MainActor [overflow] in overflow() }
        }
    }

    private func feed(_ buffer: AVAudioPCMBuffer) {
        guard let converter else {
            submit(buffer)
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
            submit(out)
        }
    }
}
