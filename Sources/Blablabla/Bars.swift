import SwiftUI

/// Periwinkle, lavender, dusty rose: the app icon's hues, softened.
enum Palette {
    static let colors = [Color(red: 0.47, green: 0.49, blue: 0.93), Color(red: 0.62, green: 0.53, blue: 0.90),
                         Color(red: 0.86, green: 0.58, blue: 0.78)]

    static let gradient = LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
}

/// The motion of the pill's bars: each bar is a damped spring pulled
/// towards the voice, the centre ones furthest, so the row bounces in place
/// like something alive rather than tracing a graph. Silence leaves a slow
/// breath; a pause lays the bars flat; Reduce Motion fades the heights
/// without any bounce.
///
/// Advanced once per frame with the frame's own time, and solved exactly
/// for whatever time has passed, so it moves the same at 30, 60 or 120 Hz.
final class VoiceBars {
    static let count = 9

    /// The spring of the first mock-up, `v = (v + (target - h) * 0.35) * 0.62;
    /// h += v` at 60 Hz, as a continuous spring with the same motion: its
    /// bounce dies away at 14.3 s⁻¹ and turns at 28.3 rad/s (4.5 Hz), so it
    /// overshoots by about a fifth and settles within a quarter of a second.
    static let decay = 14.34
    static let angularFrequency = 28.28

    /// What one frame draws.
    struct Frame {
        /// Each bar's height, 0 (a dot) to 1 (as tall as the pill allows), a
        /// little beyond while bouncing.
        var heights: [Double]
        /// How loud the voice is, quick to rise and slow to fall (0…1).
        var glow: Double
        /// 0 listening, 1 paused (eased in between).
        var rest: Double
        /// 0 bare, 1 behind the pill's buttons (eased in between).
        var veil: Double
    }

    /// Reduce Motion: heights fade, nothing bounces or breathes.
    let reduced: Bool
    /// The pill is going away: the bars sink while it fades.
    var closing = false

    private(set) var heights = [Double](repeating: 0, count: VoiceBars.count)
    private var velocities = [Double](repeating: 0, count: VoiceBars.count)
    private(set) var glow = 0.0
    private var rest = 0.0
    private var veil = 0.0
    private var start: Double?
    private var last: Double?

    init(reduced: Bool = false) { self.reduced = reduced }

    /// The centre bar moves fully, the outermost ones at 40 %.
    static func reach(_ i: Int) -> Double {
        let middle = Double(count - 1) / 2
        return 1 - abs(Double(i) - middle) / middle * 0.6
    }

    /// How far a voice level (0…1) moves the bars: room noise hardly, normal
    /// speech (about 0.5) most of the way, a raised voice all the way.
    static func strength(_ voice: Double) -> Double {
        pow(min(1, max(0, (voice - 0.1) / 0.6)), 0.8)
    }

    /// Where bar `i` is pulled at `t` seconds since the pill opened.
    func target(_ i: Int, at t: Double, voice: Double, paused: Bool) -> Double {
        if paused || closing { return 0 }
        let distance = abs(Double(i) - Double(Self.count - 1) / 2)
        let voice = Self.strength(voice)
        if reduced { return max(0.06, voice * Self.reach(i) * 0.875) }
        // Silence: a slow breath, rising from the centre outwards.
        let breath = 0.04 + 0.07 * (0.5 + 0.5 * sin(2 * .pi * t / 3.2 - distance * 0.9))
        // Each bar answers the voice a little differently, so the row never
        // moves as one block.
        let wobble = 0.75 + 0.25 * sin(t * 11 + Double(i) * 1.9)
        // On opening, one wave runs out from the centre: the pill wakes up.
        let wake = t - 0.12 - distance * 0.045
        let hello = wake > 0 && wake < 0.4 ? 0.42 * Self.reach(i) * pow(sin(.pi * wake / 0.4), 2) : 0
        return max(breath + hello, voice * Self.reach(i) * wobble)
    }

    /// Moves everything on to `time` (seconds, any origin) given the voice
    /// level (0…1) then. An earlier or equal time changes nothing; a long
    /// gap counts as a tenth of a second.
    func advance(to time: Double, voice: Double, paused: Bool, veiled: Bool = false) -> Frame {
        let start = self.start ?? time
        self.start = start
        let dt = min(0.1, time - (last ?? time))
        last = max(last ?? time, time)
        let t = time - start
        if dt > 0 {
            for i in 0..<Self.count {
                let target = target(i, at: t, voice: voice, paused: paused)
                if reduced {
                    heights[i] += (target - heights[i]) * Self.ease(dt, 0.12)
                    velocities[i] = 0
                } else {
                    (heights[i], velocities[i]) = Self.spring(heights[i] - target, velocities[i], dt)
                    heights[i] += target
                }
            }
            let loud = paused || closing ? 0 : Self.strength(voice)
            glow += (loud - glow) * Self.ease(dt, loud > glow ? 0.05 : paused ? 0.15 : 0.35)
            rest += ((paused ? 1 : 0) - rest) * Self.ease(dt, 0.15)
            veil += ((veiled ? 1 : 0) - veil) * Self.ease(dt, 0.1)
        }
        return Frame(heights: heights, glow: glow, rest: rest, veil: veil)
    }

    /// The share of the way an exponential ease with time constant `tau`
    /// covers in `dt`.
    static func ease(_ dt: Double, _ tau: Double) -> Double { 1 - exp(-dt / tau) }

    /// The exact motion of an underdamped spring over `dt`, from `offset`
    /// (away from its target) and `velocity`.
    static func spring(_ offset: Double, _ velocity: Double, _ dt: Double) -> (offset: Double, velocity: Double) {
        let (a, w) = (decay, angularFrequency)
        let fade = exp(-a * dt), c = cos(w * dt), s = sin(w * dt)
        let b = (velocity + a * offset) / w
        return (fade * (offset * c + b * s), fade * (velocity * c - (w * offset + a * b) * s))
    }
}

/// The pill's inside: a few soft bars bouncing in place with the voice, a
/// thin glow and a faint light under them; the wide glow is around the pill
/// (see `Aura`). Drawn once per frame (120 Hz on ProMotion, 30 fps in Low
/// Power Mode or under Reduce Motion), in one Metal pass.
struct LivingBars: View {
    let live: LiveText
    let bars: VoiceBars
    /// The pill's buttons are showing over the bars.
    let veiled: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: Motion.barsInterval)) { timeline in
            let now = timeline.date
            let frame = bars.advance(to: now.timeIntervalSinceReferenceDate, voice: Self.voice(live.levels, at: now),
                                     paused: live.paused, veiled: veiled)
            Canvas { context, size in Self.draw(in: &context, size: size, frame: frame) }
        }
        // One GPU pass for the light, the glow's blur and the bars.
        .drawingGroup()
    }

    /// The voice level at `date`: the levels played out at 40 Hz, joined
    /// smoothly from one to the next.
    static func voice(_ levels: Levels, at date: Date) -> Double {
        let (history, slide) = levels.frame(at: date)
        let (previous, latest) = (Double(history[history.count - 2]), Double(history[history.count - 1]))
        return previous + (latest - previous) * slide
    }

    static let barWidth: CGFloat = 9
    static let barStep: CGFloat = 19

    static func draw(in context: inout GraphicsContext, size: CGSize, frame: VoiceBars.Frame) {
        let bounds = CGRect(origin: .zero, size: size)
        context.clip(to: Path(roundedRect: bounds, cornerRadius: size.height / 2, style: .continuous))
        // Listening and in front: 1; paused or behind the buttons, dimmer.
        let vivid = (1 - frame.rest) * (1 - 0.65 * frame.veil)
        let count = frame.heights.count
        let w = barWidth, span = barStep * CGFloat(count - 1) + w
        let left = (size.width - span) / 2, middle = size.height / 2
        let tallest = (size.height - 16) * (1 - 0.4 * frame.veil)

        var bars = Path()
        var shapes: [CGRect] = []
        for (i, level) in frame.heights.enumerated() {
            let height = w + CGFloat(min(1.1, max(0, level))) * (tallest - w)
            let shape = CGRect(x: left + CGFloat(i) * barStep, y: middle - height / 2, width: w, height: height)
            bars.addRoundedRect(in: shape, cornerSize: CGSize(width: w / 2, height: w / 2))
            shapes.append(shape)
        }
        let colours = GraphicsContext.Shading.linearGradient(
            Gradient(colors: Palette.colors), startPoint: CGPoint(x: left, y: 0), endPoint: CGPoint(x: left + span, y: 0))

        // Light, kept away from the pill's edge: tall bars come within a few
        // points of it, and light cut off by the glass looks harsh.
        if vivid > 0.01 {
            let glow = frame.glow
            // A faint lavender light right under the bars, swelling with the voice.
            var pool = context
            fadeTowardsRim(&pool, size: size, clear: 4 / size.height, solid: 0.35)
            pool.blendMode = .plusLighter
            pool.translateBy(x: size.width / 2, y: middle)
            pool.scaleBy(x: span / size.height * (1.0 + 0.45 * glow), y: 0.48 + 0.16 * glow)
            pool.fill(Path(ellipseIn: CGRect(x: -size.height, y: -size.height,
                                             width: 2 * size.height, height: 2 * size.height)),
                      with: .radialGradient(soft(Palette.colors[1], (0.26 + 0.46 * glow) * vivid),
                                            center: .zero, startRadius: 0, endRadius: size.height))
            // A thin glow: the bars themselves, blurred beneath, a little
            // wider and brighter when the voice is loud.
            var halo = context
            fadeTowardsRim(&halo, size: size, clear: 6 / size.height, solid: 0.3)
            halo.addFilter(.blur(radius: 3 + 3.5 * glow))
            halo.opacity = (0.35 + 0.35 * glow) * vivid
            halo.fill(bars, with: colours)
        }

        // Paused: a row of quiet grey dots.
        if frame.rest > 0.01 {
            var grey = context
            grey.opacity = frame.rest * 0.42 * (1 - 0.6 * frame.veil)
            grey.fill(bars, with: .color(.white))
        }
        guard vivid > 0.01 else { return }
        var lit = context
        lit.opacity = vivid
        lit.fill(bars, with: colours)
        // Depth: each bar a little darker towards its lower end.
        lit.fill(bars, with: .linearGradient(
            Gradient(colors: [.black.opacity(0), .black.opacity(0.22)]),
            startPoint: CGPoint(x: 0, y: middle), endPoint: CGPoint(x: 0, y: middle + tallest / 2)))
        // A gleam near the top of each bar, as on a polished bead.
        for shape in shapes {
            let gleam = CGRect(x: shape.minX + w * 0.2, y: shape.minY + w * 0.16,
                               width: w * 0.32, height: max(w * 0.36, shape.height * 0.42))
            lit.fill(Path(roundedRect: gleam, cornerRadius: gleam.width / 2), with: .linearGradient(
                Gradient(colors: [.white.opacity(0.6), .white.opacity(0)]),
                startPoint: CGPoint(x: 0, y: gleam.minY), endPoint: CGPoint(x: 0, y: gleam.maxY)))
        }
    }

    /// Masks what `context` draws next so it fades out towards the top and
    /// bottom edges: invisible up to `clear` from either edge, whole from
    /// `solid` (both as a share of the height).
    private static func fadeTowardsRim(_ context: inout GraphicsContext, size: CGSize, clear: Double, solid: Double) {
        // An S-shaped ramp at either end, so the fade has no visible line.
        let ramp = [(0.0, 0.0), (0.25, 0.12), (0.5, 0.5), (0.75, 0.88), (1.0, 1.0)]
        let top = ramp.map { Gradient.Stop(color: .white.opacity($0.1), location: clear + (solid - clear) * $0.0) }
        let bottom = ramp.reversed().map {
            Gradient.Stop(color: .white.opacity($0.1), location: 1 - clear - (solid - clear) * $0.0)
        }
        context.clipToLayer { mask in
            mask.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(stops: top + bottom), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
    }

    /// A pool of `color` at `opacity` fading out softly, almost like a
    /// Gaussian, so it has no visible edge.
    private static func soft(_ color: Color, _ opacity: Double) -> Gradient {
        Gradient(stops: [.init(color: color.opacity(opacity), location: 0),
                         .init(color: color.opacity(opacity * 0.6), location: 0.3),
                         .init(color: color.opacity(opacity * 0.22), location: 0.6),
                         .init(color: color.opacity(0), location: 1)])
    }
}
