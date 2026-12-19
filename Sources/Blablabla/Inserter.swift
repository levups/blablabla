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
    enum Outcome { case pasted, leftOnClipboard, targetLost }

    static let readTimeout: Duration = .seconds(3)
    static let afterRead: Duration = .milliseconds(300)

    /// Whether macOS lets us post keystrokes.
    static func trusted(prompt: Bool) -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Without Accessibility a synthetic ⌘V is silently dropped, so the text
    /// stays on the clipboard for the user to paste.
    static func insert(_ text: String, board: NSPasteboard = .general,
                       canPaste: () -> Bool = { true }) -> Outcome {
        func copyOnly() -> Outcome {
            board.clearContents()
            board.setString(text, forType: .string)
            return .targetLost
        }
        guard canPaste() else { return copyOnly() }
        guard trusted(prompt: false) else {
            board.clearContents()
            board.setString(text, forType: .string)
            Log.write("insert: no Accessibility permission, text left on the clipboard")
            return .leftOnClipboard
        }
        // Dictating right after a word or a full stop: add the space a
        // typist would.
        let pasted = adapt(text, after: textBeforeCaret())
        let paste = Paste(text: pasted, board: board)
        guard canPaste() else { return copyOnly() }
        paste.run()
        return .pasted
    }

    /// The dictated text fitted to what precedes the caret: a space after a
    /// word, and a lowercase first word mid-sentence ("…et il faut" rather
    /// than "…et Il faut"), only for common words, never a name.
    nonisolated static func adapt(_ text: String, after before: String?) -> String {
        guard let before, !before.isEmpty else { return text }
        var text = text
        let lastVisible = before.last { !$0.isWhitespace }
        let startsSentence = before.last.map(\.isNewline) == true || lastVisible.map { ".!?…".contains($0) } ?? true
        if !startsSentence { text = lowercasingCommonFirstWord(text) }
        return needsSpace(after: before.last) && text.first?.isNewline != true ? " " + text : text
    }

    nonisolated static let commonFirstWords: Set<String> = [
        "je", "j'", "tu", "il", "elle", "on", "nous", "vous", "ils", "elles", "le", "la", "les", "l'", "un", "une",
        "des", "ce", "c'", "ça", "cela", "cet", "cette", "ces", "et", "mais", "ou", "donc", "car", "que", "qu'",
        "qui", "quand", "si", "s'", "en", "dans", "pour", "avec", "sur", "par", "de", "d'", "du", "au", "aux", "à",
        "puis", "alors", "oui", "non", "mon", "ma", "mes", "ton", "ta", "tes", "son", "sa", "ses", "notre", "nos",
        "votre", "vos", "leur", "leurs", "est", "sont", "tout", "tous", "toute", "toutes", "très", "plus", "moins",
        "comme", "parce", "aussi", "ensuite", "enfin", "voilà", "merci", "bon", "bien", "y", "n'", "ne", "pas",
        "the", "a", "an", "and", "but", "or", "so", "it", "we", "you", "they", "this", "that", "to", "of", "in",
    ]

    nonisolated static func lowercasingCommonFirstWord(_ text: String) -> String {
        var word = ""
        for character in text {
            if character.isLetter { word.append(character); continue }
            if character == "'" || character == "’" { word.append("'") }
            break
        }
        guard let first = text.first, first.isUppercase, commonFirstWords.contains(word.lowercased()) else { return text }
        return first.lowercased() + text.dropFirst()
    }

    /// Whether text that follows `character` needs a space first: after a
    /// letter, a digit or punctuation ending a word, but not at the start of
    /// a field, after a space or a line break, an apostrophe, an opening
    /// bracket or quote, a slash or a dash.
    nonisolated static func needsSpace(after character: Character?) -> Bool {
        guard let character, !character.isWhitespace else { return false }
        return !"([{«“‘\"'’/-–—@#".contains(character)
    }

    /// Up to three characters before the caret in the focused text field,
    /// read through Accessibility (best effort: apps that do not expose it,
    /// or take more than 150 ms to answer, give nil and nothing is adapted).
    /// An empty string means the caret is at the start of the field.
    static func textBeforeCaret() -> String? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &selection) else { return nil }
        guard selection.location > 0 else { return "" }
        let length = min(3, selection.location)
        var previous = CFRange(location: selection.location - length, length: length)
        guard let parameter = AXValueCreate(.cfRange, &previous) else { return nil }
        var string: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &string) == .success
        else { return nil }
        return string as? String
    }
}

/// One paste: promise, ⌘V, wait for the read, restore.
final class Paste: NSObject, @MainActor NSPasteboardItemDataProvider {
    private static var current: Paste? // keeps the provider alive until done

    private let text: String
    private let board: NSPasteboard
    private let saved: [[NSPasteboard.PasteboardType: Data]]
    private var changeCount = 0
    private var restore: Task<Void, Never>?
    private let started = ContinuousClock.now

    init(text: String, board: NSPasteboard) {
        // Restore before snapshotting, or we save the previous temporary text.
        Self.current?.finish()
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

    func run(post: (() -> Void)? = nil) {
        Self.current = self

        board.clearContents()
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: [.string])
        // Clipboard managers skip transient, concealed items.
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        board.writeObjects([item])
        changeCount = board.changeCount

        (post ?? postCommandV)()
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
    func finish(reason: String = "next paste") {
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
