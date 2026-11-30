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
                    Button { model.copy(entry) } label: { Row(entry: entry, copied: model.copied == entry.date) }
                        .buttonStyle(.plain)
                }
                .searchable(text: $model.query, prompt: "Rechercher")
            }
        }
        .frame(minWidth: 380, minHeight: 300)
    }
}

private struct Row: View {
    let entry: History.Entry
    let copied: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.text).textSelection(.enabled)
            HStack(spacing: 6) {
                Text(entry.date, format: .relative(presentation: .named))
                if let app = entry.app { Text("· \(app)") }
                Spacer()
                if copied { Label("Copié", systemImage: "checkmark").foregroundStyle(.green) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}
