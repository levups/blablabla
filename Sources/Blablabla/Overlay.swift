import AppKit
import SwiftUI

/// Floating Liquid Glass pill at the bottom of the screen: a waveform
/// following the voice, and optionally the live text. Never takes focus or
/// the mouse.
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

    /// Room around the pill for the aura's glow.
    private static let margin: CGFloat = 32

    /// Darkens the glass so white text stands out on any background, while
    /// the aura still shows through.
    static let tint = NSColor(white: 0.06, alpha: 0.62)

    init(live: LiveText, showText: Bool, waveform: Bool = true, symbol: String = "doc.on.clipboard") {
        size = showText ? NSSize(width: 640, height: 80) : NSSize(width: 236, height: 60)
        let margin = Self.margin
        let panelSize = NSSize(width: size.width + 2 * margin, height: size.height + 2 * margin)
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
        aura.frame = NSRect(origin: .zero, size: panelSize)

        let host = NSHostingView(rootView: OverlayView(live: live, showText: showText, waveform: waveform, symbol: symbol, size: size))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        // AppKit's own Liquid Glass; `.clear` is the see-through variant, so
        // the aura beneath shows through it, refracted.
        let glass = NSGlassEffectView(frame: NSRect(origin: NSPoint(x: margin, y: margin), size: size))
        glass.cornerRadius = size.height / 2
        glass.style = .clear
        glass.tintColor = Self.tint
        glass.contentView = host

        let container = NSView(frame: NSRect(origin: .zero, size: panelSize))
        container.addSubview(aura)
        container.addSubview(glass)
        panel.contentView = container
        self.glass = glass
        self.host = host
        self.aura = aura
    }

    /// The pill's place in the panel.
    private var pill: NSRect { NSRect(origin: NSPoint(x: Self.margin, y: Self.margin), size: size) }

    /// The glass as a circle in the middle of the pill.
    private var dot: NSRect {
        NSRect(x: Self.margin + (size.width - size.height) / 2, y: Self.margin, width: size.height, height: size.height)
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
        panel.orderFrontRegardless()
        let (glass, host, aura, pill) = (self.glass, self.host, self.aura, self.pill)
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
        let (panel, glass, host, aura, dot) = (self.panel, self.glass, self.host, self.aura, self.dot)
        Task {
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.8, 0.4)
                context.allowsImplicitAnimation = true
                host.animator().alphaValue = 0
                aura.animator().alphaValue = 0
                if !Motion.reduced { glass.animator().frame = dot }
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
    let symbol: String
    let size: NSSize

    var body: some View {
        HStack(spacing: 16) {
            if waveform {
                Waveform(live: live)
                    .frame(width: showText ? 120 : 188, height: 34)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Waveform.gradient)
            }
            if showText {
                if waveform {
                    FlowingText(live: live)
                        .frame(height: FlowingText.height)
                } else {
                    Text(live.final)
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 30)
        .frame(width: size.width, height: size.height)
        .overlay { Edge(live: live, animated: waveform) }
    }
}

/// Live text written out character by character, left to right and line
/// after line, redrawn every display frame (120 Hz on ProMotion). The whole
/// text is laid out up front, so words never jump lines while typing; each
/// character rises in from a blur. A single line sits centred; two lines
/// fill the space; past that the text glides up.
private struct FlowingText: View {
    let live: LiveText

    static let font = Font.system(size: 16, weight: .medium)
    static let visibleLines = 2
    static let height: CGFloat = 46

    var body: some View {
        if live.target.isEmpty {
            Text("Je t'écoute…")
                .font(Self.font)
                .foregroundStyle(.white.opacity(0.75))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            TimelineView(.animation(minimumInterval: Motion.textInterval, paused: !live.typing)) { timeline in
                Text(live.target)
                    .font(Self.font)
                    .textRenderer(TypingRenderer(revealed: live.revealed(at: timeline.date),
                                                 visibleLines: Self.visibleLines, height: Self.height,
                                                 plain: Motion.reduced))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .clipped()
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                                       .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

/// Draws the glyphs of a laid-out text up to `revealed` (a position in the
/// text, in the same UTF-16 units as the layout's character indices): the
/// last few fade and rise in from a blur, the rest are not drawn. Positions
/// come from each glyph's own character index, so spaces and line breaks
/// that draw nothing never shift the cursor.
private struct TypingRenderer: TextRenderer {
    var revealed: Double
    var visibleLines: Int
    var height: CGFloat
    /// Reduce Motion: characters only fade in, without rising or blurring.
    var plain = false

    private struct LineInfo {
        var start: Double
        var top: CGFloat
        var bottom: CGFloat
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        guard let origin = layout.first?.first?.characterIndices.first else { return }
        func position(_ slice: Text.Layout.RunSlice) -> Double? {
            slice.characterIndices.first.map { Double(origin.distance(to: $0)) }
        }

        var lines: [LineInfo] = []
        for line in layout {
            let start = line.lazy.flatMap { $0 }.compactMap(position).first ?? .infinity
            let bounds = line.typographicBounds.rect
            lines.append(LineInfo(start: start, top: bounds.minY, bottom: bounds.maxY))
        }
        guard !lines.isEmpty else { return }

        // The cursor's line: the last one that starts at or before it.
        let cursor = lines.lastIndex { $0.start <= revealed } ?? 0
        let intoLine = max(0, revealed - lines[cursor].start)

        // Vertical offset that frames lines up to `last`: the last
        // `visibleLines` of them, centred in the height.
        func offset(framing last: Int) -> CGFloat {
            let first = max(0, last - visibleLines + 1)
            let block = lines[last].bottom - lines[first].top
            return (height - block) / 2 - lines[first].top
        }
        // Moving to a new line glides over its first characters.
        var y = offset(framing: cursor)
        if cursor > 0 {
            let t = min(1, intoLine / 6)
            let eased = t * t * t * (t * (6 * t - 15) + 10) // smootherstep
            let from = offset(framing: cursor - 1)
            y = from + (y - from) * eased
        }
        context.translateBy(x: 0, y: y)

        // Only the lines that can show: those scrolled out above and those
        // not reached yet draw nothing.
        let firstShown = max(0, cursor - visibleLines)
        for (index, line) in layout.enumerated() {
            if index < firstShown { continue }
            if index > cursor + 1 { break }
            for run in line {
                for slice in run {
                    guard let at = position(slice) else { continue }
                    let progress = min(1, max(0, (revealed - at) / LiveText.fadeSpan))
                    guard progress > 0 else { continue }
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
                    .opacity(0.3)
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
