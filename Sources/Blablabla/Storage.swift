import Foundation

/// A test build (bundle.sh, anything not signed "Blablabla Release") is "Blablabla Dev",
/// `fr.levups.blablabla.swift.dev`: its own history, words and log, and no self-update.
enum Build {
    static let isDev = Bundle.main.bundleIdentifier == "fr.levups.blablabla.swift.dev"
    static let name = isDev ? "Blablabla Dev" : "Blablabla"
    static let folderName = name
    /// The commit a Dev build was made from (bundle.sh writes it into Info.plist).
    static let commit = Bundle.main.object(forInfoDictionaryKey: "BlablablaCommit") as? String

    /// "1.6.0", or "1.6.0 (Dev, 1a2b3c4)": a Dev build shows it was built from the
    /// sources, not released, since its number is the release it started from.
    static func version(_ version: String = Updater.currentVersion, dev: Bool = isDev,
                        commit: String? = commit) -> String {
        guard dev else { return version }
        // "Dev" is part of the app's name, Blablabla Dev: never translated.
        return commit.map { "\(version) (Dev, \($0))" } ?? "\(version) (Dev)"
    }
}

/// Text-only dictation history, one JSON object per line. No audio is kept.
enum History {
    struct Entry: Codable, Identifiable, Hashable {
        let date: Date
        let text: String
        let app: String?
        /// The app's bundle id, for its icon (absent in entries before 1.0).
        var bundle: String? = nil
        /// How long the dictation took, for the stats (absent before 1.2).
        var seconds: Double? = nil
        /// Cancelled with ⎋: kept so nothing said is lost, never inserted.
        var cancelled: Bool? = nil
        var id: Date { date }

        var words: Int { text.split { $0.isWhitespace }.count }
    }

    static let directory: URL = {
        let dir = URL.applicationSupportDirectory.appending(path: Build.folderName, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let url = directory.appending(path: "history.jsonl")

    /// Posted when the history changes, so an open history window refreshes.
    static let changed = Notification.Name("BlablablaHistoryChanged")

    static func append(_ text: String, app: String?, bundle: String?, seconds: Double? = nil, cancelled: Bool = false) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let entry = Entry(date: .now, text: text, app: app, bundle: bundle, seconds: seconds, cancelled: cancelled ? true : nil)
        guard var line = try? encoder.encode(entry) else { return }
        line.append(0x0A)
        appendLine(line, to: url)
        trimIfLarge()
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// The history keeps the latest `limit` dictations: checked by file size,
    /// so most appends cost nothing.
    static let limit = 2000

    private static func trimIfLarge() {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard size > 512 * 1024 else { return }
        let entries = all()
        if entries.count > limit { save(Array(entries.prefix(limit))) }
    }

    static func delete(_ entry: Entry) {
        save(all().filter { $0 != entry })
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// Rewrites the file from `entries` (newest first, as `all()` returns them).
    private static func save(_ entries: [Entry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var data = Data()
        for entry in entries.reversed() {
            guard let line = try? encoder.encode(entry) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        try? data.write(to: url, options: .atomic)
    }

    /// Newest first.
    static func all() -> [Entry] {
        guard let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: "\n").reversed().compactMap {
            try? decoder.decode(Entry.self, from: Data($0.utf8))
        }
    }
}

/// Words the engine should favour: one per line in a plain text file the user
/// edits; read at the start of each dictation, so no restart is needed.
enum Vocabulary {
    static let url = History.directory.appending(path: "vocabulary.txt")

    /// The comment at the top of the file, in the app's language.
    static var header: String {
        String(localized: "# One word or phrase per line. Lines starting with # are ignored.") + "\n"
            + String(localized: "# A misheard word: “heard => written”, for example “pool request => pull request”.")
            + "\n"
    }

    static var defaults: String {
        header + String(localized: "# Used from the next dictation on.") + "\n" + starterWords
    }

    private static let starterWords = """
        pull request
        merge request
        commit
        merge
        rebase
        push
        branch
        GitHub
        GitLab
        issue
        review
        meeting
        backlog
        deploy
        staging
        Claude
        Claude Code
        Raycast
        Parakeet
        Voxtral
        Blablabla
        """

    static func load() -> [String] {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? (defaults + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? defaults
        return text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    static func save(_ words: [String]) {
        try? (header + words.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Plain log file, for timings and failures.
enum Log {
    static let url = URL.libraryDirectory.appending(path: "Logs/\(Build.folderName).log")

    static func write(_ message: String) {
        let line = "\(Date.now.ISO8601Format()) \(message)\n"
        appendLine(Data(line.utf8), to: url)
    }
}

private func appendLine(_ data: Data, to url: URL) {
    if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    } else {
        try? data.write(to: url)
    }
}
