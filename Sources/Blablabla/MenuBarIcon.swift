import AppKit

/// The menu bar icon: the app icon's speech bubble, filled, its three dots
/// cut out. While dictating the dots stretch into bars that bounce with the
/// voice, like the pill's; while the text is being finished they ripple, as
/// someone typing. A template image, so macOS colours it for the menu bar.
@MainActor
final class MenuBarIcon {
    enum Look: Equatable { case idle, listening, finishing }

    /// Bubble size in points: as tall as the other icons in the menu bar
    /// allow, the item no wider than the bubble plus macOS's own margins.
    static let size = NSSize(width: 18, height: 16)

    private let button: NSStatusBarButton
    private let voice: () -> LiveText?
    private var look = Look.idle
    private var timer: Timer?
    /// Each dot's height above a dot (0…1), and how fast it moves: the same
    /// springs as the pill's bars.
    private var heights = [0.0, 0.0, 0.0]
    private var velocities = [0.0, 0.0, 0.0]
    private var last: Double?
    private var start = 0.0

    init(button: NSStatusBarButton, voice: @escaping () -> LiveText?) {
        self.button = button
        self.voice = voice
        button.imagePosition = .imageOnly
        show(.idle)
    }

    func show(_ look: Look) {
        self.look = look
        start = Date.timeIntervalSinceReferenceDate
        last = nil
        if look == .idle {
            timer?.invalidate()
            timer = nil
            heights = [0, 0, 0]
            velocities = [0, 0, 0]
            draw()
        } else if timer == nil {
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            tick()
        }
    }

    private func tick() {
        let now = Date.timeIntervalSinceReferenceDate
        let dt = min(0.1, now - (last ?? now))
        last = now
        let t = now - start
        let live = voice()
        let level = live.map { $0.paused ? 0 : LivingBars.voice($0.levels, at: Date(timeIntervalSinceReferenceDate: now)) } ?? 0
        let reduced = Motion.reduced
        for i in 0..<3 {
            let target = Self.target(i, look: look, at: t, voice: level, reduced: reduced)
            if reduced {
                heights[i] += (target - heights[i]) * VoiceBars.ease(dt, 0.12)
                velocities[i] = 0
            } else {
                (heights[i], velocities[i]) = VoiceBars.spring(heights[i] - target, velocities[i], dt)
                heights[i] += target
            }
        }
        draw()
    }

    /// Where dot `i` is pulled, `t` seconds into `look`.
    static func target(_ i: Int, look: Look, at t: Double, voice: Double, reduced: Bool) -> Double {
        switch look {
        case .idle:
            return 0
        case .listening:
            // At this size, ordinary speech should already fill the bubble.
            let strength = min(1, VoiceBars.strength(voice) * 1.5)
            let reach = i == 1 ? 1.0 : 0.8
            if reduced { return strength * reach }
            // Silence: a slow breath; speech: each bar a little differently.
            let breath = 0.12 + 0.1 * (0.5 + 0.5 * sin(2 * .pi * t / 2.4 - Double(i) * 0.8))
            let wobble = 0.75 + 0.25 * sin(t * 11 + Double(i) * 1.9)
            return max(breath, strength * reach * wobble)
        case .finishing:
            if reduced { return 0 }
            // A ripple from left to right, as an ellipsis being typed.
            let phase = (t / 0.9 - Double(i) * 0.18).truncatingRemainder(dividingBy: 1)
            return phase > 0 && phase < 0.35 ? 0.55 * sin(.pi * phase / 0.35) : 0
        }
    }

    private func draw() {
        let image = Self.image(heights: heights)
        image.accessibilityDescription = Build.name
        button.image = image
    }

    /// The bubble with its dots (heights 0…1, a little beyond while bouncing)
    /// cut out. Always a template: a colour would vanish against some
    /// wallpapers showing through the menu bar.
    static func image(heights: [Double]) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            bubble(in: rect).fill()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            dots(in: rect, heights: heights).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// A rounded body over a tail at the bottom left, as in the app icon.
    static func bubble(in rect: NSRect) -> NSBezierPath {
        let body = NSRect(x: rect.minX + 0.5, y: rect.minY + 3.5, width: rect.width - 1, height: rect.height - 4)
        let path = NSBezierPath(roundedRect: body, xRadius: 5.5, yRadius: 5.5)
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: body.minX + 4, y: body.minY + 2))
        tail.line(to: NSPoint(x: body.minX + 3.2, y: rect.minY))
        tail.line(to: NSPoint(x: body.minX + 8.5, y: body.minY + 0.5))
        tail.close()
        path.append(tail)
        return path
    }

    /// Three dots in the middle of the bubble, each stretched into a bar by
    /// its height.
    static func dots(in rect: NSRect, heights: [Double]) -> NSBezierPath {
        let body = NSRect(x: rect.minX + 0.5, y: rect.minY + 3.5, width: rect.width - 1, height: rect.height - 4)
        let width: CGFloat = 2.6, step: CGFloat = 4.6
        let tallest = body.height - 2.5
        let path = NSBezierPath()
        for (i, h) in heights.enumerated() {
            let height = width + CGFloat(min(1.1, max(0, h))) * (tallest - width)
            let x = body.midX + CGFloat(i - 1) * step - width / 2
            let bar = NSRect(x: x, y: body.midY - height / 2, width: width, height: height)
            path.append(NSBezierPath(roundedRect: bar, xRadius: width / 2, yRadius: width / 2))
        }
        return path
    }
}
