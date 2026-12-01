import AppKit
import ServiceManagement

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
        guard !started else { return }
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
        guard state != .checking else { return }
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

    /// Asks, then runs the installer published with `version`. It quits
    /// this copy, installs the new one in /Applications and opens it.
    func offerInstall(_ version: String) {
        guard Self.isVersion(version) else { return }
        let alert = NSAlert()
        alert.messageText = "Installer Blablabla \(version) ?"
        alert.informativeText = """
            Blablabla se ferme, installe la nouvelle version dans Applications, puis se rouvre. \
            Comme l'app n'est pas signée par Apple, macOS redemandera l'accès au micro et à l'accessibilité.
            """
        alert.addButton(withTitle: "Installer")
        alert.addButton(withTitle: "Plus tard")
        alert.addButton(withTitle: "Voir les nouveautés")
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            install(version)
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(URL(string: "https://github.com/\(Self.repository)/releases/tag/v\(version)")!)
        default:
            break
        }
    }

    private func install(_ version: String) {
        let log = URL.libraryDirectory.appending(path: "Logs/Blablabla-update.log").path
        let installer = "https://raw.githubusercontent.com/\(Self.repository)/v\(version)/scripts/install.sh"
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        // The installer quits this process: its output goes to a file, not
        // to a pipe that would close under it.
        process.arguments = ["-c", "curl -fsSL \"$1\" | BLABLABLA_VERSION=\"$2\" /bin/sh > \"$3\" 2>&1", "sh",
                             installer, version, log]
        do {
            try process.run()
            Log.write("update: installing \(version), see \(log)")
        } catch {
            Log.write("update: installer did not start: \(error)")
        }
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
            case .start: "Pop"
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

/// The dictation language: French unless chosen otherwise in Settings,
/// among the languages macOS can transcribe on device.
enum Language {
    static let fallback = "fr_FR"

    static var current: Locale {
        Locale(identifier: UserDefaults.standard.string(forKey: "language") ?? fallback)
    }

    static func set(_ identifier: String) {
        UserDefaults.standard.set(identifier, forKey: "language")
    }

    /// "Français (France)", "Anglais (États-Unis)": names in the app's language.
    static func name(_ locale: Locale) -> String {
        Locale(identifier: "fr_FR").localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }
}
