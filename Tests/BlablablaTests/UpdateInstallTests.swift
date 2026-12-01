import Foundation
import Testing
@testable import Blablabla

/// The in-app update installs only what it has checked.
struct UpdateInstallTests {
    @Test func readsTheChecksumOfTheArchive() {
        let sums = "abc123  Other.zip\nDEADBEEF  Blablabla.zip\n"
        #expect(Updater.checksum(of: "Blablabla.zip", in: sums) == "deadbeef")
        #expect(Updater.checksum(of: "Missing.zip", in: sums) == nil)
    }

    @Test func hashesLikeShasum() {
        // shasum -a 256 /dev/null
        #expect(Updater.sha256(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    /// The app, the installer and the release script pin the same key.
    @Test func everyCheckPinsTheSameKey() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for script in ["scripts/install.sh", "scripts/release.sh"] {
            let text = try String(contentsOf: root.appending(path: script), encoding: .utf8)
            #expect(text.contains(Updater.releaseRequirement), "\(script)")
        }
    }

    @Test func refusesAnAppNotSignedWithTheReleaseKey() {
        // The test runner itself is not signed with the release key.
        #expect(!Updater.isSignedByUs(Bundle.main.bundleURL))
    }
}
