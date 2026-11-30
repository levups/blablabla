import AppKit
import SwiftUI

/// Floating Liquid Glass pill at the bottom of the screen: a waveform
/// following the voice, and optionally the live text. Never takes focus or
/// the mouse.
final class Overlay {
    private let panel: NSPanel
    private let size: NSSize

    init(live: LiveText, showText: Bool, waveform: Bool = true) {
        size = showText ? NSSize(width: 640, height: 68) : NSSize(width: 236, height: 60)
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
        let view = OverlayView(live: live, showText: showText, waveform: waveform, size: size)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        // AppKit's own Liquid Glass, the material of the menu bar and
        // Control Center: refracts what is behind the pill, adapts to light
        // and dark content.
        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
        glass.cornerRadius = size.height / 2
        // `.clear` is the see-through variant (the regular one frosts heavily).
        glass.style = .clear
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        glass.contentView = host
        panel.contentView = glass
    }

    /// Self-test aid: the pill's view drawn into a PNG (without the glass
    /// blur, which only the window server composites).
    func snapshot(to url: URL) {
        guard let view = panel.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    func show() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 56))
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
    }

    /// A short message in the same place, gone after a few seconds.
    static func notice(_ message: String, for duration: Duration = .seconds(4)) {
        let live = LiveText()
        live.final = message
        let overlay = Overlay(live: live, showText: true, waveform: false)
        overlay.show()
        Task {
            try? await Task.sleep(for: duration)
            overlay.hide()
        }
    }

    func hide() {
        let panel = self.panel
        Task {
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 0 }
            panel.orderOut(nil)
        }
    }
}

private struct OverlayView: View {
    let live: LiveText
    let showText: Bool
    let waveform: Bool
    let size: NSSize

    var body: some View {
        HStack(spacing: 16) {
            if waveform {
                Waveform(live: live)
                    .frame(width: showText ? 132 : 188, height: 34)
            } else {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Waveform.gradient)
            }
            if showText {
                Group {
                    if live.text.isEmpty {
                        Text("Je t'écoute…").foregroundStyle(.secondary)
                    } else {
                        Text("\(live.final)\(Text(live.volatile).foregroundStyle(.secondary))")
                    }
                }
                .font(.system(size: 15, weight: .medium))
                .lineLimit(2)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
        .frame(width: size.width, height: size.height)
    }
}

/// Mirrored rounded bars scrolling right to left, violet to coral like the
/// app icon, fading at the edges. Drawn every frame from `LiveText.levels`
/// (refilled at a steady 40 Hz) and slid by the time since the last step,
/// so the motion is continuous even though the microphone delivers audio in
/// 100 ms chunks. Silence keeps a slow ripple so the pill never looks frozen.
struct Waveform: View {
    let live: LiveText

    static let gradient = LinearGradient(
        colors: [Color(red: 0.42, green: 0.30, blue: 0.94), Color(red: 0.80, green: 0.36, blue: 0.78),
                 Color(red: 1, green: 0.44, blue: 0.44)],
        startPoint: .leading, endPoint: .trailing)

    var body: some View {
        TimelineView(.animation) { timeline in
            let now = timeline.date
            Canvas { context, size in
                let levels = live.levels
                let count = levels.count
                let step = size.width / CGFloat(count - 1)
                let barWidth = max(2, step * 0.55)
                let elapsed = now.timeIntervalSince(live.lastStep)
                let slide = CGFloat(min(1, elapsed / LiveText.stepInterval)) * step
                let t = now.timeIntervalSinceReferenceDate
                var bars = Path()
                for i in 0..<count {
                    let x = CGFloat(i) * step - slide + step
                    guard x > -barWidth, x < size.width + barWidth else { continue }
                    let ripple = 0.06 + 0.04 * sin(t * 3 + Double(i) * 0.45)
                    let level = max(CGFloat(levels[i]), CGFloat(ripple))
                    let height = max(barWidth, level * size.height)
                    bars.addRoundedRect(
                        in: CGRect(x: x - barWidth / 2, y: (size.height - height) / 2, width: barWidth, height: height),
                        cornerSize: CGSize(width: barWidth / 2, height: barWidth / 2))
                }
                context.fill(bars, with: .linearGradient(
                    Gradient(colors: [Color(red: 0.42, green: 0.30, blue: 0.94), Color(red: 0.80, green: 0.36, blue: 0.78),
                                      Color(red: 1, green: 0.44, blue: 0.44)]),
                    startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
            }
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                   .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }
}
