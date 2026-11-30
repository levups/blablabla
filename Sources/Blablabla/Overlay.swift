import AppKit
import SwiftUI

/// Floating Liquid Glass pill at the bottom of the screen: a waveform
/// following the voice, and optionally the live text. Never takes focus or
/// the mouse.
final class Overlay {
    private let panel: NSPanel
    private let size: NSSize
    private let glass: NSGlassEffectView
    private let host: NSView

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
        host.frame = NSRect(origin: .zero, size: size)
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
        // The panel keeps the full size; the glass inside it morphs from a
        // circle to the pill and back.
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.addSubview(glass)
        panel.contentView = container
        self.glass = glass
        self.host = host
    }

    /// The glass as a circle in the middle of the pill.
    private var dot: NSRect {
        NSRect(x: (size.width - size.height) / 2, y: 0, width: size.height, height: size.height)
    }

    private static let morph = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)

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
        glass.frame = dot
        host.alphaValue = 0
        panel.orderFrontRegardless()
        let full = NSRect(origin: .zero, size: size)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.42
            context.timingFunction = Self.morph
            context.allowsImplicitAnimation = true
            panel.animator().alphaValue = 1
            glass.animator().frame = full
        }
        // The content fades in once the pill has mostly opened.
        let host = self.host
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.25; host.animator().alphaValue = 1 }
        }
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

    /// Folds back into a circle and fades away.
    func hide() {
        let (panel, glass, host, dot) = (self.panel, self.glass, self.host, self.dot)
        Task {
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.26
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                context.allowsImplicitAnimation = true
                host.animator().alphaValue = 0
                glass.animator().frame = dot
                panel.animator().alphaValue = 0
            }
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
                if waveform {
                    Teleprompter(text: live.shown)
                } else {
                    Text(live.final)
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
        .frame(width: size.width, height: size.height)
        .overlay { Rim(live: live, animated: waveform) }
    }
}

/// One line of live text, pinned to its end like a teleprompter: new
/// characters arrive on the right and the start slides out under a fade.
private struct Teleprompter: View {
    let text: String

    var body: some View {
        GeometryReader { geometry in
            Group {
                if text.isEmpty {
                    Text("Je t'écoute…").foregroundStyle(.secondary)
                } else {
                    Text(text)
                }
            }
            .font(.system(size: 16, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .frame(width: geometry.size.width, height: geometry.size.height,
                   alignment: text.isEmpty ? .leading : .trailing)
        }
        .clipped()
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                                   .init(color: .black, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }
}

/// A glowing violet-to-coral outline, so the pill stands out on any
/// background; it breathes with the voice.
private struct Rim: View {
    let live: LiveText
    let animated: Bool

    var body: some View {
        TimelineView(.animation(paused: !animated)) { timeline in
            let loudness = Double(live.levels.suffix(8).max() ?? 0)
            let breath = animated ? 0.5 + 0.5 * sin(timeline.date.timeIntervalSinceReferenceDate * 2.4) : 1
            let shape = Capsule().inset(by: 1)
            let gradient = AngularGradient(colors: Waveform.colors + [Waveform.colors[0]], center: .center,
                                           angle: .degrees(timeline.date.timeIntervalSinceReferenceDate * 40))
            ZStack {
                shape.stroke(gradient, lineWidth: 3).blur(radius: 6).opacity(0.35 + 0.45 * loudness)
                shape.stroke(gradient, lineWidth: 1.5).opacity(0.65 + 0.2 * breath)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Mirrored rounded bars scrolling right to left, violet to coral like the
/// app icon, fading at the edges. Drawn every frame from `LiveText.levels`
/// (refilled at a steady 40 Hz) and slid by the time since the last step,
/// so the motion is continuous even though the microphone delivers audio in
/// 100 ms chunks. Silence keeps a slow ripple so the pill never looks frozen.
struct Waveform: View {
    let live: LiveText

    /// Violet to coral, like the app icon.
    static let colors = [Color(red: 0.42, green: 0.30, blue: 0.94), Color(red: 0.80, green: 0.36, blue: 0.78),
                         Color(red: 1, green: 0.44, blue: 0.44)]

    static let gradient = LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)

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
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: Self.colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
                // A soft halo under the bars that brightens with the voice.
                let loudness = Double(levels.suffix(12).max() ?? 0)
                var glow = context
                glow.addFilter(.blur(radius: 7))
                glow.opacity = 0.25 + 0.55 * loudness
                glow.fill(bars, with: shading)
                context.fill(bars, with: shading)
            }
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                   .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }
}
