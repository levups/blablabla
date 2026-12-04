import Foundation
import Synchronization
import Testing
@testable import Blablabla

/// Pausing the music while dictating: only what was playing is paused, and
/// only what is still paused plays again. Fake players: the real ones would
/// get Apple Events.
struct MediaTests {
    /// A player whose state the test sets, recording what it was told.
    final class FakePlayer: MediaPlayer, @unchecked Sendable {
        let name: String
        private let current: Mutex<PlayerState?>
        private let calls = Mutex<[String]>([])

        init(_ name: String, _ state: PlayerState?) {
            self.name = name
            current = Mutex(state)
        }

        var state: PlayerState? { current.withLock { $0 } }
        var log: [String] { calls.withLock { $0 } }

        func set(_ state: PlayerState?) { current.withLock { $0 = state } }

        func pause() {
            calls.withLock { $0.append("pause") }
            current.withLock { if $0 == .playing { $0 = .paused } }
        }

        func play() {
            calls.withLock { $0.append("play") }
            current.withLock { if $0 != nil { $0 = .playing } }
        }
    }

    @Test func pausesOnlyWhatPlays() {
        let music = FakePlayer("Music", .playing)
        let spotify = FakePlayer("Spotify", .paused)
        let silent = FakePlayer("Quit", nil)
        let paused = MediaPause.pause([music, spotify, silent])
        #expect(paused.map(\.name) == ["Music"])
        #expect(music.log == ["pause"])
        #expect(spotify.log.isEmpty)
        #expect(silent.log.isEmpty)
    }

    @Test func resumesOnlyWhatIsStillPaused() {
        let music = FakePlayer("Music", .playing)
        let spotify = FakePlayer("Spotify", .playing)
        let quit = FakePlayer("Quit", .playing)
        let paused = MediaPause.pause([music, spotify, quit])
        // Meanwhile the user stopped Spotify, and the third player quit.
        spotify.set(.stopped)
        quit.set(nil)
        let resumed = MediaPause.resume(paused)
        #expect(resumed.map(\.name) == ["Music"])
        #expect(music.state == .playing)
        #expect(spotify.log == ["pause"])
        #expect(quit.log == ["pause"])
    }

    @Test func musicPausedBeforeStaysPaused() {
        let music = FakePlayer("Music", .paused)
        let coordinator = MusicPause(players: { [music] }, log: { _ in })
        coordinator.pause()
        coordinator.resume()
        coordinator.wait()
        #expect(music.log.isEmpty)
        #expect(music.state == .paused)
    }

    @Test func resumeRightAfterPauseComesAfterIt() {
        let music = FakePlayer("Music", .playing)
        let coordinator = MusicPause(players: { [music] }, log: { _ in })
        // ⎋ at once: the resume is asked before the pause has run.
        coordinator.pause()
        coordinator.resume()
        coordinator.wait()
        #expect(music.log == ["pause", "play"])
        #expect(music.state == .playing)
    }

    @Test func backToBackDictations() {
        let music = FakePlayer("Music", .playing)
        let coordinator = MusicPause(players: { [music] }, log: { _ in })
        coordinator.pause()
        coordinator.resume()
        coordinator.pause()
        coordinator.wait()
        #expect(music.state == .paused)
        coordinator.resume()
        coordinator.wait()
        #expect(music.log == ["pause", "play", "pause", "play"])
        #expect(music.state == .playing)
    }

    @Test func resumeWithNothingPausedDoesNothing() {
        let music = FakePlayer("Music", .playing)
        let coordinator = MusicPause(players: { [music] }, log: { _ in })
        coordinator.resume()
        coordinator.resumeNow()
        #expect(music.log.isEmpty)
    }

    /// The codes come from the players' dictionaries; nothing is sent here.
    @Test func fourCharCodes() {
        #expect(fourCharCode("hook") == 0x686F_6F6B)
        #expect(fourCharCode("kPSP") == 0x6B50_5350)
        #expect(AppleEventPlayer.known["com.spotify.client"] == fourCharCode("spfy"))
    }

    @Test func playerStateEventIsBuiltNotSent() throws {
        let event = AppleEventPlayer.getPlayerState(to: NSAppleEventDescriptor(processIdentifier: 0))
        #expect(event.eventClass == fourCharCode("core"))
        #expect(event.eventID == fourCharCode("getd"))
        let property = try #require(event.paramDescriptor(forKeyword: fourCharCode("----")))
        #expect(property.descriptorType == fourCharCode("obj "))
        #expect(property.forKeyword(fourCharCode("seld"))?.typeCodeValue == fourCharCode("pPlS"))
    }
}
