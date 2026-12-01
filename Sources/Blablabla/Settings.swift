import AppKit
import Carbon.HIToolbox
import Speech
import SwiftUI

/// The dictation shortcut, stored as Carbon key code and modifiers plus the
/// label shown to the user (key names depend on the keyboard layout, so the
/// label is captured when the shortcut is recorded).
struct Shortcut: Codable, Equatable {
    var code: UInt32
    var modifiers: UInt32
    var label: String

    static let standard = Shortcut(
        code: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey | shiftKey), label: "⌃⌥⇧Espace")

    var key: Hotkeys.Key { .init(code: code, modifiers: modifiers) }

    static var current: Shortcut {
        get {
            guard let data = UserDefaults.standard.data(forKey: "shortcut"),
                  let shortcut = try? JSONDecoder().decode(Shortcut.self, from: data) else { return .standard }
            return shortcut
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "shortcut") }
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let named: [Int: String] = [
        kVK_Space: "Espace", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]

    enum Problem: Error { case needsModifier, reserved }

    /// The shortcut a key press makes, or why it can't be one.
    static func from(_ event: NSEvent) -> Result<Shortcut, Problem> {
        let code = Int(event.keyCode)
        if [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Escape].contains(code) { return .failure(.reserved) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isFunctionKey = functionKeys[code] != nil
        // ⇧ alone would steal capital letters: a real modifier is needed,
        // except on F-keys, which type nothing.
        if !isFunctionKey, flags.isDisjoint(with: [.command, .control, .option]) { return .failure(.needsModifier) }

        var modifiers = 0
        var label = ""
        if flags.contains(.control) { modifiers |= controlKey; label += "⌃" }
        if flags.contains(.option) { modifiers |= optionKey; label += "⌥" }
        if flags.contains(.shift) { modifiers |= shiftKey; label += "⇧" }
        if flags.contains(.command) { modifiers |= cmdKey; label += "⌘" }
        label += functionKeys[code] ?? named[code]
            ?? (event.charactersIgnoringModifiers?.uppercased()).flatMap { $0.isEmpty ? nil : $0 } ?? "#\(code)"
        return .success(Shortcut(code: UInt32(code), modifiers: UInt32(modifiers), label: label))
    }
}

/// Settings window: the dictation shortcut and the live-text option.
final class SettingsWindow {
    static let shared = SettingsWindow()

    /// Swaps the registered shortcut; false if macOS refused it (taken).
    var apply: ((Shortcut) -> Bool)?
    /// Pauses the current shortcut while recording a new one, so pressing it
    /// doesn't start a dictation.
    var pause: ((Bool) -> Void)?
    /// The dictation language changed: load its model.
    var languageChanged: (() -> Void)? {
        didSet { model.languageChanged = languageChanged }
    }

    private let model = SettingsModel()
    private var window: NSWindow?
    private var monitor: Any?

    func show() {
        model.shortcut = .current
        model.showText = Preferences.showText
        model.openAtLogin = LoginItem.enabled
        model.sounds = Preferences.sounds
        model.loadLanguages()
        if window == nil {
            let view = SettingsView(model: model, updater: .shared, record: { [weak self] in self?.record() },
                                    reset: { [weak self] in self?.use(.standard) })
            // The window takes the form's own size.
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable]
            window.title = "Réglages de Blablabla"
            window.isReleasedWhenClosed = false
            window.center()
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopRecording() }
            }
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func record() {
        guard monitor == nil else { return stopRecording() }
        model.recording = true
        model.problem = nil
        pause?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return nil // the key never reaches the window
        }
    }

    private func handle(_ event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape), event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) {
            return stopRecording()
        }
        switch Shortcut.from(event) {
        case .success(let shortcut):
            stopRecording(resume: false)
            use(shortcut)
        case .failure(.needsModifier):
            model.problem = "Ajoute ⌘, ⌃ ou ⌥ (ou choisis une touche F1–F20)."
        case .failure(.reserved):
            model.problem = "↩︎ et ⎋ servent déjà à insérer et annuler."
        }
    }

    private func use(_ shortcut: Shortcut) {
        if apply?(shortcut) == true {
            Shortcut.current = shortcut
            model.shortcut = shortcut
            model.problem = nil
        } else {
            _ = apply?(.current) // back to the one that worked
            model.problem = "Ce raccourci est déjà pris par macOS ou une autre app."
        }
    }

    private func stopRecording(resume: Bool = true) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if model.recording, resume { pause?(false) }
        model.recording = false
    }
}

@Observable
final class SettingsModel {
    var shortcut = Shortcut.current
    var recording = false
    var problem: String?
    var showText = Preferences.showText {
        didSet { Preferences.showText = showText }
    }
    var sounds = Preferences.sounds {
        didSet { Preferences.sounds = sounds }
    }
    /// The languages macOS can transcribe on this Mac, by name.
    var languages: [Locale] = []
    var language = Language.current.identifier {
        didSet {
            guard language != oldValue else { return }
            Language.set(language)
            // Only another spelling of the same language: nothing to reload.
            let same = Locale(identifier: language).identifier(.bcp47) == Locale(identifier: oldValue).identifier(.bcp47)
            if !same { languageChanged?() }
        }
    }
    @ObservationIgnored var languageChanged: (() -> Void)?

    func loadLanguages() {
        guard languages.isEmpty else { return }
        Task {
            let supported = await SpeechTranscriber.supportedLocales
            languages = supported.sorted { Language.name($0).localizedStandardCompare(Language.name($1)) == .orderedAscending }
            // Match the stored identifier to the spelling macOS uses.
            let current = Language.current
            if let match = languages.first(where: { $0.identifier(.bcp47) == current.identifier(.bcp47) }) {
                language = match.identifier
            }
        }
    }

    var openAtLogin = LoginItem.enabled {
        didSet {
            guard openAtLogin != LoginItem.enabled else { return }
            LoginItem.set(openAtLogin)
            openAtLogin = LoginItem.enabled // what macOS actually did
        }
    }
}

private struct SettingsView: View {
    @Bindable var model: SettingsModel
    @Bindable var updater: Updater
    let record: () -> Void
    let reset: () -> Void

    var body: some View {
        Form {
            Section("Dictée") {
                LabeledContent("Raccourci") {
                    HStack(spacing: 8) {
                        if model.shortcut != .standard, !model.recording {
                            Button("Par défaut", action: reset)
                                .buttonStyle(.borderless)
                                .font(.system(size: 12))
                        }
                        Button(action: record) {
                            Text(model.recording ? "Tape le raccourci…" : model.shortcut.label)
                                .font(.system(size: 13, weight: .medium))
                                .frame(minWidth: 130)
                        }
                        .buttonStyle(.glass)
                    }
                }
                if let problem = model.problem {
                    Text(problem).font(.callout).foregroundStyle(.orange)
                }
                Text("Appuie une fois pour dicter, ou garde la touche enfoncée et relâche pour insérer. ↩︎ insère, ⎋ annule.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Langue", selection: $model.language) {
                    if model.languages.isEmpty {
                        Text(Language.name(Language.current)).tag(model.language)
                    }
                    ForEach(model.languages, id: \.identifier) { locale in
                        Text(Language.name(locale)).tag(locale.identifier)
                    }
                }
                Toggle("Afficher le texte pendant la dictée", isOn: $model.showText)
                Toggle("Sons discrets au début et à l'insertion", isOn: $model.sounds)
            }
            Section("Général") {
                Toggle("Ouvrir Blablabla à l'ouverture de session", isOn: $model.openAtLogin)
                Toggle("Rechercher les mises à jour automatiquement", isOn: $updater.automatic)
                LabeledContent {
                    if let version = updater.available {
                        Button("Installer \(version)…") { updater.offerInstall(version) }
                            .buttonStyle(.glassProminent)
                    } else {
                        Button("Rechercher") { Task { await updater.check() } }
                            .disabled(updater.state == .checking)
                    }
                } label: {
                    Text("Version \(Updater.currentVersion)")
                    Text(status).foregroundStyle(.secondary)
                }
            }
            Section {
                HStack {
                    Text("Par Level UP Solutions · logiciel libre (MIT)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Link("Site", destination: URL(string: "https://levups.github.io/blablabla/")!)
                    Link("Code source", destination: URL(string: "https://github.com/\(Updater.repository)")!)
                }
                .font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var status: String {
        switch updater.state {
        case .idle: "La voix et le texte ne quittent jamais le Mac."
        case .checking: "Recherche en cours…"
        case .upToDate: "Blablabla est à jour."
        case .failed: "Recherche impossible pour l'instant."
        case .available(let version): "La version \(version) est disponible."
        }
    }
}
