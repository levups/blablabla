import AppKit
import Carbon.HIToolbox

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

enum Preferences {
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
        let header = NSMenuItem(title: "Dicter : \(Shortcut.current.label) · ↩︎ insère · ⎋ annule", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        if Onboarding.needed {
            add(menu, "⚠︎ Autorisations manquantes…", #selector(openOnboarding))
        }
        menu.addItem(.separator())
        let recent = History.all().prefix(8)
        if recent.isEmpty {
            let none = NSMenuItem(title: "Aucune dictée", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for entry in recent {
            let title = entry.text.count > 60 ? String(entry.text.prefix(60)) + "…" : entry.text
            let item = add(menu, title, #selector(copyEntry(_:)))
            item.toolTip = entry.text
            item.representedObject = entry.text
        }
        add(menu, "Tout l'historique…", #selector(openHistory), key: "h")
        menu.addItem(.separator())
        add(menu, "Mots personnalisés…", #selector(openVocabulary))
        add(menu, "Réglages…", #selector(openSettings), key: ",")
        menu.addItem(.separator())
        // No ⌘Q here: in our windows it closes the window, not the app.
        menu.addItem(withTitle: "Quitter Blablabla", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    /// Never shown (the app has no Dock icon), but it routes the usual keys
    /// in our windows: ⌘W and ⌘Q close the window (Blablabla stays in the
    /// menu bar), and the Edit commands work in text fields.
    private func mainMenu() -> NSMenu {
        let app = NSMenu()
        app.addItem(withTitle: "Fermer", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Fermer", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Édition")
        edit.addItem(withTitle: "Annuler", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Rétablir", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Couper", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copier", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Coller", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Tout sélectionner", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Rechercher", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "f")
        let main = NSMenu()
        for submenu in [app, edit] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func copyEntry(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func openHistory() { HistoryWindow.shared.show() }

    @objc private func openSettings() { SettingsWindow.shared.show() }

    @objc private func openVocabulary() { VocabularyWindow.shared.show() }

    @objc private func openOnboarding() { Onboarding.shared.show() }
}

/// The dictation flow: shortcut → record with live waveform → ↩︎ inserts, ⎋ cancels.
/// Holding the shortcut past `holdThreshold` makes its release insert too.
final class Controller {
    enum State { case idle, recording, finishing }

    var onState: ((State) -> Void)?

    private let locale = Locale(identifier: "fr-FR")
    private let holdThreshold: Duration = .milliseconds(350)

    private var state = State.idle { didSet { onState?(state) } }
    private var dictation: Dictation?
    private var overlay: Overlay?
    private var pressedAt: ContinuousClock.Instant?
    private var targetApp: NSRunningApplication?
    private var sessionKeys: [UInt32] = []
    private var starting: Task<Void, Never>?

    func setUp() {
        _ = use(Shortcut.current)
        SettingsWindow.shared.apply = { [weak self] in self?.use($0) ?? false }
        SettingsWindow.shared.pause = { [weak self] paused in
            guard let self else { return }
            if paused { unregisterShortcut() } else { _ = use(Shortcut.current) }
        }
        Onboarding.shared.onMicrophoneGranted = { [weak self] in self?.warmUp() }
        if Onboarding.needed, UserDefaults.standard.string(forKey: "selftest") == nil {
            Onboarding.shared.show()
        }
        // Touching the input before the microphone is authorized would
        // trigger the system prompt behind the onboarding's back.
        if PermissionsModel.micGranted { warmUp() }
    }

    private var shortcutID: UInt32?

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

    private var warmedUp = false

    private func warmUp() {
        guard !warmedUp else { return }
        warmedUp = true
        Task {
            await Dictation.preheat(locale: locale)
            switch UserDefaults.standard.string(forKey: "selftest") {
            case "YES": await selfTest()
            case let flow?: await flowTest(flow)
            case nil: break
            }
        }
    }

    /// `open Blablabla.app --args -selftest confirm|cancel[-<ms>]`: the real
    /// flow (begin, then ↩︎ or ⎋ after <ms>, 50 by default), nothing inserted.
    private func flowTest(_ flow: String) async {
        dryRun = true
        let parts = flow.split(separator: "-")
        let delay = parts.count > 1 ? Int(parts[1]) ?? 50 : 50
        Log.write("flowtest: \(parts[0]) after \(delay) ms")
        shortcut(.pressed)
        shortcut(.released)
        try? await Task.sleep(for: .milliseconds(delay))
        if parts[0] == "cancel" { cancel() } else { confirm() }
        for _ in 0..<50 where state != .idle { try? await Task.sleep(for: .milliseconds(100)) }
        Log.write("flowtest: state \(state) after \(delay) ms + up to 5 s")
    }

    /// Set by flow tests: the text is logged, not inserted.
    private var dryRun = false

    /// `open Blablabla.app --args -selftest YES`: one 3 s dictation without
    /// the shortcut, everything logged, nothing inserted.
    private func selfTest() async {
        Log.write("selftest: start")
        let dictation = Dictation()
        let overlay = Overlay(live: dictation.live, showText: true)
        overlay.show()
        do {
            try await dictation.start(locale: locale, vocabulary: Vocabulary.load())
        } catch {
            Log.write("selftest: start failed: \(error)")
        }
        for i in 1...3 {
            try? await Task.sleep(for: .seconds(1))
            overlay.snapshot(to: URL.temporaryDirectory.appending(path: "blablabla-overlay-\(i).png"))
        }
        let peak = dictation.live.levels.max() ?? 0
        let started = ContinuousClock.now
        let text = await dictation.finish()
        overlay.hide()
        Log.write("selftest: peak level \(peak), finish \(ms(started.duration(to: .now))) ms, text: \(text)")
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
        let started = ContinuousClock.now
        targetApp = NSWorkspace.shared.frontmostApplication
        let dictation = Dictation()
        self.dictation = dictation
        state = .recording

        let overlay = Overlay(live: dictation.live, showText: Preferences.showText)
        self.overlay = overlay
        overlay.show()

        // ↩︎ (and keypad ⌤) confirm, ⎋ cancels: registered only while recording,
        // so they never reach the focused app.
        for code in [kVK_Return, kVK_ANSI_KeypadEnter] {
            if let id = Hotkeys.shared.register(.init(code: UInt32(code), modifiers: 0), { [weak self] phase in
                if phase == .pressed { self?.confirm() }
            }) { sessionKeys.append(id) }
        }
        if let id = Hotkeys.shared.register(.init(code: UInt32(kVK_Escape), modifiers: 0), { [weak self] phase in
            if phase == .pressed { self?.cancel() }
        }) { sessionKeys.append(id) }

        starting = Task {
            do {
                try await dictation.start(locale: locale, vocabulary: Vocabulary.load())
                Log.write("listening after \(ms(started.duration(to: .now))) ms")
            } catch {
                Log.write("start failed: \(error)")
                if state == .recording { await cancelNow(waitForStart: false) }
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
            let text = await dictation.finish()
            let finalised = pressed.duration(to: .now)
            overlay?.hide()
            overlay = nil
            if !text.isEmpty, !dryRun {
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
                    Overlay.notice("Texte copié : colle-le avec ⌘V. Autorise Blablabla dans Accessibilité pour l'insertion directe.")
                }
                History.append(text, app: targetApp?.localizedName)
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

    private func ms(_ duration: Duration) -> Int {
        Int(duration / .milliseconds(1))
    }
}
