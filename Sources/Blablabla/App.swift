import AppKit
import Carbon.HIToolbox

@main
enum Main {
    static func main() {
        UserDefaults.standard.register(defaults: ["showText": true, "sounds": true])
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

enum Preferences {
    /// A soft sound when a dictation starts and when its text goes in.
    static var sounds: Bool {
        get { UserDefaults.standard.bool(forKey: "sounds") }
        set { UserDefaults.standard.set(newValue, forKey: "sounds") }
    }

    /// The live text in the pill (on by default).
    static var showText: Bool {
        get { UserDefaults.standard.bool(forKey: "showText") }
        set { UserDefaults.standard.set(newValue, forKey: "showText") }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = Controller()
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        NSApp.mainMenu = mainMenu()
        controller.onState = { [weak self] state in self?.show(state) }
        show(.idle)
        controller.setUp()
    }

    private func show(_ state: Controller.State) {
        let name = switch state {
        case .idle: "ellipsis.bubble"
        case .recording: "waveform.circle.fill"
        case .finishing: "text.bubble.fill"
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Blablabla")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if controller.shortcutActive {
            let header = NSMenuItem(
                title: String(localized: "Dictate: \(Shortcut.current.label) · ↩︎ inserts · ⎋ cancels"),
                action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
        } else {
            add(menu, String(localized: "Shortcut \(Shortcut.current.label) unavailable: choose another…"),
                #selector(openSettings), symbol: "exclamationmark.triangle")
        }
        if Onboarding.needed {
            add(menu, String(localized: "Missing permissions…"), #selector(openOnboarding),
                symbol: "exclamationmark.triangle")
        }
        if let version = Updater.shared.available {
            add(menu, String(localized: "Install Blablabla \(version)…"), #selector(installUpdate),
                symbol: "arrow.down.circle")
        }
        menu.addItem(.separator())

        let recent = History.all().prefix(8)
        if recent.isEmpty {
            let none = NSMenuItem(title: String(localized: "No dictations yet"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for entry in recent {
            var title = entry.text.count > 60 ? String(entry.text.prefix(60)) + "…" : entry.text
            if entry.cancelled == true { title = String(localized: "Cancelled: \(title)") }
            let item = add(menu, title, #selector(copyEntry(_:)))
            item.toolTip = String(localized: "Click to copy: \(entry.text)")
            item.representedObject = entry.text
            if let icon = AppIcons.icon(for: entry.bundle)?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
        }
        if recent.contains(where: { $0.cancelled != true }) {
            add(menu, String(localized: "Paste Last Dictation"), #selector(pasteLast), symbol: "doc.on.clipboard")
        }
        let search = Shortcut.history.map { String(localized: "Search and Paste (\($0.label))…") }
            ?? String(localized: "Search and Paste…")
        add(menu, search, #selector(openPicker), symbol: "magnifyingglass")
        add(menu, String(localized: "Full History…"), #selector(openHistory), key: "h", symbol: "clock.arrow.circlepath")
        menu.addItem(.separator())
        add(menu, String(localized: "Custom Words…"), #selector(openVocabulary), symbol: "character.book.closed")
        add(menu, String(localized: "Settings…"), #selector(openSettings), key: ",", symbol: "gearshape")
        menu.addItem(.separator())
        // No ⌘Q here: in our windows it closes the window, not the app.
        let quit = menu.addItem(withTitle: String(localized: "Quit Blablabla"),
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
    }

    /// Never shown (the app has no Dock icon), but it routes the usual keys
    /// in our windows: ⌘W and ⌘Q close the window (Blablabla stays in the
    /// menu bar), and the Edit commands work in text fields.
    private func mainMenu() -> NSMenu {
        let app = NSMenu()
        let close = String(localized: "Close")
        app.addItem(withTitle: close, action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: close, action: #selector(NSWindow.performClose(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: String(localized: "Edit"))
        edit.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)),
                     keyEquivalent: "a")
        edit.addItem(withTitle: String(localized: "Find"), action: #selector(NSResponder.performTextFinderAction(_:)),
                     keyEquivalent: "f")
        let main = NSMenu()
        for submenu in [app, edit] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "",
                     symbol: String? = nil) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return item
    }

    @objc private func copyEntry(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Inserts the latest dictation again, in the app that was in front
    /// before the menu opened (a status menu never takes the focus).
    @objc private func pasteLast() {
        guard let last = History.all().first(where: { $0.cancelled != true }) else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(150)) // the menu closes first
            if Inserter.insert(last.text) == .leftOnClipboard {
                Overlay.notice(String(localized: "Text copied: paste it with ⌘V."))
            }
        }
    }

    @objc private func openHistory() { HistoryWindow.shared.show() }

    @objc private func openPicker() { HistoryPicker.shared.show() }

    @objc private func openSettings() { SettingsWindow.shared.show() }

    @objc private func openVocabulary() { VocabularyWindow.shared.show() }

    @objc private func openOnboarding() { Onboarding.shared.show() }

    @objc private func installUpdate() {
        if let version = Updater.shared.available { Updater.shared.offerInstall(version) }
    }
}

/// The dictation flow: shortcut → record with live waveform → ↩︎ inserts, ⎋ cancels.
/// Holding the shortcut past `holdThreshold` makes its release insert too.
final class Controller {
    enum State { case idle, recording, finishing }

    var onState: ((State) -> Void)?

    private var locale: Locale { Language.current }
    private let holdThreshold: Duration = .milliseconds(350)

    private var state = State.idle { didSet { onState?(state) } }
    private var dictation: Dictation?
    private var overlay: Overlay?
    private var pressedAt: ContinuousClock.Instant?
    private var targetApp: NSRunningApplication?
    private var sessionKeys: [UInt32] = []
    private var starting: Task<Void, Never>?
    private var startedAt: ContinuousClock.Instant?

    func setUp() {
        if !use(Shortcut.current) {
            Overlay.notice(String(localized: "The shortcut \(Shortcut.current.label) is already taken by another app. Choose another one in Blablabla's settings."),
                           symbol: "keyboard")
        }
        if let history = Shortcut.history, !useHistory(history) {
            Log.write("history shortcut \(history.label) taken")
        }
        SettingsWindow.shared.apply = { [weak self] shortcut, kind in
            guard let self else { return false }
            switch kind {
            case .dictation: return shortcut.map(use) ?? false
            case .history: return useHistory(shortcut)
            }
        }
        SettingsWindow.shared.pause = { [weak self] kind, paused in
            guard let self else { return }
            switch (kind, paused) {
            case (.dictation, true): unregisterShortcut()
            case (.dictation, false): _ = use(Shortcut.current)
            case (.history, true): _ = useHistory(nil)
            case (.history, false): _ = useHistory(Shortcut.history)
            }
        }
        Onboarding.shared.onMicrophoneGranted = { [weak self] in self?.warmUp() }
        SettingsWindow.shared.languageChanged = { [weak self] in
            SpeechModel.shared.state = .unknown
            Dictation.forgetFormat()
            self?.warmUp()
        }
        if Onboarding.needed { Onboarding.shared.show() }
        // Touching the input before the microphone is authorized would
        // trigger the system prompt behind the onboarding's back.
        if PermissionsModel.micGranted { warmUp() }
        Updater.shared.startAutomaticChecks()
    }

    private var shortcutID: UInt32?

    /// Whether the dictation shortcut is registered (macOS refuses one that
    /// another app already holds).
    var shortcutActive: Bool { shortcutID != nil }

    /// Registers `shortcut` in place of the current one; false if macOS
    /// refused it (already taken), in which case none is registered.
    func use(_ shortcut: Shortcut) -> Bool {
        unregisterShortcut()
        shortcutID = Hotkeys.shared.register(shortcut.key) { [weak self] phase in self?.shortcut(phase) }
        return shortcutID != nil
    }

    private func unregisterShortcut() {
        if let shortcutID { Hotkeys.shared.unregister(shortcutID) }
        shortcutID = nil
    }

    private var historyID: UInt32?

    /// Registers the history picker's shortcut in place of the current one
    /// (nil: none); false if macOS refused it.
    func useHistory(_ shortcut: Shortcut?) -> Bool {
        if let historyID { Hotkeys.shared.unregister(historyID) }
        historyID = nil
        guard let shortcut else { return true }
        historyID = Hotkeys.shared.register(shortcut.key) { [weak self] phase in
            if phase == .pressed, self?.state == .idle { HistoryPicker.shared.toggle() }
        }
        return historyID != nil
    }

    private var warmingUp = false

    /// Loads the speech model (downloading it on first use). Runs again
    /// after a failure, at the next dictation.
    private func warmUp() {
        guard !warmingUp, !SpeechModel.shared.isReady else { return }
        warmingUp = true
        Task {
            await Language.resolveDefault()
            await Dictation.preheat(locale: locale)
            warmingUp = false
        }
    }

    private func shortcut(_ phase: Hotkeys.Phase) {
        switch (phase, state) {
        case (.pressed, .idle):
            pressedAt = .now
            begin()
        case (.pressed, .recording):
            confirm()
        case (.released, .recording):
            if let pressedAt, pressedAt.duration(to: .now) >= holdThreshold { confirm() }
            pressedAt = nil
        default:
            break
        }
    }

    private func begin() {
        guard PermissionsModel.micGranted else {
            Onboarding.shared.show()
            return
        }
        switch SpeechModel.shared.state {
        case .downloading(let progress):
            let percent = Int(progress.fractionCompleted * 100)
            Overlay.notice(String(localized: "macOS is downloading the dictation model (\(Language.name(locale)), \(percent)%). Try again in a moment."),
                           symbol: "arrow.down.circle")
            return
        case .failed, .unknown:
            warmUp()
        case .preparing, .ready:
            break
        }
        HistoryPicker.shared.close()
        let started = ContinuousClock.now
        startedAt = started
        targetApp = NSWorkspace.shared.frontmostApplication
        let dictation = Dictation()
        self.dictation = dictation
        state = .recording

        let overlay = Overlay(live: dictation.live, showText: Preferences.showText)
        self.overlay = overlay
        overlay.show()

        // ↩︎ (and keypad ⌤) confirm, ⎋ cancels: registered only while recording,
        // so they never reach the focused app. With any modifier too: ⇧↩︎ or
        // ⌘↩︎ would otherwise reach the app and could send a message.
        let modifiers = [0, shiftKey, cmdKey, optionKey, controlKey, cmdKey | shiftKey, optionKey | shiftKey,
                         controlKey | shiftKey, cmdKey | optionKey]
        for code in [kVK_Return, kVK_ANSI_KeypadEnter] {
            for modifier in modifiers {
                if let id = Hotkeys.shared.register(.init(code: UInt32(code), modifiers: UInt32(modifier)), { [weak self] phase in
                    if phase == .pressed { self?.confirm() }
                }) { sessionKeys.append(id) }
            }
        }
        if let id = Hotkeys.shared.register(.init(code: UInt32(kVK_Escape), modifiers: 0), { [weak self] phase in
            if phase == .pressed { self?.cancel() }
        }) { sessionKeys.append(id) }

        starting = Task {
            do {
                try await dictation.start(locale: locale, vocabulary: TextPolish.rules(from: Vocabulary.load()).terms)
                // Once the mic is open: played earlier, the sound stutters
                // while macOS starts the input, and it then means "speak now".
                if state == .recording { Feedback.play(.start) }
                Log.write("listening after \(ms(started.duration(to: .now))) ms")
            } catch {
                Log.write("start failed: \(error)")
                if state == .recording {
                    await cancelNow(waitForStart: false)
                    Overlay.notice(String(localized: "The dictation couldn't start: \(error.localizedDescription)."),
                                   symbol: "exclamationmark.triangle")
                }
            }
        }
    }

    private func confirm() {
        guard state == .recording, let dictation else { return }
        state = .finishing
        endSession()
        let pressed = ContinuousClock.now
        Task {
            // ↩︎ during start-up: let the analyzer take the audio buffered
            // so far, then finish as usual.
            await starting?.value
            // The custom words: the engine ignores them, so they apply here.
            let text = TextPolish.apply(await dictation.finish(), rules: TextPolish.rules(from: Vocabulary.load()),
                                        isWord: TextPolish.isWord)
            let finalised = pressed.duration(to: .now)
            overlay?.hide()
            overlay = nil
            if !text.isEmpty {
                // If something took the focus meanwhile (our menu or a
                // window), ⌘V would land there: give it back first.
                if let targetApp, NSWorkspace.shared.frontmostApplication != targetApp {
                    targetApp.activate()
                    for _ in 0..<20 where NSWorkspace.shared.frontmostApplication != targetApp {
                        try? await Task.sleep(for: .milliseconds(25))
                    }
                    Log.write("insert: focus given back to \(targetApp.localizedName ?? "?")")
                }
                if Inserter.insert(text) == .leftOnClipboard {
                    Overlay.notice(String(localized: "Text copied: paste it with ⌘V. Allow Blablabla in Accessibility to insert directly."))
                }
                Feedback.play(.inserted)
                History.append(text, app: targetApp?.localizedName, bundle: targetApp?.bundleIdentifier,
                               seconds: startedAt.map { seconds($0.duration(to: pressed)) })
            }
            Log.write("confirm: final text \(ms(finalised)) ms after ↩︎, inserted at \(ms(pressed.duration(to: .now))) ms (\(text.count) chars)")
            self.dictation = nil
            state = .idle
        }
    }

    private func cancel() {
        guard state == .recording else { return }
        Task { await cancelNow() }
    }

    private func cancelNow(waitForStart: Bool = true) async {
        let current = dictation
        // ⎋ never loses what was said: a cancelled dictation with words in it
        // goes to the history (marked, never inserted).
        let said = current?.live.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if said.split(separator: " ").count >= 3 {
            History.append(said, app: targetApp?.localizedName, bundle: targetApp?.bundleIdentifier, cancelled: true)
        }
        endSession()
        overlay?.hide()
        overlay = nil
        state = .finishing
        if waitForStart { await starting?.value }
        await current?.cancel()
        dictation = nil
        state = .idle
        Log.write("cancelled")
    }

    private func endSession() {
        sessionKeys.forEach(Hotkeys.shared.unregister)
        sessionKeys = []
    }

    private func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func ms(_ duration: Duration) -> Int {
        Int(duration / .milliseconds(1))
    }
}
