import AppKit
import SwiftUI

/// Floating Liquid Glass pill at the bottom of the screen: a waveform
/// following the voice, filling the pill. Optionally, the live text as a
/// one-line subtitle just above it. Never takes focus or the mouse.
///
/// Three layers: a coloured aura that breathes with the voice, the system's
/// clear Liquid Glass over it (so the glass refracts colour, not just a
/// blurred desktop), and the content with a specular edge on top.
final class Overlay {
    private let panel: NSPanel
    private let size: NSSize
    private let glass: NSGlassEffectView
    private let host: NSView
    private let aura: NSView
    private let subtitle: NSView?

    /// Room around the pill for the aura's glow.
    private static let margin: CGFloat = 32
    /// The subtitle's size, and the space between it and the pill.
    private static let subtitleSize = NSSize(width: 680, height: 44)
    private static let subtitleGap: CGFloat = 10

    /// Darkens the glass so white text stands out on any background, while
    /// the aura still shows through.
    static let tint = NSColor(white: 0.06, alpha: 0.8)

    /// `waveform`: a dictation, with the live text as a subtitle if
    /// `showText`. Otherwise a notice: a symbol and the text of `live.final`.
    init(live: LiveText, showText: Bool, waveform: Bool = true, symbol: String = "doc.on.clipboard") {
        size = waveform ? NSSize(width: 280, height: 64) : NSSize(width: 640, height: 80)
        let margin = Self.margin
        let withSubtitle = waveform && showText
        let panelSize = NSSize(
            width: max(size.width, withSubtitle ? Self.subtitleSize.width : 0) + 2 * margin,
            height: size.height + 2 * margin + (withSubtitle ? Self.subtitleSize.height + Self.subtitleGap : 0))
        let pill = NSRect(origin: NSPoint(x: (panelSize.width - size.width) / 2, y: margin), size: size)
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        // Always dark glass and white text, whatever the system appearance
        // and whatever lies behind: readable on a white page as on a dark one.
        panel.appearance = NSAppearance(named: .darkAqua)

        let aura = NSHostingView(rootView: Aura(live: live, size: size, animated: waveform))
        aura.sizingOptions = []
        aura.frame = pill.insetBy(dx: -margin, dy: -margin)

        let host = NSHostingView(rootView: OverlayView(live: live, waveform: waveform, symbol: symbol, size: size))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        // AppKit's own Liquid Glass; `.clear` is the see-through variant, so
        // the aura beneath shows through it, refracted.
        let glass = NSGlassEffectView(frame: pill)
        glass.cornerRadius = size.height / 2
        glass.style = .clear
        glass.tintColor = Self.tint
        glass.contentView = host

        let container = NSView(frame: NSRect(origin: .zero, size: panelSize))
        container.addSubview(aura)
        container.addSubview(glass)
        if withSubtitle {
            let subtitle = NSHostingView(rootView: Subtitle(live: live, size: Self.subtitleSize))
            subtitle.sizingOptions = []
            subtitle.frame = NSRect(origin: NSPoint(x: (panelSize.width - Self.subtitleSize.width) / 2,
                                                    y: pill.maxY + Self.subtitleGap),
                                    size: Self.subtitleSize)
            container.addSubview(subtitle)
            self.subtitle = subtitle
        } else {
            subtitle = nil
        }
        panel.contentView = container
        self.glass = glass
        self.host = host
        self.aura = aura
        self.pill = pill
    }

    /// The pill's place in the panel.
    private let pill: NSRect

    /// The glass as a circle in the middle of the pill.
    private var dot: NSRect {
        NSRect(x: pill.midX - size.height / 2, y: pill.minY, width: size.height, height: size.height)
    }

    /// Fast start, long soft landing: how macOS opens its own panels.
    private static let morph = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)

    func show() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 56 - Self.margin))
        }
        panel.alphaValue = 0
        // Reduce Motion: the pill fades in, without morphing.
        glass.frame = Motion.reduced ? pill : dot
        host.alphaValue = 0
        aura.alphaValue = 0
        subtitle?.alphaValue = 0
        panel.orderFrontRegardless()
        let (glass, host, aura, pill, subtitle) = (self.glass, self.host, self.aura, self.pill, self.subtitle)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            context.timingFunction = Self.morph
            context.allowsImplicitAnimation = true
            panel.animator().alphaValue = 1
            glass.animator().frame = pill
        }
        // Content and aura follow once the pill has mostly opened.
        Task {
            try? await Task.sleep(for: .milliseconds(40))
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                host.animator().alphaValue = 1
                aura.animator().alphaValue = 1
                subtitle?.animator().alphaValue = 1
            }
        }
    }

    /// A short message in the same place, gone after a few seconds.
    static func notice(_ message: String, symbol: String = "doc.on.clipboard", for duration: Duration = .seconds(5)) {
        let live = LiveText()
        live.final = message
        let overlay = Overlay(live: live, showText: true, waveform: false, symbol: symbol)
        overlay.show()
        Task {
            try? await Task.sleep(for: duration)
            overlay.hide()
        }
    }

    /// Folds back into a circle and fades away.
    func hide() {
        let (panel, glass, host, aura, dot, subtitle) = (self.panel, self.glass, self.host, self.aura, self.dot, self.subtitle)
        Task {
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.8, 0.4)
                context.allowsImplicitAnimation = true
                host.animator().alphaValue = 0
                aura.animator().alphaValue = 0
                subtitle?.animator().alphaValue = 0
                if !Motion.reduced { glass.animator().frame = dot }
                panel.animator().alphaValue = 0
            }
            panel.orderOut(nil)
        }
    }
}

private struct OverlayView: View {
    let live: LiveText
    let waveform: Bool
    let symbol: String
    let size: NSSize

    var body: some View {
        Group {
            if waveform {
                // The waveform is the pill: it fills its height.
                Waveform(live: live)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 8)
            } else {
                HStack(spacing: 16) {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Waveform.gradient)
                    Text(live.final)
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 22)
                .padding(.trailing, 30)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay { Edge(live: live, animated: waveform) }
    }
}

/// The live text as a subtitle above the pill: one line, white on a dark
/// plate, written out character by character at the right edge while
/// older words slide out to the left through a fade. It shows while words
/// come and fades away a few seconds after the last one, so a pause leaves
/// only the waveform.
private struct Subtitle: View {
    @Observable final class Visibility { var shown = false }

    let live: LiveText
    let size: NSSize
    /// Owned by the overlay, created once with it.
    let visibility = Visibility()

    static let font = Font.system(size: 17, weight: .medium)
    static let padding: CGFloat = 20
    /// How long the subtitle stays once the words stop.
    static let linger: Duration = .seconds(3)

    var body: some View {
        let width = size.width - 2 * Self.padding
        TimelineView(.animation(minimumInterval: Motion.textInterval, paused: !live.typing)) { timeline in
            Text(live.target.replacing("\n", with: " "))
                .font(Self.font)
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .textRenderer(TickerRenderer(revealed: live.revealed(at: timeline.date), width: width,
                                             plain: Motion.reduced))
                .frame(width: width, alignment: .leading)
        }
        .frame(width: size.width, height: size.height)
        // Words leaving on the left fade out over the padding.
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .black, location: Self.padding / size.width)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.black.opacity(0.78))
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        }
        .opacity(visibility.shown ? 1 : 0)
        .animation(.easeOut(duration: 0.25), value: visibility.shown)
        .task(id: live.target) {
            visibility.shown = !live.target.isEmpty
            try? await Task.sleep(for: Self.linger)
            if !Task.isCancelled { visibility.shown = false }
        }
    }
}

/// Draws one line of text up to `revealed` (a position in the text, in the
/// same UTF-16 units as the layout's character indices), shifted left so
/// the cursor stays at the right edge of `width`: the text glides left as
/// it is typed, never jumps. The last characters fade and rise in from a
/// blur; those not reached yet, and those far off to the left, are not
/// drawn.
private struct TickerRenderer: TextRenderer {
    var revealed: Double
    var width: CGFloat
    /// Reduce Motion: characters only fade in, without rising or blurring.
    var plain = false

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        guard let origin = layout.first?.first?.characterIndices.first else { return }
        var slices: [(at: Double, slice: Text.Layout.RunSlice)] = []
        for line in layout {
            for run in line {
                for slice in run {
                    if let index = slice.characterIndices.first {
                        slices.append((Double(origin.distance(to: index)), slice))
                    }
                }
            }
        }

        // The cursor: the right edge of the glyph being typed, partway
        // through it, so the line slides smoothly.
        var cursor: CGFloat = 0
        for (at, slice) in slices where at < revealed {
            let bounds = slice.typographicBounds.rect
            cursor = max(cursor, bounds.minX + bounds.width * min(1, revealed - at))
        }
        let shift = min(0, width - cursor)
        context.translateBy(x: shift, y: 0)

        for (at, slice) in slices {
            let progress = min(1, max(0, (revealed - at) / LiveText.fadeSpan))
            guard progress > 0 else { continue }
            if slice.typographicBounds.rect.maxX + shift < -Subtitle.padding { continue }
            if progress >= 1 {
                context.draw(slice)
                continue
            }
            let eased = 1 - pow(1 - progress, 3)
            var glyph = context
            glyph.opacity = eased
            if plain { glyph.draw(slice); continue }
            glyph.translateBy(x: 0, y: (1 - eased) * 7)
            glyph.addFilter(.blur(radius: (1 - eased) * 5))
            glyph.draw(slice)
        }
    }
}

/// The colour beneath the glass: a soft periwinkle-to-rose glow, slowly
/// turning, brighter when the voice is louder. The glass refracts it, which
/// gives the pill its colour and depth on any background.
private struct Aura: View {
    let live: LiveText
    let size: NSSize
    let animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: Motion.decorationInterval, paused: !animated || Motion.reduced)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let loudness = animated ? Double(live.levels.suffix(10).max() ?? 0) : 0.3
            Capsule()
                .fill(AngularGradient(colors: Waveform.colors + [Waveform.colors[0]], center: .center,
                                      angle: .degrees(t * 30)))
                .frame(width: size.width - 12, height: size.height - 8)
                .blur(radius: 20)
                .opacity(0.22 + 0.33 * loudness)
                .scaleEffect(1 + 0.03 * loudness)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

/// The glass edge: a bright specular line along the top, as on a pane of
/// glass catching the light, and a thin, faint coloured rim that turns
/// slowly.
private struct Edge: View {
    let live: LiveText
    let animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: Motion.decorationInterval, paused: !animated || Motion.reduced)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let shape = Capsule().inset(by: 0.75)
            ZStack {
                shape.stroke(AngularGradient(colors: Waveform.colors + [Waveform.colors[0]], center: .center,
                                             angle: .degrees(t * 40)),
                             lineWidth: 1)
                    .opacity(0.6)
                shape.stroke(LinearGradient(stops: [.init(color: .white.opacity(0.85), location: 0),
                                                    .init(color: .white.opacity(0.15), location: 0.35),
                                                    .init(color: .clear, location: 0.6),
                                                    .init(color: .white.opacity(0.25), location: 1)],
                                            startPoint: .top, endPoint: .bottom),
                             lineWidth: 1.2)
                    .blendMode(.plusLighter)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Mirrored rounded bars scrolling right to left, in the app's soft palette, fading at the edges. Drawn every frame from `LiveText.levels`
/// (refilled at a steady 40 Hz) and slid by the time since the last step,
/// so the motion is continuous even though the microphone delivers audio in
/// 100 ms chunks. Silence keeps a slow ripple so the pill never looks frozen.
struct Waveform: View {
    let live: LiveText

    /// Periwinkle, lavender, dusty rose: the app icon's hues, softened.
    static let colors = [Color(red: 0.47, green: 0.49, blue: 0.93), Color(red: 0.62, green: 0.53, blue: 0.90),
                         Color(red: 0.86, green: 0.58, blue: 0.78)]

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

/// How much motion the overlay may use: Reduce Motion (accessibility) and
/// Low Power Mode are read when a dictation starts.
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The text follows the display (120 Hz on ProMotion), 30 fps in Low
    /// Power Mode.
    static var textInterval: Double? { ProcessInfo.processInfo.isLowPowerModeEnabled ? 1.0 / 30 : nil }

    /// The slowly turning aura and rim look the same at 30 fps.
    static let decorationInterval: Double? = 1.0 / 30
}
