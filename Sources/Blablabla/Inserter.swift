import AppKit
import ApplicationServices

/// Puts text into the focused app through the clipboard and a synthetic ⌘V,
/// like every dictation app, then puts the previous clipboard back.
///
/// The text goes on the clipboard as a promise: macOS asks us for it when
/// the target app actually reads it. The previous clipboard comes back only
/// after that read (plus a beat for apps that read twice), so a slow app can
/// never paste the old content; if nothing reads it within `readTimeout`,
/// the restore happens anyway.
enum Inserter {
    enum Outcome { case pasted, leftOnClipboard }

    static let readTimeout: Duration = .seconds(3)
    static let afterRead: Duration = .milliseconds(300)

    /// Whether macOS lets us post keystrokes.
    static func trusted(prompt: Bool) -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Without Accessibility a synthetic ⌘V is silently dropped, so the text
    /// stays on the clipboard for the user to paste.
    static func insert(_ text: String) -> Outcome {
        let board = NSPasteboard.general
        guard trusted(prompt: false) else {
            board.clearContents()
            board.setString(text, forType: .string)
            Log.write("insert: no Accessibility permission, text left on the clipboard")
            return .leftOnClipboard
        }
        Paste(text: text, board: board).run()
        return .pasted
    }
}

/// One paste: promise, ⌘V, wait for the read, restore.
private final class Paste: NSObject, @MainActor NSPasteboardItemDataProvider {
    private static var current: Paste? // keeps the provider alive until done

    private let text: String
    private let board: NSPasteboard
    private let saved: [[NSPasteboard.PasteboardType: Data]]
    private var changeCount = 0
    private var restore: Task<Void, Never>?
    private let started = ContinuousClock.now

    init(text: String, board: NSPasteboard) {
        self.text = text
        self.board = board
        saved = (board.pasteboardItems ?? []).map { item in
            var types: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { types[type] = data }
            }
            return types
        }
    }

    func run() {
        Self.current?.finish() // a previous paste still waiting: settle it first
        Self.current = self

        board.clearContents()
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: [.string])
        // Clipboard managers skip transient, concealed items.
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        board.writeObjects([item])
        changeCount = board.changeCount

        postCommandV()
        scheduleRestore(after: Inserter.readTimeout, reason: "no read")
    }

    /// AppKit calls this on the main thread when an app reads the clipboard.
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        item.setString(text, forType: type)
        Log.write("insert: target read the text \(Int(started.duration(to: .now) / .milliseconds(1))) ms after ⌘V")
        scheduleRestore(after: Inserter.afterRead, reason: "read")
    }

    private func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Ignore modifiers still physically held (the shortcut's ⌃⌥⇧).
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval)
        let v: CGKeyCode = 9
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    private func scheduleRestore(after delay: Duration, reason: String) {
        restore?.cancel()
        restore = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.finish(reason: reason)
        }
    }

    /// Puts the previous clipboard back, unless something else was copied
    /// meanwhile.
    fileprivate func finish(reason: String = "next paste") {
        restore?.cancel()
        if Self.current === self { Self.current = nil }
        guard board.changeCount == changeCount else { return }
        board.clearContents()
        if !saved.isEmpty {
            board.writeObjects(saved.map { types in
                let item = NSPasteboardItem()
                for (type, data) in types { item.setData(data, forType: type) }
                return item
            })
        }
        Log.write("insert: clipboard restored (\(reason))")
    }
}
