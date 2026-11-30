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
