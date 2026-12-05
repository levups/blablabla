import AppKit
import CryptoKit
import Security
import ServiceManagement
import Speech

/// Opening Blablabla when the user logs in.
enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.write("login item \(enabled ? "on" : "off") failed: \(error)")
        }
    }
}

/// Looks for a newer release on GitHub: one anonymous request, at launch
/// and every 12 hours, unless turned off. Nothing about the user or their
/// dictations is sent. Installing runs the same installer as the README's
/// command, which checks the download before replacing the app.
@Observable
final class Updater {
    static let shared = Updater()
    static let repository = "levups/blablabla"

    enum State: Equatable {
        case idle, checking, upToDate, failed
        case available(String)
    }

    var state = State.idle

    var automatic = UserDefaults.standard.object(forKey: "checkForUpdates") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: "checkForUpdates")
            if automatic { Task { await check() } }
        }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var available: String? {
        if case .available(let version) = state { version } else { nil }
    }

    private var started = false

    func startAutomaticChecks() {
        // Blablabla Dev never updates: the release would replace the build under test.
        guard !started, !Build.isDev else { return }
        started = true
        Task {
            while true {
                if automatic { await check() }
                try? await Task.sleep(for: .seconds(12 * 3600))
            }
        }
    }

    private struct Release: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
    }

    func check() async {
        guard state != .checking, !Build.isDev else { return }
        state = .checking
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Blablabla/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            if status == 404 { state = .upToDate; return } // no release published yet
            guard status == 200 else { throw URLError(.badServerResponse) }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let release = try decoder.decode(Release.self, from: data)
            let latest = String(release.tagName.drop { $0 == "v" })
            if !release.draft, !release.prerelease, Self.isVersion(latest),
               Self.isNewer(latest, than: Self.currentVersion) {
                state = .available(latest)
                Log.write("update: \(latest) available (running \(Self.currentVersion))")
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed
            Log.write("update check failed: \(error.localizedDescription)")
        }
    }

    /// Digits and dots only: the version goes into a shell command.
    static func isVersion(_ string: String) -> Bool {
        string.wholeMatch(of: #/[0-9]{1,4}(\.[0-9]{1,4}){1,3}/#) != nil
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Only an app signed with the Blablabla Release key is ever installed
    /// (the same requirement as scripts/install.sh and scripts/release.sh).
    nonisolated static let releaseRequirement =
        #"identifier "fr.levups.blablabla.swift" and certificate root = H"cd36789a12fa512dcaf26c5310ec894b5e1366c6""#

    /// Asks, then installs `version` and reopens Blablabla.
    func offerInstall(_ version: String) {
        guard Self.isVersion(version) else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Install Blablabla \(version)?")
        alert.informativeText = String(localized: "Blablabla downloads the new version, checks that it is signed by Level UP Solutions, puts it in place of this one, then opens again.")
        alert.addButton(withTitle: String(localized: "Install"))
        alert.addButton(withTitle: String(localized: "Later"))
        alert.addButton(withTitle: String(localized: "What's New"))
        switch Front.runModal(alert) {
        case .alertFirstButtonReturn:
            Task { await install(version) }
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(URL(string: "https://github.com/\(Self.repository)/releases/tag/v\(version)")!)
        default:
            break
        }
    }

    enum InstallError: LocalizedError {
        case download, checksum, archive, signature, version, destination

        var errorDescription: String? {
            switch self {
            case .download: String(localized: "the download failed")
            case .checksum: String(localized: "the downloaded archive is damaged")
            case .archive: String(localized: "the archive doesn't contain the expected app")
            case .signature: String(localized: "the downloaded app isn't signed by Level UP Solutions")
            case .version: String(localized: "the downloaded app isn't the expected version")
            case .destination: String(localized: "can't write to Applications")
            }
        }
    }

    /// Downloads the release archive, checks its SHA-256 and that the app in
    /// it satisfies `releaseRequirement`, then swaps it in and relaunches.
    /// Nothing downloaded is ever run before that check.
    private func install(_ version: String) async {
        Log.write("update: installing \(version)")
        do {
            let base = "https://github.com/\(Self.repository)/releases/download/v\(version)"
            let (archive, archiveResponse) = try await URLSession.shared.data(from: URL(string: "\(base)/Blablabla.zip")!)
            let (sums, sumsResponse) = try await URLSession.shared.data(from: URL(string: "\(base)/SHA256SUMS")!)
            guard (archiveResponse as? HTTPURLResponse)?.statusCode == 200,
                  (sumsResponse as? HTTPURLResponse)?.statusCode == 200 else { throw InstallError.download }
            guard let expected = Self.checksum(of: "Blablabla.zip", in: String(decoding: sums, as: UTF8.self)),
                  Self.sha256(archive) == expected else { throw InstallError.checksum }

            let destination = Self.installURL
            let fileManager = FileManager.default
            try? fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A staging folder on the destination's volume, so the swap is a rename.
            guard let staging = try? fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                     appropriateFor: destination.deletingLastPathComponent(),
                                                     create: true) else { throw InstallError.destination }
            defer { try? fileManager.removeItem(at: staging) }
            let zip = staging.appending(path: "Blablabla.zip")
            try archive.write(to: zip)
            try await Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path])
            let app = staging.appending(path: "Blablabla.app")
            guard fileManager.fileExists(atPath: app.path) else { throw InstallError.archive }
            guard Self.isSignedByUs(app) else { throw InstallError.signature }
            guard Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version
            else { throw InstallError.version }

            if fileManager.fileExists(atPath: destination.path) {
                _ = try fileManager.replaceItemAt(destination, withItemAt: app)
            } else {
                try fileManager.moveItem(at: app, to: destination)
            }
            Log.write("update: \(version) installed in \(destination.path), relaunching")
            relaunch(destination)
        } catch {
            Log.write("update: \(version) not installed: \(error)")
            let alert = NSAlert()
            let reason = error.localizedDescription.prefix(1).uppercased() + error.localizedDescription.dropFirst()
            alert.messageText = String(localized: "The update couldn't be installed")
            alert.informativeText = String(localized: "\(reason). Nothing was changed.")
            Front.runModal(alert)
        }
    }

    /// This copy if it lives in an Applications folder, else /Applications
    /// (a development build elsewhere stays where it is).
    private static var installURL: URL {
        let current = Bundle.main.bundleURL
        let folder = current.deletingLastPathComponent().lastPathComponent
        return folder == "Applications" ? current : URL(filePath: "/Applications/Blablabla.app")
    }

    nonisolated static func checksum(of name: String, in sums: String) -> String? {
        for line in sums.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            if parts.count == 2, parts[1] == name || parts[1] == "*\(name)" { return parts[0].lowercased() }
        }
        return nil
    }

    nonisolated static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func isSignedByUs(_ app: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(releaseRequirement as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    private static func run(_ tool: String, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { process in
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: InstallError.archive)
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }

    /// Opens the new copy once this one has quit. LaunchServices can still
    /// count this copy as running for a moment after it exits: a plain `open`
    /// then sees it "already open" and launches nothing, hence `-n`, safe once
    /// this process is gone.
    private func relaunch(_ app: URL) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open -n \"$2\"",
                             "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try? process.run()
        NSApp.terminate(nil)
    }
}

/// Icons of the apps dictations went to, for the history.
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundle: String?) -> NSImage? {
        guard let bundle else { return nil }
        if let icon = cache[bundle] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundle] = icon
        return icon
    }
}

/// Soft system sounds: a dictation starts, its text goes in. Off in Settings.
enum Feedback {
    enum Sound {
        case start, inserted

        var name: String {
            switch self {
            case .start: "Purr"
            case .inserted: "Tink"
            }
        }
    }

    private static var cache: [String: NSSound] = [:]

    static func play(_ sound: Sound) {
        guard Preferences.sounds else { return }
        let player = cache[sound.name] ?? NSSound(named: sound.name)
        guard let player else { return }
        cache[sound.name] = player
        player.volume = 0.25
        player.stop()
        player.play()
    }
}

/// The dictation language, among the languages macOS can transcribe on
/// device: the one chosen in Settings, else the Mac's own language, else
/// American English.
enum Language {
    static let fallback = "en_US"

    static var current: Locale {
        if let saved = UserDefaults.standard.string(forKey: "language") { return Locale(identifier: saved) }
        return guess(preferred: Locale.preferredLanguages)
    }

    static func set(_ identifier: String) {
        UserDefaults.standard.set(identifier, forKey: "language")
    }

    /// Up to 1.3 the default was French, and it was never saved. Whoever used
    /// one of those versions without choosing a language keeps French, instead
    /// of switching to the Mac's language with this update. Run at launch,
    /// before anything reads `current`.
    static func keepEarlierDefault(_ defaults: UserDefaults = .standard, usedBefore: Bool = usedBefore) {
        guard usedBefore, defaults.string(forKey: "language") == nil else { return }
        defaults.set("fr_FR", forKey: "language")
    }

    /// A trace an earlier version leaves: a history, custom words, or a setting changed.
    static var usedBefore: Bool {
        [History.url, Vocabulary.url].contains { FileManager.default.fileExists(atPath: $0.path) }
            || ["sounds", "showText", "checkForUpdates", "historyShortcutOff"]
                .contains { UserDefaults.standard.object(forKey: $0) != nil }
    }

    /// Picks the Mac's language among those macOS can transcribe and saves
    /// it, once: a saved choice is never changed.
    static func resolveDefault() async {
        guard UserDefaults.standard.string(forKey: "language") == nil else { return }
        let supported = await SpeechTranscriber.supportedLocales
        guard !supported.isEmpty, UserDefaults.standard.string(forKey: "language") == nil else { return }
        let locale = match(preferred: Locale.preferredLanguages, supported: supported)
            ?? supported.first { $0.identifier(.bcp47) == "en-US" }
            ?? Locale(identifier: fallback)
        set(locale.identifier)
        Log.write("dictation language: \(locale.identifier) by default")
    }

    /// Until the supported languages are known: the Mac's first language,
    /// with its usual region if it has none ("de" → de_DE).
    static func guess(preferred: [String]) -> Locale {
        guard let first = preferred.first.map(Locale.init(identifier:)),
              let code = first.language.languageCode else { return Locale(identifier: fallback) }
        guard let region = first.region ?? likelyRegion(code) else { return Locale(identifier: fallback) }
        return Locale(identifier: "\(code.identifier)_\(region.identifier)")
    }

    /// The first of the `preferred` languages that macOS can transcribe: the
    /// same language and region, else the same language in its usual region
    /// (de_CH → de_DE), else in any region.
    static func match(preferred: [String], supported: [Locale]) -> Locale? {
        for identifier in preferred {
            let wanted = Locale(identifier: identifier)
            guard let code = wanted.language.languageCode else { continue }
            let same = supported.filter { $0.language.languageCode == code }
                .sorted { $0.identifier < $1.identifier }
            if let region = wanted.region, let exact = same.first(where: { $0.region == region }) { return exact }
            if let region = likelyRegion(code), let usual = same.first(where: { $0.region == region }) { return usual }
            if let any = same.first { return any }
        }
        return nil
    }

    /// The region a language is most spoken in: de → DE, en → US, pt → BR.
    private static func likelyRegion(_ code: Locale.LanguageCode) -> Locale.Region? {
        Locale(identifier: Locale.Language(identifier: code.identifier).maximalIdentifier).region
    }

    /// "French (France)", "English (United States)": names in the app's
    /// language, not the dictation's.
    static func name(_ locale: Locale) -> String {
        let ui = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return ui.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }
}
