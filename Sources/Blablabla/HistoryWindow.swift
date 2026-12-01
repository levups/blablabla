import AppKit
import SwiftUI

/// A small window listing past dictations, newest first, with search.
/// Clicking a dictation copies it.
final class HistoryWindow {
    static let shared = HistoryWindow()

    private let model = HistoryModel()
    private var window: NSWindow?

    func show() {
        model.entries = History.all()
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "Historique des dictées"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: HistoryView(model: model))
            window.center()
            self.window = window
            // A dictation made while the window is open shows up at once.
            NotificationCenter.default.addObserver(forName: History.changed, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.entries = History.all() }
            }
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

@Observable
final class HistoryModel {
    var entries: [History.Entry] = []
    var query = ""
    var copied: Date?

    var filtered: [History.Entry] {
        query.isEmpty ? entries : entries.filter { $0.text.localizedStandardContains(query) }
    }

    var confirmingClear = false

    /// "128 dictées · 4 210 mots · environ 1 h 20 gagnée", against typing
    /// at 40 words a minute (dictations before 1.2 count no time saved).
    var summary: String {
        let done = entries.filter { $0.cancelled != true }
        let words = done.reduce(0) { $0 + $1.words }
        let saved = done.reduce(0.0) { total, entry in
            guard let seconds = entry.seconds else { return total }
            return total + max(0, Double(entry.words) / 40 * 60 - seconds)
        }
        var parts = ["\(done.count) dictée\(done.count > 1 ? "s" : "")",
                     "\(words.formatted()) mot\(words > 1 ? "s" : "")"]
        if saved >= 60 {
            let duration = Duration.seconds(saved).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
            parts.append("environ \(duration) gagnée\(saved >= 120 ? "s" : "")")
        }
        return parts.joined(separator: " · ")
    }

    func delete(_ entry: History.Entry) {
        History.delete(entry)
        entries.removeAll { $0 == entry }
    }

    func clear() {
        History.clear()
        entries = []
    }

    func copy(_ entry: History.Entry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
        copied = entry.date
    }
}

private struct HistoryView: View {
    @Bindable var model: HistoryModel

    var body: some View {
        Group {
            if model.entries.isEmpty {
                ContentUnavailableView(
                    "Aucune dictée", systemImage: "ellipsis.bubble",
                    description: Text("Tes dictées apparaîtront ici, en texte seulement."))
            } else {
                List(model.filtered) { entry in
                    Button { model.copy(entry) } label: {
                        Row(entry: entry, copied: model.copied == entry.date) { model.delete(entry) }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Copier") { model.copy(entry) }
                        Button("Supprimer", role: .destructive) { model.delete(entry) }
                    }
                }
                .searchable(text: $model.query, prompt: "Rechercher")
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Text(model.summary).foregroundStyle(.secondary)
                        Spacer()
                        Button("Tout effacer…", systemImage: "trash") { model.confirmingClear = true }
                            .buttonStyle(.glass)
                    }
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .confirmationDialog("Effacer tout l'historique ?", isPresented: $model.confirmingClear) {
                    Button("Tout effacer", role: .destructive) { model.clear() }
                } message: {
                    Text("Les \(model.entries.count) dictées seront supprimées de ce Mac.")
                }
            }
        }
        .frame(minWidth: 380, minHeight: 300)
    }
}

private struct Row: View {
    let entry: History.Entry
    let copied: Bool
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if let icon = AppIcons.icon(for: entry.bundle) {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "text.bubble").foregroundStyle(.secondary)
                }
            }
            .frame(width: 22, height: 22)
            .padding(.top, 1)
            details
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.text).textSelection(.enabled)
            HStack(spacing: 6) {
                Text(entry.date, format: .relative(presentation: .named))
                if let app = entry.app { Text("· \(app)") }
                Spacer()
                if entry.cancelled == true { Label("Annulée", systemImage: "escape").foregroundStyle(.orange) }
                if copied { Label("Copié", systemImage: "checkmark").foregroundStyle(.green) }
                Button("Supprimer", systemImage: "trash", action: delete)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Supprimer cette dictée")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
