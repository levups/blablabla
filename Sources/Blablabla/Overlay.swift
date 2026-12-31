import AppKit
import SwiftUI

/// Floating Liquid Glass pill at the bottom of the screen: a few soft bars
/// bouncing in place with the voice, in a glow around it that follows the
/// voice. Optionally, the live text as a one-line subtitle just above it, on
/// the same glass. Never takes focus; with `controls`, the
/// pointer over the pill shows cancel, pause and insert buttons, and only
/// then does the pill take the mouse (clicks elsewhere go through).
///
/// Three layers: a coloured aura (around a dictation's pill, beneath a
/// notice's, where the glass refracts it), the system's clear Liquid Glass,
/// and the content on top.
final class Overlay {
    /// What the pill's buttons do: the same as ⎋, a pause, and ↩︎.
    struct Controls {
        let cancel: () -> Void
        let togglePause: () -> Void
        let confirm: () -> Void
    }

    @Observable final class Pointer { var over = false }

    private let panel: NSPanel
    private let size: NSSize
    private let glass: NSGlassEffectView
    private let host: NSView
    private let aura: NSView
    private let subtitle: NSView?
    private let controls: Controls?
    private let pointer: Pointer
    private let bars: VoiceBars
    private var tracking: Task<Void, Never>?
    /// Fades the subtitle's glass in and out with its words.
    private var revealing: Task<Void, Never>?

    /// Room around the pill for the aura's glow.
    private static let margin: CGFloat = 32
    /// The subtitle's size, and the space between it and the pill.
    private static let subtitleSize = NSSize(width: 680, height: 44)
    private static let subtitleGap: CGFloat = 10

    /// Darkens the glass so white text stands out on any background, while
    /// the aura still shows through.
    static let tint = NSColor(white: 0.06, alpha: 0.8)

    /// `waveform`: a dictation, with the live text as a subtitle if
    /// `live.showsSubtitle`, and `controls` on hover. Otherwise a notice: a symbol and
    /// the text of `live.final`.
    init(live: LiveText, waveform: Bool = true, symbol: String = "doc.on.clipboard",
         controls: Controls? = nil) {
        let controls = waveform ? controls : nil, pointer = Pointer(), bars = VoiceBars(reduced: Motion.reduced)
        size = waveform ? NSSize(width: 280, height: 64) : NSSize(width: 640, height: 80)
        let margin = Self.margin
        let withSubtitle = waveform && live.showsSubtitle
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
        // The buttons' tooltips: Blablabla is never the active app meanwhile.
        panel.allowsToolTipsWhenApplicationIsInactive = controls != nil
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        // Always dark glass and white text, whatever the system appearance
        // and whatever lies behind: readable on a white page as on a dark one.
        panel.appearance = NSAppearance(named: .darkAqua)

        let aura = NSHostingView(rootView: Aura(bars: bars, size: size, animated: waveform))
        aura.sizingOptions = []
        aura.frame = pill.insetBy(dx: -margin, dy: -margin)

        let host = FirstClickHostingView(rootView: OverlayView(
            live: live, waveform: waveform, symbol: symbol, size: size, controls: controls, pointer: pointer,
            bars: bars))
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
            // The same dark glass as a notice's pill. It comes and goes with
            // the words; the view around it comes and goes with the overlay.
            let content = Subtitle(live: live, size: Self.subtitleSize)
            let text = NSHostingView(rootView: content)
            text.sizingOptions = []
            text.frame = NSRect(origin: .zero, size: Self.subtitleSize)
            let plate = NSGlassEffectView(frame: text.frame)
            plate.cornerRadius = Self.subtitleSize.height / 2
            plate.style = .clear
            plate.tintColor = Self.tint
            plate.contentView = text
            plate.alphaValue = 0
            let subtitle = NSView(frame: NSRect(origin: NSPoint(x: (panelSize.width - Self.subtitleSize.width) / 2,
                                                                y: pill.maxY + Self.subtitleGap),
                                                size: Self.subtitleSize))
            subtitle.addSubview(plate)
            container.addSubview(subtitle)
            self.subtitle = subtitle
            let visibility = content.visibility
            revealing = Task { @MainActor in
                for await shown in Observations({ visibility.shown }) {
                    await NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.25
                        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        plate.animator().alphaValue = shown ? 1 : 0
                    }
                }
            }
        } else {
            subtitle = nil
        }
        panel.contentView = container
        self.glass = glass
        self.host = host
        self.aura = aura
        self.pill = pill
        self.controls = controls
        self.pointer = pointer
        self.bars = bars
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
        if controls != nil { trackPointer() }
    }

    /// A click-through window gets no hover events, so the pointer's place is
    /// read 30 times a second instead. Over the pill, the panel takes the
    /// mouse so its buttons can be clicked; anywhere else it lets it through.
    /// The panel never becomes key and never activates the app: the focus
    /// stays in the app being dictated to.
    private func trackPointer() {
        tracking = Task { [weak self] in
            while !Task.isCancelled {
                self?.followPointer()
                try? await Task.sleep(for: .seconds(1.0 / 30))
            }
        }
    }

    private func followPointer() {
        let over = pill.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY).contains(NSEvent.mouseLocation)
        guard pointer.over != over else { return }
        pointer.over = over
        panel.ignoresMouseEvents = !over
    }

    /// A short message in the same place, gone after a few seconds.
    static func notice(_ message: String, symbol: String = "doc.on.clipboard", for duration: Duration = .seconds(5)) {
        let live = LiveText(showsSubtitle: false)
        live.receive(message, isFinal: true)
        let overlay = Overlay(live: live, waveform: false, symbol: symbol)
        overlay.show()
        Task {
            try? await Task.sleep(for: duration)
            overlay.hide()
        }
    }

    /// Folds back into a circle and fades away.
    func hide() {
        tracking?.cancel()
        tracking = nil
        revealing?.cancel()
        revealing = nil
        panel.ignoresMouseEvents = true
        bars.closing = true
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
    let controls: Overlay.Controls?
    let pointer: Overlay.Pointer
    let bars: VoiceBars

    var body: some View {
        Group {
            if waveform {
                ZStack {
                    // The bars and their light fill the pill. They settle
                    // and dim while paused, and dim behind the buttons.
                    LivingBars(live: live, bars: bars, veiled: pointer.over && controls != nil)
                    if let controls, pointer.over {
                        PillControls(controls: controls, paused: live.paused)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: pointer.over)
                .animation(.easeOut(duration: 0.2), value: live.paused)
            } else {
                HStack(spacing: 16) {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Palette.gradient)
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
    }
}

/// Over the bars while the pointer is on the pill: cancel on the left,
/// pause or resume in the middle, insert on the right.
private struct PillControls: View {
    let controls: Overlay.Controls
    let paused: Bool

    var body: some View {
        HStack {
            PillButton(symbol: "xmark", label: String(localized: "Cancel"),
                       help: String(localized: "Cancel without inserting (⎋)"), action: controls.cancel)
            Spacer()
            PillButton(symbol: paused ? "play.fill" : "pause.fill",
                       label: paused ? String(localized: "Resume") : String(localized: "Pause"),
                       help: paused ? String(localized: "Resume listening") : String(localized: "Pause listening"),
                       action: controls.togglePause)
            Spacer()
            PillButton(symbol: "checkmark", label: String(localized: "Insert"),
                       help: String(localized: "Insert the text (↩︎)"), action: controls.confirm)
        }
        .padding(.horizontal, 12)
    }
}

private struct PillButton: View {
    let symbol: String
    let label: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(Style())
        .accessibilityLabel(label)
        .help(help)
    }

    /// A soft disc of light on the dark glass, brighter while pressed.
    struct Style: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(.white)
                .background(Circle().fill(.white.opacity(configuration.isPressed ? 0.3 : 0.16)))
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

/// Takes the first click without the window being key: the overlay never
/// becomes key, so without this the buttons would need two clicks.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

/// The live text as a subtitle above the pill: one line, white on dark
/// glass, written out word by word at the right edge while older
/// words slide out to the left through a fade. It shows while words come and
/// fades away a few seconds after the last one, so a pause leaves only the
/// bars.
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
        let window = SubtitleWindow(text: live.shown, words: live.words)
        let text = window.text
        let guessStart = live.guessStart - window.offset
        TimelineView(.animation(minimumInterval: Motion.textInterval, paused: !live.animating)) { timeline in
            Text(text)
                .font(Self.font)
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                // At rest, every word is shown, whatever the paused timeline's date.
                .textRenderer(TickerRenderer(words: window.words, date: live.animating ? timeline.date : .distantFuture,
                                             guessStart: guessStart, width: width, plain: Motion.reduced))
                .frame(width: width, alignment: .leading)
        }
        .frame(width: size.width, height: size.height)
        // Words leaving on the left fade out over the padding.
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .black, location: Self.padding / size.width)],
                           startPoint: .leading, endPoint: .trailing)
        }
        // The overlay fades the subtitle's glass, and the text with it.
        .task(id: live.revision) {
            visibility.shown = !live.shown.isEmpty
            try? await Task.sleep(for: Self.linger)
            if !Task.isCancelled { visibility.shown = false }
        }
    }
}

/// Bound layout work per frame without shortening the actual transcript.
struct SubtitleWindow {
    let raw: String
    var text: String { raw.replacing("\n", with: " ") }
    let words: [WordReveal.Word]
    let offset: Int

    init(text: String, words: [WordReveal.Word]) {
        let tail = text.suffix(512)
        if tail.startIndex == text.startIndex {
            raw = text
            offset = 0
            self.words = words
            return
        }
        let skipped = text.utf16.count - tail.utf16.count
        offset = skipped
        raw = String(tail)
        var start = words.endIndex
        while start > 0, words[start - 1].range.upperBound > skipped { start -= 1 }
        self.words = words[start...].map { word in
            var local = word
            local.range = max(0, word.range.lowerBound - skipped)..<(word.range.upperBound - skipped)
            return local
        }
    }
}

/// Draws one line of text word by word, shifted left so the newest word
/// ends at the right edge of `width`. Each word fades and rises in from a
/// blur while the line glides left by its width, so the text never jumps;
/// words not reached yet, and those far off to the left, are not drawn.
private struct TickerRenderer: TextRenderer {
    var words: [WordReveal.Word]
    var date: Date
    /// Where the engine's guess starts, in UTF-16 units: its words are dimmer.
    var guessStart: Int
    var width: CGFloat
    /// Reduce Motion: words only fade in, without rising, blurring or gliding.
    var plain = false

    static let guessOpacity = 0.7

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        // Slices come in visual order: in right-to-left text the first one
        // is the last character, so the text starts at the smallest index.
        let slices = layout.flatMap { line in line.flatMap { run in run.map { $0 } } }
            .compactMap { slice in slice.characterIndices.first.map { (index: $0, slice: slice) } }
        guard let origin = slices.map(\.index).reduce(nil, { lowest, index in
            lowest.map { $0.distance(to: index) < 0 ? index : $0 } ?? index
        }) else { return }
        // Each glyph with its word (by its own character index, in UTF-16
        // units); spaces belong to no word and draw nothing.
        var glyphs: [(word: Int, slice: Text.Layout.RunSlice)] = []
        var extents = [ClosedRange<CGFloat>?](repeating: nil, count: words.count)
        for (index, slice) in slices {
            guard let word = word(at: origin.distance(to: index)) else { continue }
            glyphs.append((word, slice))
            let bounds = slice.typographicBounds.rect
            extents[word] = extents[word].map { min($0.lowerBound, bounds.minX)...max($0.upperBound, bounds.maxX) }
                ?? bounds.minX...bounds.maxX
        }
        let progress = words.map { WordReveal.progress(of: $0, at: date) }
        let eased = progress.map { 1 - pow(1 - $0, 3) }

        // The right edge of the text so far: it glides from one word's end
        // to the next's as the word fades in. Words rewritten in place hold
        // the line where it was.
        var cursor: CGFloat = 0
        for (word, extent) in extents.enumerated() where progress[word] > 0 || words[word].inPlace {
            guard let extent else { continue }
            cursor += (extent.upperBound - cursor) * (plain || words[word].inPlace ? 1 : eased[word])
        }
        let shift = min(0, width - cursor)
        context.translateBy(x: shift, y: 0)

        for (word, slice) in glyphs where progress[word] > 0 {
            if slice.typographicBounds.rect.maxX + shift < -Subtitle.padding { continue }
            let guess = words[word].range.lowerBound >= guessStart
            if progress[word] >= 1, !guess {
                context.draw(slice)
                continue
            }
            var glyph = context
            glyph.opacity = eased[word] * (guess ? Self.guessOpacity : 1)
            if !plain, progress[word] < 1 {
                glyph.translateBy(x: 0, y: (1 - eased[word]) * 6)
                glyph.addFilter(.blur(radius: (1 - eased[word]) * 3))
            }
            glyph.draw(slice)
        }
    }

    /// The word at a UTF-16 offset, if any (words are in order).
    private func word(at offset: Int) -> Int? {
        var (low, high) = (0, words.count)
        while low < high {
            let middle = (low + high) / 2
            if words[middle].range.upperBound <= offset { low = middle + 1 } else { high = middle }
        }
        return low < words.count && words[low].range.contains(offset) ? low : nil
    }
}

/// A soft periwinkle-to-rose glow, slowly turning. Around a dictation's pill
/// it shines only outside the glass, so the pill stays dark behind its bars,
/// and follows the bars' glow: faint in silence, wide and bright when the
/// voice is loud, out while paused. Beneath a notice it lies behind the
/// glass, which refracts it.
private struct Aura: View {
    let bars: VoiceBars
    let size: NSSize
    let animated: Bool

    var body: some View {
        // Reduce Motion stops the turning, not the breathing with the voice.
        TimelineView(.animation(minimumInterval: Motion.decorationInterval, paused: !animated)) { timeline in
            let t = Motion.reduced ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let colours = AngularGradient(colors: Palette.colors + [Palette.colors[0]], center: .center,
                                          angle: .degrees(t * 30))
            if animated {
                // Only the bars play the levels out; the aura follows their glow.
                let loudness = bars.glow
                Capsule()
                    .fill(colours)
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 6 + 10 * loudness)
                    .opacity(0.12 + 0.7 * loudness)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .mask { Surround(hole: size).fill(style: FillStyle(eoFill: true)) }
            } else {
                Capsule()
                    .fill(colours)
                    .frame(width: size.width - 12, height: size.height - 8)
                    .blur(radius: 20)
                    .opacity(0.32)
                    .scaleEffect(1.009)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    /// Everything but the pill, centred, whose glass it leaves dark (2 pt
    /// in from its edge, so no gap shows along the rim).
    nonisolated private struct Surround: Shape {
        let hole: NSSize

        func path(in rect: CGRect) -> Path {
            var path = Path(rect)
            let pill = CGRect(x: rect.midX - hole.width / 2, y: rect.midY - hole.height / 2,
                              width: hole.width, height: hole.height).insetBy(dx: 2, dy: 2)
            path.addRoundedRect(in: pill, cornerSize: CGSize(width: pill.height / 2, height: pill.height / 2))
            return path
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

    /// The bars too; 30 fps under Reduce Motion, where they only fade.
    static var barsInterval: Double? { reduced ? 1.0 / 30 : textInterval }

    /// The slowly turning aura looks the same at 30 fps.
    static let decorationInterval: Double? = 1.0 / 30
}
