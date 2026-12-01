import AppKit
import SwiftUI

/// Edits the custom words: type one and press ↩︎ to add it, the bin removes
/// it. Saved at once; the next dictation uses the new list.
final class VocabularyWindow {
    static let shared = VocabularyWindow()

    private let model = VocabularyModel()
    private var window: NSWindow?

    func show() {
        model.words = Vocabulary.load()
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 380, height: 480),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: false)
            window.title = "Mots personnalisés"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: VocabularyView(model: model))
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

@Observable
final class VocabularyModel {
    var words: [String] = []
    var draft = ""

    func add() {
        let word = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        guard !word.isEmpty, !words.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) else { return }
        words.insert(word, at: 0)
        Vocabulary.save(words)
    }

    func remove(_ word: String) {
        words.removeAll { $0 == word }
        Vocabulary.save(words)
    }
}

private struct VocabularyView: View {
    @Bindable var model: VocabularyModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Noms propres, jargon, sigles : un mot mal compris qui leur ressemble est corrigé. "
                    + "Pour un mot toujours mal compris, ajoute « entendu => écrit », par exemple « poule request => pull request ».")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    TextField("Un mot, ou « entendu => écrit »", text: $model.draft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(model.add)
                    Button("Ajouter", systemImage: "plus", action: model.add)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .disabled(model.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(14)

            if model.words.isEmpty {
                ContentUnavailableView(
                    "Aucun mot", systemImage: "character.book.closed",
                    description: Text("Ajoute les mots que la dictée écorche."))
            } else {
                List(model.words, id: \.self) { word in
                    HStack {
                        Text(word.replacingOccurrences(of: "=>", with: "→"))
                        Spacer()
                        Button("Supprimer", systemImage: "xmark.circle.fill") { model.remove(word) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Retirer ce mot")
                    }
                    .contextMenu {
                        Button("Supprimer", role: .destructive) { model.remove(word) }
                    }
                }
            }
        }
        .frame(minWidth: 320, minHeight: 320)
    }
}
