import AppKit
import ApplicationServices

/// Puts text into the focused app, leaving the clipboard as it was.
enum Inserter {
    /// Whether macOS lets us post keystrokes and read the focused element.
    static func trusted(prompt: Bool) -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    static func insert(_ text: String) {
        guard !text.isEmpty else { return }
        if UserDefaults.standard.string(forKey: "insertMode") == "ax", insertWithAccessibility(text) {
            return
        }
        paste(text)
    }

    /// Replaces the selection of the focused element through the Accessibility
    /// API. Instant and clipboard-free, but some apps (terminals, web views)
    /// report success without changing anything, hence opt-in for now.
    private static func insertWithAccessibility(_ text: String) -> Bool {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return false }
        let element = focused as! AXUIElement
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }

    /// ⌘V with our text on the clipboard, then the previous clipboard back.
    /// Marked transient and concealed so clipboard managers skip it.
    private static func paste(_ text: String) {
        let board = NSPasteboard.general
        let saved = snapshot(board)

        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        board.writeObjects([item])
        let ours = board.changeCount

        let source = CGEventSource(stateID: .combinedSessionState)
        // Ignore modifiers still physically held (the shortcut's ⌃⌥⇧).
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval)
        let v: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        // The target reads the clipboard when it handles ⌘V; give it a beat
        // before restoring, and never clobber something copied meanwhile.
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard board.changeCount == ours else { return }
            restore(saved, to: board)
        }
    }

    private static func snapshot(_ board: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (board.pasteboardItems ?? []).map { item in
            var types: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { types[type] = data }
            }
            return types
        }
    }

    private static func restore(_ saved: [[NSPasteboard.PasteboardType: Data]], to board: NSPasteboard) {
        board.clearContents()
        guard !saved.isEmpty else { return }
        let items = saved.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        board.writeObjects(items)
    }
}
