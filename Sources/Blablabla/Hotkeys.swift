import AppKit
import Carbon.HIToolbox

/// Global hotkeys through Carbon's RegisterEventHotKey. It is still the only
/// public API that both needs no Accessibility permission and keeps the key
/// from reaching the focused app. Events arrive on the main thread.
final class Hotkeys {
    struct Key: Hashable {
        let code: UInt32
        let modifiers: UInt32
    }

    enum Phase { case pressed, released }

    static let shared = Hotkeys()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: (Phase) -> Void] = [:]
    private var nextID: UInt32 = 1
    private var installed = false

    /// Registers `key` and returns an id to unregister it later.
    @discardableResult
    func register(_ key: Key, _ handler: @escaping (Phase) -> Void) -> UInt32? {
        installHandlerOnce()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x424C_4142), id: id) // "BLAB"
        let status = RegisterEventHotKey(
            key.code, key.modifiers, hotKeyID, GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else {
            Log.write("hotkey \(key) not registered: \(status)")
            return nil
        }
        refs[id] = ref
        handlers[id] = handler
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers.removeValue(forKey: id)
    }

    fileprivate func dispatch(id: UInt32, phase: Phase) {
        handlers[id]?(phase)
    }

    private func installHandlerOnce() {
        guard !installed else { return }
        installed = true
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetEventDispatcherTarget(), hotkeyCallback, 2, &types, nil, nil)
    }
}

/// A C callback cannot be actor-isolated; Carbon calls it on the main thread.
private nonisolated func hotkeyCallback(
    _: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    let phase: Hotkeys.Phase = GetEventKind(event) == UInt32(kEventHotKeyPressed) ? .pressed : .released
    let id = hotKeyID.id
    MainActor.assumeIsolated { Hotkeys.shared.dispatch(id: id, phase: phase) }
    return noErr
}

/// Spots, while a shortcut is being recorded, a key press that never reaches
/// the app: another app's event tap or hotkey took it (Raycast's dictation
/// takes ⌃Space this way). macOS still lets us register the same shortcut,
/// which would then never fire. The keyboard's own state still shows the key
/// down, so poll it and compare with the key presses that arrived.
final class SwallowedKeys {
    enum Verdict: Equatable { case wait, reached, swallowed }

    /// How long a key seen down may take to arrive, and how much earlier
    /// than the poll that saw it down it may already have arrived.
    static let grace: TimeInterval = 0.25
    static let lead: TimeInterval = 0.3

    /// What became of a key the keyboard showed down at `seenDown`, given
    /// when it last reached the app (nil: never).
    static func verdict(seenDown: TimeInterval, reached: TimeInterval?, now: TimeInterval) -> Verdict {
        if let reached, reached >= seenDown - lead { return .reached }
        return now - seenDown < grace ? .wait : .swallowed
    }

    private static let modifierKeys: Set<Int> = [
        kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift, kVK_Option, kVK_RightOption,
        kVK_Control, kVK_RightControl, kVK_CapsLock, kVK_Function,
    ]

    private struct Press {
        let since: TimeInterval
        let flags: NSEvent.ModifierFlags
        var settled: Bool
    }

    private var timer: Timer?
    private var presses: [UInt16: Press] = [:]
    private var reached: [UInt16: TimeInterval] = [:]
    private var onSwallowed: ((NSEvent) -> Void)?

    /// Starts watching; `swallowed` gets the key press rebuilt as an event.
    func start(_ swallowed: @escaping (NSEvent) -> Void) {
        stop()
        onSwallowed = swallowed
        // Keys already down (the Space that clicked the button) are not new presses.
        for code in Self.keyCodes where CGEventSource.keyState(.hidSystemState, key: code) {
            presses[code] = Press(since: 0, flags: [], settled: true)
        }
        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// A key press reached the app.
    func arrived(_ event: NSEvent) {
        reached[event.keyCode] = ProcessInfo.processInfo.systemUptime
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        presses = [:]
        reached = [:]
        onSwallowed = nil
    }

    private static let keyCodes = (0..<128).filter { !modifierKeys.contains($0) }.map(UInt16.init)

    private func poll() {
        let now = ProcessInfo.processInfo.systemUptime
        let flags = NSEvent.ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.hidSystemState).rawValue))
        var down: Set<UInt16> = []
        for code in Self.keyCodes where CGEventSource.keyState(.hidSystemState, key: code) {
            down.insert(code)
            // Typed in another app, it was never ours. Checked now, not later:
            // the app that takes a shortcut often comes to the front.
            if presses[code] == nil { presses[code] = Press(since: now, flags: flags, settled: !NSApp.isActive) }
        }
        for (code, press) in presses {
            if press.settled {
                if !down.contains(code) { presses[code] = nil }
                continue
            }
            let verdict = Self.verdict(seenDown: press.since, reached: reached[code], now: now)
            guard verdict != .wait else { continue }
            presses[code]?.settled = true
            if !down.contains(code) { presses[code] = nil }
            if verdict == .swallowed, let event = Self.event(code, press.flags) {
                onSwallowed?(event)
                return // the handler may have stopped the watch
            }
        }
    }

    /// The key press as the app would have received it.
    private static func event(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent? {
        guard let cgEvent = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { return nil }
        cgEvent.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
        return NSEvent(cgEvent: cgEvent)
    }
}
