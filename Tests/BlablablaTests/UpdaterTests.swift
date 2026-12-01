import Testing
@testable import Blablabla

struct UpdaterTests {
    @Test(arguments: [
        ("1.0.1", "1.0.0", true), ("1.1", "1.0.9", true), ("2.0.0", "1.9.9", true),
        ("1.0.0", "1.0.0", false), ("1.0", "1.0.0", false), ("0.9.9", "1.0.0", false),
    ])
    func comparesVersions(candidate: String, current: String, newer: Bool) {
        #expect(Updater.isNewer(candidate, than: current) == newer)
    }

    @Test(arguments: ["1.0.0", "1.2", "10.20.30.40"])
    func acceptsVersions(version: String) {
        #expect(Updater.isVersion(version))
    }

    /// The version goes into a shell command: anything else is refused.
    @Test(arguments: ["", "1", "1.0.0-beta", "1.0; rm -rf ~", "$(id)", "1..0", "v1.0.0", "1.0.0\n"])
    func refusesAnythingElse(version: String) {
        #expect(!Updater.isVersion(version))
    }
}
