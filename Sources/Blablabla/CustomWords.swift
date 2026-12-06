import AppKit
import SwiftUI

/// The custom words and the names known on this Mac. Saved at once; the next dictation uses them.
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

    var appNames = KnownNames.apps {
        didSet { if appNames != oldValue { KnownNames.apps = appNames } }
    }
    var contactNames = KnownNames.contacts
    var contactsDenied = KnownNames.contactsDenied

    /// Read again each time Settings opens: the file may have been edited, Contacts allowed since.
    func load() {
        words = Vocabulary.load()
        appNames = KnownNames.apps
        contactNames = KnownNames.contacts
        contactsDenied = KnownNames.contactsDenied
    }

    /// Turning Contacts on asks macOS the first time; refused, it stays off.
    func setContactNames(_ on: Bool) {
        guard on else {
            contactNames = false
            KnownNames.contacts = false
            return
        }
        Task {
            let allowed = KnownNames.contactsAllowed ? true : await KnownNames.requestContacts()
            contactNames = allowed
            contactsDenied = !allowed
            KnownNames.contacts = allowed
        }
    }
}

/// The Custom Words tab of Settings: type a word and press ↩︎ to add it; the names found on
/// this Mac; then the words, newest first.
struct CustomWordsView: View {
    @Bindable var model: VocabularyModel

    var body: some View {
        Form {
            Section {
                HStack {
                    // A prompt, not a label: greyed until something is typed.
                    TextField(text: $model.draft, prompt: Text("A word, or “heard => written”")) { EmptyView() }
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .onSubmit(model.add)
                    Button("Add", systemImage: "plus.circle.fill", action: model.add)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .font(.title3)
                        .disabled(model.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Names, jargon, acronyms: a misheard word that looks like one of them is corrected. For a word that is always misheard, add “heard => written”, for example “pool request => pull request”.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
            }

            Section {
                Toggle(isOn: $model.appNames) {
                    Label { Text("Names of your apps") } icon: { Image(systemName: "square.grid.2x2") }
                }
                Toggle(isOn: Binding { model.contactNames } set: { model.setContactNames($0) }) {
                    Label { Text("Names from Contacts") } icon: { Image(systemName: "person.crop.circle") }
                }
                if model.contactsDenied {
                    HStack {
                        Text("Allow Blablabla in Privacy & Security, Contacts.")
                            .font(.callout).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Open System Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            } footer: {
                Text("Only names the dictionary doesn't know, read on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                if model.words.isEmpty {
                    ContentUnavailableView(
                        "No Words", systemImage: "character.book.closed",
                        description: Text("Add the words the dictation gets wrong."))
                } else {
                    ForEach(model.words, id: \.self) { word in
                        HStack {
                            Text(word.replacingOccurrences(of: "=>", with: "→"))
                            Spacer()
                            Button("Delete", systemImage: "minus.circle") { model.remove(word) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help("Remove this word")
                        }
                        .contextMenu {
                            Button("Delete", role: .destructive) { model.remove(word) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        // As wide as the other tabs; a long list scrolls.
        .frame(width: 540, height: 540)
    }
}
