import Foundation

/// A test build (bundle.sh, anything not signed "Blablabla Release") is "Blablabla Dev",
/// `fr.levups.blablabla.swift.dev`: its own history, words and log, and no self-update.
enum Build {
    static let isDev = Bundle.main.bundleIdentifier == "fr.levups.blablabla.swift.dev"
    /// Also its folder in Application Support and its log's name.
    static let name = isDev ? "Blablabla Dev" : "Blablabla"
    /// The commit a Dev build was made from (bundle.sh writes it into Info.plist), with "+" and
    /// the build time when it had uncommitted changes: "1a2b3c4+ 14:05".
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
        let dir = URL.applicationSupportDirectory.appending(path: Build.name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let url = directory.appending(path: "history.jsonl")

    static func append(_ text: String, app: String?, bundle: String?, seconds: Double? = nil, cancelled: Bool = false) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let entry = Entry(date: .now, text: text, app: app, bundle: bundle, seconds: seconds, cancelled: cancelled ? true : nil)
        guard var line = try? encoder.encode(entry) else { return }
        line.append(0x0A)
        index.append(line)
    }

    static let limit = 2000
    private static let index = Index(url: url)
    static var latest: Entry? { index.latest }

    /// Keep only the menu result and line count between file changes.
    final class Index {
        let url: URL
        private var modified: Date?
        private var count = 0
        private var last: Entry?

        init(url: URL) { self.url = url }

        private var timestamp: Date? {
            try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        }

        var latest: Entry? {
            refresh()
            return last
        }

        func invalidate() {
            modified = nil
            last = nil
        }

        private func refresh() {
            let date = timestamp
            guard date == nil || modified != date else { return }
            let data = (try? Data(contentsOf: url)) ?? Data()
            let lines = data.split(separator: 0x0A)
            count = lines.count
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            last = nil
            for line in lines.suffix(limit).reversed() {
                if let entry = try? decoder.decode(Entry.self, from: line), entry.cancelled != true {
                    last = entry
                    break
                }
            }
            modified = date
        }

        func append(_ line: Data) {
            refresh()
            var trimmedToLimit = false
            if count >= limit, let data = try? Data(contentsOf: url) {
                // Copy the retained JSON verbatim instead of recoding 2,000 entries.
                let keep = data.split(separator: 0x0A).suffix(limit - 1)
                var trimmed = Data(data.suffix(from: keep.first?.startIndex ?? data.endIndex))
                if !trimmed.isEmpty, trimmed.last != 0x0A { trimmed.append(0x0A) }
                trimmed.append(line)
                do {
                    try trimmed.write(to: url, options: .atomic)
                    trimmedToLimit = true
                } catch {
                    guard appendLine(line, to: url) else { invalidate(); return }
                }
            } else {
                guard appendLine(line, to: url) else { invalidate(); return }
            }
            count = trimmedToLimit ? limit : count + 1
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let entry = try? decoder.decode(Entry.self, from: line) else { invalidate(); return }
            if entry.cancelled != true {
                last = entry
            } else if count >= limit {
                // The only non-cancelled entry may have just aged out.
                invalidate()
                return
            }
            modified = timestamp
        }
    }

    static func delete(_ entry: Entry) {
        save(all().filter { $0 != entry })
        index.invalidate()
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
        index.invalidate()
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
        return data.split(separator: "\n").suffix(limit).reversed().compactMap {
            try? decoder.decode(Entry.self, from: Data($0.utf8))
        }
    }
}

/// The custom words, applied to the text by `TextPolish`: one per line in a plain text file the
/// user edits; read at each dictation, so no restart is needed.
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
    static let url = URL.libraryDirectory.appending(path: "Logs/\(Build.name).log")

    static func write(_ message: String) {
        let line = "\(Date.now.ISO8601Format()) \(message)\n"
        appendLine(Data(line.utf8), to: url)
    }
}

@discardableResult
private func appendLine(_ data: Data, to url: URL) -> Bool {
    do {
        if !FileManager.default.fileExists(atPath: url.path) {
            try data.write(to: url, options: .withoutOverwriting)
            return true
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        return true
    } catch {
        return false
    }
}
