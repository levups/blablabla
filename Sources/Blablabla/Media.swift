import AppKit
import CoreServices

/// What a music app says it is doing.
nonisolated enum PlayerState: Sendable, Equatable {
    case playing, paused, stopped
}

/// A music app Blablabla can pause during a dictation. Its calls block (they
/// wait for the app's answer), so they only run on `MusicPause`'s queue.
nonisolated protocol MediaPlayer: Sendable {
    var name: String { get }
    /// Nil when the app doesn't answer (quit, busy, not allowed).
    var state: PlayerState? { get }
    func pause()
    func play()
}

/// Which players to pause and which to play again: no system calls, so the
/// tests can drive it with fake players.
nonisolated enum MediaPause {
    /// Pauses the players that are playing, and returns them: the only ones
    /// to play again afterwards (music paused before the dictation stays so).
    static func pause(_ players: [any MediaPlayer]) -> [any MediaPlayer] {
        var paused: [any MediaPlayer] = []
        for player in players where player.state == .playing {
            player.pause()
            paused.append(player)
        }
        return paused
    }

    /// Plays again the players still paused: one the user started, stopped
    /// or quit meanwhile is left as it is.
    static func resume(_ players: [any MediaPlayer]) -> [any MediaPlayer] {
        var resumed: [any MediaPlayer] = []
        for player in players where player.state == .paused {
            player.play()
            resumed.append(player)
        }
        return resumed
    }
}

/// When to ask macOS for the Automation permission without being asked to:
/// no system calls, so the tests can drive it.
nonisolated enum MusicConsent {
    /// The running players (bundle identifiers) to ask about now: only with
    /// the option on, never while `busy` (a dictation, the welcome window,
    /// an earlier dialog still open), and once per player, even if the
    /// permission is reset later: a refusal is respected.
    static func toAsk(running: [String], asked: [String], pauseMusic: Bool, busy: Bool) -> [String] {
        guard pauseMusic, !busy else { return [] }
        return Set(running).subtracting(asked).sorted()
    }

    /// The players macOS was asked about, in `musicAsked`.
    static func asked(_ defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: "musicAsked") ?? []
    }

    static func remember(_ bundle: String, _ defaults: UserDefaults = .standard) {
        let asked = asked(defaults)
        if !asked.contains(bundle) { defaults.set(asked + [bundle], forKey: "musicAsked") }
    }
}

/// Pauses the music while you dictate and plays it again after (Settings ›
/// Dictation, on by default). Apple Events wait for each app's answer, so
/// they go through a serial queue: the microphone opens without waiting for
/// them, and a resume asked for before the pause is done (⎋ at once) still
/// comes after it.
nonisolated final class MusicPause: @unchecked Sendable {
    static let shared = MusicPause()

    private let queue = DispatchQueue(label: "fr.levups.blablabla.music", qos: .userInitiated)
    private let players: @Sendable () -> [any MediaPlayer]
    /// Where "music: paused …" lines go: the app's log, or nowhere in the
    /// tests, whose fake players must not land in the real log.
    private let write: @Sendable (String) -> Void
    /// Paused by us and not played again yet. Only touched on `queue`.
    private var paused: [any MediaPlayer] = []

    init(players: @escaping @Sendable () -> [any MediaPlayer] = AppleEventPlayer.running,
         log write: @escaping @Sendable (String) -> Void = { line in Task { @MainActor in Log.write(line) } }) {
        self.players = players
        self.write = write
    }

    func pause() {
        queue.async { [self] in
            let now = MediaPause.pause(players())
            paused += now
            log("paused", now)
        }
    }

    func resume() {
        queue.async { [self] in resumeOnQueue() }
    }

    /// At quit: the queue is gone with the process, so wait for it.
    func resumeNow() {
        queue.sync { resumeOnQueue() }
    }

    /// Returns once everything asked so far is done (for the tests).
    func wait() {
        queue.sync {}
    }

    private func resumeOnQueue() {
        let players = paused
        paused = []
        log("played again", MediaPause.resume(players))
    }

    private func log(_ what: String, _ players: [any MediaPlayer]) {
        guard !players.isEmpty else { return }
        let names = players.map(\.name).joined(separator: ", ")
        write("music: \(what) \(names)")
    }
}

/// Music or Spotify, asked with Apple Events. MediaRemote, which would know
/// about any player, answers "nothing playing" to apps other than Apple's,
/// and the media play/pause key toggles blindly (it would start music that
/// was off). Raw events rather than NSAppleScript: no script to compile, and
/// safe off the main thread. Sent to the process, never to the bundle, so a
/// player that has quit isn't launched again.
nonisolated struct AppleEventPlayer: MediaPlayer {
    /// Bundle identifier → its dictionary's suite, where `play` and `pause`
    /// live. Both name the player state `pPlS`, with the same values.
    static let known: [String: AEEventClass] = [
        "com.apple.Music": fourCharCode("hook"),
        "com.spotify.client": fourCharCode("spfy"),
    ]

    let name: String
    let bundle: String
    let pid: pid_t
    let suite: AEEventClass

    private var target: NSAppleEventDescriptor { NSAppleEventDescriptor(processIdentifier: pid) }

    /// The known players that are running and that Blablabla may control.
    /// Never asks: a consent dialog in the middle of a dictation would take
    /// the focus from the app the text goes to. The welcome window, Settings
    /// and `Controller` (at launch, or when a player opens) ask instead.
    @Sendable static func running() -> [any MediaPlayer] {
        runningPlayers().filter { $0.permission(ask: false) == noErr }
    }

    static func runningPlayers() -> [AppleEventPlayer] {
        // `runningApplications` may be read from any thread.
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundle = app.bundleIdentifier, let suite = known[bundle] else { return nil }
            return AppleEventPlayer(name: app.localizedName ?? bundle, bundle: bundle, pid: app.processIdentifier,
                                    suite: suite)
        }
    }

    /// Whether macOS lets Blablabla send it events (Privacy & Security ›
    /// Automation): noErr, or errAEEventNotPermitted once refused. With
    /// `ask`, shows the consent dialog the first time, and blocks until the
    /// user answers.
    func permission(ask: Bool) -> OSStatus {
        guard let desc = target.aeDesc else { return OSStatus(procNotFound) }
        return AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
    }

    var state: PlayerState? {
        guard let reply = send(Self.getPlayerState(to: target)),
              let value = reply.paramDescriptor(forKeyword: keyDirectObject)?.enumCodeValue else { return nil }
        switch value {
        case fourCharCode("kPSP"), fourCharCode("kPSF"), fourCharCode("kPSR"): return .playing
        case fourCharCode("kPSp"): return .paused
        default: return .stopped
        }
    }

    func pause() { _ = send(command("Paus")) }

    func play() { _ = send(command("Play")) }

    /// `get player state`: the `pPlS` property of the application.
    static func getPlayerState(to target: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: fourCharCode("core"), eventID: fourCharCode("getd"), targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        let property = NSAppleEventDescriptor.record()
            .coerce(toDescriptorType: fourCharCode("obj ")) ?? NSAppleEventDescriptor.record()
        property.setDescriptor(NSAppleEventDescriptor(typeCode: fourCharCode("prop")), forKeyword: fourCharCode("want"))
        property.setDescriptor(NSAppleEventDescriptor(enumCode: fourCharCode("prop")), forKeyword: fourCharCode("form"))
        property.setDescriptor(NSAppleEventDescriptor(typeCode: fourCharCode("pPlS")), forKeyword: fourCharCode("seld"))
        property.setDescriptor(.null(), forKeyword: fourCharCode("from"))
        event.setParam(property, forKeyword: keyDirectObject)
        return event
    }

    private func command(_ id: String) -> NSAppleEventDescriptor {
        .appleEvent(withEventClass: suite, eventID: fourCharCode(id), targetDescriptor: target,
                    returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    /// The reply, or nil on any error. Two seconds at most: a hung player
    /// mustn't hold the queue (and the next resume) for long.
    private func send(_ event: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        guard let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 2),
              (reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0) == 0 else { return nil }
        return reply
    }

    /// Whether macOS refused Blablabla any running player. With `ask`,
    /// shows the consent dialog for those never asked (it blocks, so off
    /// the main thread).
    static func anyDenied(ask: Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let denied = runningPlayers().map { player in
                    let status = player.permission(ask: ask)
                    if ask, status != OSStatus(procNotFound) { MusicConsent.remember(player.bundle) }
                    return status == OSStatus(errAEEventNotPermitted)
                }.contains(true)
                continuation.resume(returning: denied)
            }
        }
    }

    /// Shows macOS's consent dialog for `players` never asked, and remembers
    /// them as asked. It blocks until the user answers, so off the main thread.
    static func ask(_ players: [AppleEventPlayer]) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                for player in players where player.permission(ask: true) != OSStatus(procNotFound) {
                    MusicConsent.remember(player.bundle)
                }
                continuation.resume()
            }
        }
    }

    /// The permission of each running player, without asking.
    static func permissions() async -> [OSStatus] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runningPlayers().map { $0.permission(ask: false) })
            }
        }
    }
}

/// "hook" → 0x686F6F6B, the four-character codes of Apple Events.
nonisolated func fourCharCode(_ code: String) -> FourCharCode {
    code.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
}
