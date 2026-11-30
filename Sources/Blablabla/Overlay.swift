import AppKit
import SwiftUI

/// Floating glass pill at the bottom of the screen: a waveform following the
/// voice, and optionally the live text. Never takes focus or the mouse.
final class Overlay {
    private let panel: NSPanel
    private let size: NSSize

    init(live: LiveText, showText: Bool) {
        size = showText ? NSSize(width: 620, height: 64) : NSSize(width: 220, height: 56)
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: OverlayView(live: live, showText: showText, size: size))
        host.sizingOptions = []
        panel.contentView = host
    }

    func show() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 48))
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
    }

    func hide() {
        let panel = self.panel
        Task {
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 0 }
            panel.orderOut(nil)
        }
    }
}

private struct OverlayView: View {
    let live: LiveText
    let showText: Bool
    let size: NSSize

    var body: some View {
        HStack(spacing: 14) {
            Waveform(levels: live.levels)
                .frame(width: showText ? 120 : 170, height: 28)
            if showText {
                Group {
                    if live.text.isEmpty {
                        Text("Je t'écoute…").foregroundStyle(.secondary)
                    } else {
                        Text("\(live.final)\(Text(live.volatile).foregroundStyle(.secondary))")
                    }
                }
                .font(.system(size: 15))
                .lineLimit(2)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .frame(width: size.width, height: size.height)
    }
}

/// Mirrored bars, newest on the right, tinted from violet to coral like the
/// app icon. Silence keeps a faint baseline so the pill never looks frozen.
private struct Waveform: View {
    let levels: [Float]

    var body: some View {
        let gradient = LinearGradient(
            colors: [Color(red: 0.42, green: 0.30, blue: 0.94), Color(red: 1, green: 0.44, blue: 0.44)],
            startPoint: .leading, endPoint: .trailing)
        GeometryReader { geo in
            let count = levels.count
            let spacing: CGFloat = 2
            let width = max(1, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            HStack(alignment: .center, spacing: spacing) {
                ForEach(levels.indices, id: \.self) { i in
                    // Older bars fade a little, so the wave reads as moving.
                    let age = Double(i) / Double(max(1, count - 1))
                    Capsule()
                        .frame(width: width, height: max(3, CGFloat(levels[i]) * geo.size.height))
                        .opacity(0.35 + 0.65 * age)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .foregroundStyle(gradient)
            .animation(.smooth(duration: 0.1), value: levels)
        }
    }
}
