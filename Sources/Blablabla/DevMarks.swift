import AppKit
import SwiftUI

// Blablabla Dev looks like the installed app otherwise, and was taken for it:
// its windows and menu bar icon carry a mark (its app icon gets a "DEV" band
// in bundle.sh).

/// "Dev" in an amber capsule, the colour of the band on the Dev app icon.
struct DevBadge: View {
    var body: some View {
        // Part of the app's name, Blablabla Dev: never translated.
        Text(verbatim: "Dev")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Color(red: 0.11, green: 0.11, blue: 0.12))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color(red: 1, green: 0.72, blue: 0), in: .capsule)
            .accessibilityLabel(Text(verbatim: "Blablabla Dev"))
    }
}

extension NSWindow {
    /// In Blablabla Dev, a Dev badge at the right of the title bar.
    func markDev(_ dev: Bool = Build.isDev) {
        guard dev else { return }
        let titlebar = frame.height - contentLayoutRect.height
        let height = titlebar > 0 ? titlebar : 28
        let host = NSHostingView(rootView: DevBadge()
            .padding(.trailing, 10)
            .frame(maxHeight: .infinity))
        host.frame.size = NSSize(width: host.fittingSize.width, height: height)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = host
        accessory.layoutAttribute = .trailing
        addTitlebarAccessoryViewController(accessory)
    }
}

/// An orange dot at the top right of the menu bar icon. A view over the
/// button, not drawn into its image: the image stays a template, which macOS
/// colours for a light or dark menu bar (and which would drop any colour).
final class DevDot: NSView {
    override func draw(_: NSRect) {
        NSColor.systemOrange.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }

    /// Adds the dot to `button` in Blablabla Dev; it stays as the image changes.
    static func add(to button: NSButton, dev: Bool = Build.isDev) {
        guard dev else { return }
        let dot = DevDot()
        dot.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(dot)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            dot.centerXAnchor.constraint(equalTo: button.centerXAnchor, constant: 8),
            dot.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: -6),
        ])
    }
}
