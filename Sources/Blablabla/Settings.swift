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
        code: UInt32(kVK_Space), modifiers: UInt32(controlKey | shiftKey),
        label: "⌃⇧" + String(localized: "Space"))

    var key: Hotkeys.Key { .init(code: code, modifiers: modifiers) }

    /// The defaults up to 1.7: ⌃⌥⇧Space dictated, ⌃⌥⇧H opened the history.
    static let earlierStandard = Shortcut(
        code: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey | shiftKey),
        label: "⌃⌥⇧" + String(localized: "Space"))
    static let earlierStandardHistory = Shortcut(
        code: UInt32(kVK_ANSI_H), modifiers: UInt32(controlKey | optionKey | shiftKey), label: "⌃⌥⇧H")

    /// Moves to the new defaults, once, whoever was on the earlier ones; a
    /// shortcut someone chose stays. Only choices are stored, but "Default"
    /// stores the shortcut too, so a stored earlier default counts as the
    /// default. A history already on ⌃⇧Space keeps it, and the dictation
    /// then keeps ⌃⌥⇧Space. Done once: someone who picks ⌃⌥⇧Space later
    /// keeps it. Touches only the two shortcut keys (`historyShortcutOff`
    /// tells `Language.usedBefore` about an earlier version).
    static func adoptNewDefaults(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "newDefaultShortcuts") else { return }
        defaults.set(true, forKey: "newDefaultShortcuts")
        func stored(_ name: String) -> Shortcut? {
            defaults.data(forKey: name).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        }
        let dictation = stored("shortcut")
        let history = defaults.bool(forKey: "historyShortcutOff") ? nil : stored("historyShortcut")
        if history?.key == earlierStandardHistory.key { defaults.removeObject(forKey: "historyShortcut") }
        guard dictation == nil || dictation?.key == earlierStandard.key else { return }
        if history?.key == standard.key {
            defaults.set(try? JSONEncoder().encode(earlierStandard), forKey: "shortcut")
        } else {
            defaults.removeObject(forKey: "shortcut")
        }
    }

    static var current: Shortcut {
        get {
            guard let data = UserDefaults.standard.data(forKey: "shortcut"),
                  let shortcut = try? JSONDecoder().decode(Shortcut.self, from: data) else { return .standard }
            return shortcut
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "shortcut") }
    }

    /// The dictation's shortcut with ⌥: the two sit under the same fingers.
    static let standardHistory = Shortcut(
        code: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey | shiftKey),
        label: "⌃⌥⇧" + String(localized: "Space"))

    /// The shortcut that opens the history picker; nil once turned off.
    static var history: Shortcut? {
        get {
            if UserDefaults.standard.bool(forKey: "historyShortcutOff") { return nil }
            guard let data = UserDefaults.standard.data(forKey: "historyShortcut"),
                  let shortcut = try? JSONDecoder().decode(Shortcut.self, from: data) else { return .standardHistory }
            return shortcut
        }
        set {
            UserDefaults.standard.set(newValue == nil, forKey: "historyShortcutOff")
            if let newValue { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "historyShortcut") }
        }
    }

    /// Which of the two shortcuts a setting is about.
    enum Kind { case dictation, history }

    static func stored(_ kind: Kind) -> Shortcut? {
        kind == .dictation ? current : history
    }

    static func store(_ shortcut: Shortcut?, as kind: Kind) {
        switch kind {
        case .dictation: if let shortcut { current = shortcut }
        case .history: history = shortcut
        }
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let named: [Int: String] = [
        kVK_Space: String(localized: "Space"),kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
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

/// Settings, in three tabs: Dictation, Custom Words, General.
final class SettingsWindow {
    static let shared = SettingsWindow()

    enum Tab: Int {
        case dictation, words, general
    }

    /// Swaps a registered shortcut (nil turns it off); false if macOS
    /// refused it (taken).
    var apply: ((Shortcut?, Shortcut.Kind) -> Bool)?
    /// Pauses a shortcut while recording a new one, so pressing it doesn't
    /// start a dictation or open the picker.
    var pause: ((Shortcut.Kind, Bool) -> Void)?
    /// The dictation language changed: load its model.
    var languageChanged: (() -> Void)? {
        didSet { model.languageChanged = languageChanged }
    }

    private let model = SettingsModel()
    private let words = VocabularyModel()
    private var window: NSWindow?
    private var tabs: NSTabViewController?
    private var monitor: Any?

    /// Opens Settings, on `tab` if given, else on the tab it was left on.
    func show(_ tab: Tab? = nil) {
        model.shortcut = .current
        model.historyShortcut = Shortcut.history
        model.showText = Preferences.showText
        model.openAtLogin = LoginItem.enabled
        model.sounds = Preferences.sounds
        model.pauseMusic = Preferences.pauseMusic
        // A player that wasn't running when the option was turned on is asked now.
        if model.pauseMusic { model.checkMusicPermission() }
        model.loadLanguages()
        words.load()
        if window == nil {
            func page(_ page: SettingsView.Page) -> SettingsView {
                SettingsView(page: page, model: model, updater: .shared, record: { [weak self] in self?.record($0) },
                             set: { [weak self] in self?.use($0, for: $1) })
            }
            // The system's own preference tabs, at the top; the window takes each tab's size.
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            for (view, title, symbol) in [
                (AnyView(page(.dictation)), String(localized: "Dictation"), "mic"),
                (AnyView(CustomWordsView(model: words)), String(localized: "Custom Words"), "character.book.closed"),
                (AnyView(page(.general)), String(localized: "General"), "gearshape"),
            ] {
                let host = NSHostingController(rootView: view)
                host.sizingOptions = .preferredContentSize
                // The window's title follows the tab's.
                host.title = title
                let item = NSTabViewItem(viewController: host)
                item.label = title
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                tabs.addTabViewItem(item)
            }
            let window = NSWindow(contentViewController: tabs)
            window.styleMask = [.titled, .closable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.markDev()
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopRecording() }
            }
            self.window = window
            self.tabs = tabs
        }
        if let tab { tabs?.selectedTabViewItemIndex = tab.rawValue }
        if let window {
            if !window.isVisible { window.centerOnScreen() }
            Front.show(window)
        }
    }

    private func record(_ kind: Shortcut.Kind) {
        let again = model.recording == kind
        if monitor != nil { stopRecording() }
        guard !again else { return }
        model.recording = kind
        model.problem = nil
        pause?(kind, true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.swallowedKeys.arrived(event)
                self?.handle(event)
            }
            return nil // the key never reaches the window
        }
        // A shortcut another app takes never arrives here: say so instead of waiting.
        swallowedKeys.start { [weak self] in self?.handle($0, arrived: false) }
    }

    private let swallowedKeys = SwallowedKeys()

    /// `arrived` is false for a key press another app took before it reached us.
    private func handle(_ event: NSEvent, arrived: Bool = true) {
        guard let kind = model.recording else { return }
        if event.keyCode == UInt16(kVK_Escape), event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) {
            return stopRecording()
        }
        switch Shortcut.from(event) {
        case .success(let shortcut):
            if taken(shortcut, by: kind) { return }
            guard arrived else {
                // macOS would register it, but it would never fire. Stop
                // here: the other app may answer with keys of its own (⌘V).
                stopRecording()
                model.problem = (kind, String(localized: "This shortcut is already taken by macOS or another app."))
                return
            }
            stopRecording(resume: false)
            use(shortcut, for: kind)
        case .failure(.needsModifier):
            model.problem = (kind, String(localized: "Add ⌘, ⌃ or ⌥ (or choose a key from F1 to F20)."))
        case .failure(.reserved):
            model.problem = (kind, String(localized: "↩︎ and ⎋ already insert and cancel."))
        }
    }

    /// Whether the other shortcut already has these keys (then says so).
    private func taken(_ shortcut: Shortcut?, by kind: Shortcut.Kind) -> Bool {
        let other = Shortcut.stored(kind == .dictation ? .history : .dictation)
        guard let shortcut, other?.key == shortcut.key else { return false }
        model.problem = (kind, kind == .dictation ? String(localized: "This shortcut already opens the history.")
                                                  : String(localized: "This shortcut already starts a dictation."))
        return true
    }

    /// Registers `shortcut` (nil turns it off) and keeps it if macOS takes it.
    /// "Default" comes here too: both defaults use Space, so one may be the
    /// other's chosen shortcut.
    private func use(_ shortcut: Shortcut?, for kind: Shortcut.Kind) {
        if taken(shortcut, by: kind) { return }
        if apply?(shortcut, kind) == true {
            Shortcut.store(shortcut, as: kind)
            model.problem = nil
        } else {
            _ = apply?(Shortcut.stored(kind), kind) // back to the one that worked
            model.problem = (kind, String(localized: "This shortcut is already taken by macOS or another app."))
        }
        model.shortcut = .current
        model.historyShortcut = Shortcut.history
    }

    private func stopRecording(resume: Bool = true) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        swallowedKeys.stop()
        if let kind = model.recording, resume { pause?(kind, false) }
        model.recording = nil
    }
}

@Observable
final class SettingsModel {
    var shortcut = Shortcut.current
    var historyShortcut = Shortcut.history
    /// The shortcut being recorded, if any.
    var recording: Shortcut.Kind?
    var problem: (kind: Shortcut.Kind, message: String)?
    var showText = Preferences.showText {
        didSet { Preferences.showText = showText }
    }
    var sounds = Preferences.sounds {
        didSet { Preferences.sounds = sounds }
    }
    var pauseMusic = Preferences.pauseMusic {
        didSet {
            guard pauseMusic != oldValue else { return }
            Preferences.pauseMusic = pauseMusic
            if pauseMusic { checkMusicPermission() } else { musicDenied = false }
        }
    }
    /// macOS refused Blablabla control of a running player (Automation).
    var musicDenied = false

    /// Asks macOS for the running players never asked yet (its own dialog),
    /// and notes a refusal. A dictation never asks: the dialog would take the
    /// focus from the app the text goes to.
    func checkMusicPermission() {
        Task { musicDenied = await AppleEventPlayer.anyDenied() }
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
            await Language.resolveDefault()
            let supported = await SpeechTranscriber.supportedLocales
            languages = supported.sorted { Language.name($0).localizedStandardCompare(Language.name($1)) == .orderedAscending }
            // Match the stored identifier to the spelling macOS uses.
            let current = Language.current
            if let match = languages.first(where: { $0.identifier(.bcp47) == current.identifier(.bcp47) }) {
                language = match.identifier
            }
        }
    }

    /// The picked microphone's UID; "" follows the system default.
    var microphone = Microphone.selected ?? "" {
        didSet {
            guard microphone != oldValue else { return }
            Microphone.selected = microphone.isEmpty ? nil : microphone
            Microphone.selectedName = microphones.first { $0.id == microphone }?.name
        }
    }
    var microphones: [Microphone.Device] = []
    var defaultMicrophone: String?

    /// Read again each time Settings opens: a microphone may have been plugged in since.
    func loadMicrophones() {
        microphones = Microphone.inputs()
        defaultMicrophone = Microphone.defaultName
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
    enum Page { case dictation, general }

    let page: Page
    @Bindable var model: SettingsModel
    @Bindable var updater: Updater
    let record: (Shortcut.Kind) -> Void
    let set: (Shortcut?, Shortcut.Kind) -> Void
    /// Blablabla Dev never updates (see `Updater`): no update controls that would do nothing.
    var dev = Build.isDev
    var version = Build.version()

    var body: some View {
        Form {
            switch page {
            case .dictation: dictation
            case .general: general
            }
        }
        .formStyle(.grouped)
        // Wide enough for the longest shortcut row on one line in every
        // language: "Default", "None" and ⌃⌥⇧⌘ + a long name for Space.
        .frame(width: 540)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var dictation: some View {
        Section {
            shortcutRow("Shortcut", .dictation, current: model.shortcut, standard: .standard)
            Text("Press once to dictate, or hold the keys down and release to insert. ↩︎ inserts, ⎋ cancels.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Language", selection: $model.language) {
                if model.languages.isEmpty {
                    Text(Language.name(Language.current)).tag(model.language)
                }
                ForEach(model.languages, id: \.identifier) { locale in
                    Text(Language.name(locale)).tag(locale.identifier)
                }
            }
            Picker("Microphone", selection: $model.microphone) {
                if let name = model.defaultMicrophone {
                    Text("System Default (\(name))").tag("")
                } else {
                    Text("System Default").tag("")
                }
                Divider()
                ForEach(model.microphones) { device in
                    Text(device.name).tag(device.id)
                }
                if !model.microphone.isEmpty, !model.microphones.contains(where: { $0.id == model.microphone }) {
                    Text("\(Microphone.selectedName ?? model.microphone) (not connected)").tag(model.microphone)
                }
            }
            .onAppear { model.loadMicrophones() }
            Toggle("Show the text as a subtitle while dictating", isOn: $model.showText)
            Toggle("Soft sounds at the start and on insert", isOn: $model.sounds)
            Toggle(isOn: $model.pauseMusic) {
                Text("Pause music while dictating")
                Text("Music and Spotify play again when the dictation ends.")
            }
            if model.pauseMusic, model.musicDenied {
                HStack {
                    Text("macOS doesn't let Blablabla control Music or Spotify. Allow Blablabla in Privacy & Security › Automation.")
                        .font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        Section("History") {
            shortcutRow("Search and Paste", .history, current: model.historyShortcut, standard: .standardHistory)
            Text("Opens the history over the current app: type to search, ↑↓ to choose, ↩︎ pastes the dictation where the cursor was.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var general: some View {
        Section {
            Toggle("Open Blablabla at login", isOn: $model.openAtLogin)
            Toggle("Check for updates automatically", isOn: dev ? .constant(false) : $updater.automatic)
                .disabled(dev)
            LabeledContent {
                if let version = updater.available, !dev {
                    Button("Install \(version)…") { updater.offerInstall(version) }
                        .buttonStyle(.glassProminent)
                } else {
                    Button("Check Now") { Task { await updater.check() } }
                        .disabled(dev || updater.state == .checking)
                }
            } label: {
                Text("Version \(version)")
                Text(status).foregroundStyle(.secondary)
            }
        }
        Section {
            HStack {
                Text("By Level UP Solutions · free software (MIT)")
                    .foregroundStyle(.secondary)
                Spacer()
                Link("Website", destination: URL(string: "https://levups.github.io/blablabla/")!)
                Link("Source Code", destination: URL(string: "https://github.com/\(Updater.repository)")!)
            }
            .font(.callout)
        }
    }

    /// A shortcut button (click, then type the keys), with "Default" when
    /// changed and, for an optional one, "None" to turn it off.
    @ViewBuilder
    private func shortcutRow(_ title: LocalizedStringKey, _ kind: Shortcut.Kind, current: Shortcut?,
                             standard: Shortcut) -> some View {
        let recording = model.recording == kind
        LabeledContent(title) {
            HStack(spacing: 8) {
                // The keys, not the label: a label saved in another language
                // ("⌃⇧Espace") is still the default shortcut.
                if !recording, current?.key != standard.key {
                    Button("Default") { set(standard, kind) }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12))
                }
                if !recording, kind == .history, current != nil {
                    Button("None") { set(nil, kind) }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12))
                }
                Button { record(kind) } label: {
                    Text(recording ? String(localized: "Type the shortcut…")
                                   : current?.label ?? String(localized: "None"))
                        .font(.system(size: 13, weight: .medium))
                        .frame(minWidth: 130)
                }
                .buttonStyle(.glass)
            }
            // Never squeezed nor wrapped: the row keeps its layout when the
            // shortcut changes or is being recorded.
            .lineLimit(1)
            .fixedSize()
        }
        if let problem = model.problem, problem.kind == kind {
            Text(problem.message).font(.callout).foregroundStyle(.orange)
        }
    }

    private var status: String {
        if dev { return String(localized: "Updates are off in Blablabla Dev.") }
        return switch updater.state {
        case .idle: String(localized: "Your voice and text never leave the Mac.")
        case .checking: String(localized: "Checking…")
        case .upToDate: String(localized: "Blablabla is up to date.")
        case .failed: String(localized: "Can't check right now.")
        case .available(let version): String(localized: "Version \(version) is available.")
        }
    }
}
