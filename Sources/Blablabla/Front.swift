import AppKit

/// Brings Blablabla's own windows (Settings, welcome, custom words) and its
/// alerts in front of the app the user is in.
///
/// A menu bar app (`.accessory`) asks to come forward with `NSApp.activate()`,
/// and since macOS 14 that is only a request: macOS often refuses it, above
/// all from the status item's menu, and the window then opens behind the app
/// in front. So while one of them is open Blablabla is a regular app, which
/// macOS lets come forward, and whose Dock icon and ⌘Tab entry bring the window
/// back once another app covers it. When the last one closes, it is a menu bar
/// app again.
extension NSWindow {
    /// In the middle of the screen the user is on. `center()` puts a window a third of the way
    /// down, and a window reopened would stay where it was left, maybe on another screen.
    func centerOnScreen() {
        // At the size its content asks for first, or it's centred at a size it's about to leave.
        contentViewController?.view.layoutSubtreeIfNeeded()
        layoutIfNeeded()
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        setFrameOrigin(NSPoint(x: (visible.midX - frame.width / 2).rounded(),
                               y: (visible.midY - frame.height / 2).rounded()))
    }
}

enum Front {
    /// What keeps Blablabla a regular app: the open windows and running alerts.
    private static var holders: Set<ObjectIdentifier> = []
    private static var observers: [ObjectIdentifier: NSObjectProtocol] = [:]

    static func show(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        if observers[id] == nil {
            observers[id] = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    if let observer = observers.removeValue(forKey: id) {
                        NotificationCenter.default.removeObserver(observer)
                    }
                    release(id)
                }
            }
        }
        hold(id)
        // On screen above the app in front now, even if macOS refuses to activate us.
        window.orderFrontRegardless()
        // Once the menu that asked for it has closed: macOS refuses to
        // activate an app while a menu still tracks.
        DispatchQueue.main.async {
            NSApp.activate()
            DispatchQueue.main.async { settle(window) }
        }
    }

    /// Makes the window key once Blablabla is active. While macOS still
    /// refuses (some apps, such as a terminal, keep the focus), it stays above
    /// the app in front without taking the keyboard: `makeKeyAndOrderFront`
    /// from an inactive app would put it back behind that app's windows. It
    /// becomes key as soon as Blablabla is activated, by a click on it or by
    /// macOS.
    private static func settle(_ window: NSWindow) {
        if NSApp.isActive {
            window.makeKeyAndOrderFront(nil)
            return
        }
        window.orderFrontRegardless()
        pending = window
        guard activation == nil else { return }
        activation = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if let activation { NotificationCenter.default.removeObserver(activation) }
                activation = nil
                if let window = pending, window.isVisible { window.makeKeyAndOrderFront(nil) }
                pending = nil
            }
        }
    }

    /// The window waiting for Blablabla to become active, and the observer
    /// that waits for it.
    private static weak var pending: NSWindow?
    private static var activation: NSObjectProtocol?

    /// `alert.runModal()`, as a regular app so macOS lets it come forward.
    @discardableResult
    static func runModal(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let id = ObjectIdentifier(alert)
        hold(id)
        defer { release(id) }
        NSApp.activate()
        return alert.runModal()
    }

    private static func hold(_ id: ObjectIdentifier) {
        holders.insert(id)
        NSApp.setActivationPolicy(.regular)
    }

    private static func release(_ id: ObjectIdentifier) {
        holders.remove(id)
        if holders.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}
