import AppKit
import AVFoundation
import SwiftUI

/// First-launch window: explains the two permissions Blablabla needs, shows
/// whether each is granted, and opens the right System Settings pane. It
/// polls while open, so granting a permission updates it live. An optional
/// third one, Music and Spotify, comes along when one of them is open.
final class Onboarding {
    static let shared = Onboarding()

    /// Called once the microphone is authorized (to warm up the engine).
    var onMicrophoneGranted: (() -> Void)?
    /// Called once the window is closed (to ask what it didn't).
    var onClosed: (() -> Void)?

    private let model = PermissionsModel()
    private var window: NSWindow?
    private var polling: Task<Void, Never>?
    /// The permissions granted at the last check, to notice one being granted.
    private var seenGranted: (Bool, Bool)?

    static var needed: Bool { !PermissionsModel.micGranted || !Inserter.trusted(prompt: false) }

    var isShown: Bool { window?.isVisible == true }

    func show() {
        if window == nil {
            // macOS can only ask about a running player; decided once, so the
            // window keeps its size. Otherwise asked when a player opens.
            model.showsMusic = Preferences.pauseMusic && !AppleEventPlayer.runningPlayers().isEmpty
        }
        model.refresh()
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            let view = OnboardingView(model: model, speech: .shared, retry: { [weak self] in self?.onMicrophoneGranted?() }) {
                [weak self] in self?.close()
            }
            // Sized to the content: the texts wrap at the fixed width, the
            // height follows.
            let fitted = NSHostingController(rootView: view)
                .sizeThatFits(in: NSSize(width: OnboardingView.width, height: 2000))
            let size = NSSize(width: OnboardingView.width, height: max(380, ceil(fitted.height)))
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            host.frame.size = size
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.contentView = host
            window.contentView = glass
            window.setContentSize(size)
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
            window.markDev()
            window.center()
            self.window = window
            // Back from System Settings: check again right away.
            NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            // Once it is gone (the next turn: it is still visible while closing).
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [weak self] _ in
                DispatchQueue.main.async { self?.onClosed?() }
            }
        }
        // While setting up, the Dock icon (and ⌘Tab) brings the window back from System Settings.
        bringToFront()
        startPolling()
    }

    private func bringToFront() {
        if let window { Front.show(window) }
    }

    private func close() {
        window?.close()
    }

    private func check() {
        model.refresh()
        // A permission just granted, in the system prompt or in System Settings: back to the
        // window, which shows what is left to do.
        let granted = (model.mic == .granted, model.accessibility == .granted)
        if let seen = seenGranted, (granted.0 && !seen.0) || (granted.1 && !seen.1) { bringToFront() }
        seenGranted = granted
        // The model loads once the microphone is allowed; a failed load is
        // retried only from its own button.
        if model.mic == .granted, case .unknown = SpeechModel.shared.state { onMicrophoneGranted?() }
    }

    private func startPolling() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled, let self, self.window?.isVisible == true {
                self.check()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

@Observable
final class PermissionsModel {
    enum Status { case granted, notAsked, denied }

    var mic = Status.notAsked
    var accessibility = Status.notAsked

    static var micGranted: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// Offered in the welcome window, applied by its last button.
    var openAtLogin = true

    var ready: Bool { mic == .granted && accessibility == .granted }

    func refresh() {
        mic = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        accessibility = Inserter.trusted(prompt: false) ? .granted : .denied
        if showsMusic {
            Task {
                // A player that quit can't tell: its last status stays.
                if let status = Self.music(await AppleEventPlayer.permissions()) { music = status }
            }
        }
    }

    /// Music and Spotify (Automation): optional, not part of `ready`.
    var showsMusic = false
    var music = Status.notAsked

    /// The status of the running players together: one refused, one never
    /// asked, or all allowed; nil when none is running.
    nonisolated static func music(_ permissions: [OSStatus]) -> Status? {
        if permissions.contains(OSStatus(errAEEventNotPermitted)) { return .denied }
        if permissions.contains(OSStatus(errAEEventWouldRequireUserConsent)) { return .notAsked }
        return permissions.contains(noErr) ? .granted : nil
    }

    func askMusic() {
        if music == .denied { return open("Privacy_Automation") }
        Task {
            await AppleEventPlayer.ask(AppleEventPlayer.runningPlayers())
            refresh()
        }
    }

    func askMicrophone() {
        if mic == .notAsked {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refresh()
            }
        } else {
            open("Privacy_Microphone")
        }
    }

    func askAccessibility() {
        // The prompt adds Blablabla to the list (switched off) so the user
        // only has to flip it; then show the pane.
        _ = Inserter.trusted(prompt: true)
        open("Privacy_Accessibility")
    }

    private func open(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct OnboardingView: View {
    @Bindable var model: PermissionsModel
    let speech: SpeechModel
    let retry: () -> Void
    let done: () -> Void

    private var allSet: Bool { model.ready && speech.isReady }

    static let width: CGFloat = 480

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 72, height: 72)
                Text("Welcome to Blablabla")
                    .font(.system(size: 22, weight: .semibold))
                Text("Dictate anywhere, the transcription stays on your Mac.\nTwo permissions, and you're ready.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                PermissionRow(
                    symbol: "mic.fill", title: "Microphone",
                    detail: "To hear your voice, only during a dictation.",
                    status: model.mic,
                    action: model.mic == .notAsked ? "Allow" : "Open System Settings",
                    perform: model.askMicrophone)
                PermissionRow(
                    symbol: "accessibility", title: "Accessibility",
                    detail: "To paste the text into the app you're writing in. Turn on Blablabla in the list.",
                    status: model.accessibility,
                    action: "Open System Settings",
                    perform: model.askAccessibility)
                ModelRow(speech: speech, micGranted: model.mic == .granted, retry: retry)
                if model.showsMusic {
                    PermissionRow(
                        symbol: "music.note", title: "Music and Spotify",
                        detail: "Optional: to pause them while you dictate, then play them again.",
                        status: model.music,
                        action: model.music == .denied ? "Open System Settings" : "Allow",
                        perform: model.askMusic)
                }
            }

            Spacer(minLength: 0)

            // Same height in both states, so the window never jumps.
            VStack(spacing: 12) {
                Text("\(Shortcut.current.label) to dictate · ↩︎ inserts · ⎋ cancels")
                    .font(.system(size: 13, weight: .medium))
                    .opacity(allSet ? 1 : 0)
                Toggle("Open Blablabla at login", isOn: $model.openAtLogin)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                if allSet {
                    Button("Let's Go") {
                        if model.openAtLogin { LoginItem.set(true) }
                        done()
                    }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Later", action: done)
                        .buttonStyle(.glass)
                        .controlSize(.large)
                }
            }
        }
        .padding(.horizontal, 30)
        .padding(.top, 40)
        .padding(.bottom, 28)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.smooth, value: allSet)
    }
}

private struct PermissionRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let status: PermissionsModel.Status
    let action: LocalizedStringKey
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Waveform.gradient)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if status == .granted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Button(action, action: perform)
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .animation(.smooth, value: status)
    }
}

/// The on-device speech model: macOS downloads it the first time, which can
/// take a minute.
private struct ModelRow: View {
    let speech: SpeechModel
    let micGranted: Bool
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Waveform.gradient)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text("Dictation Model").font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private var detail: String {
        switch speech.state {
        case .unknown: micGranted ? String(localized: "Preparing…")
            : String(localized: "Gets ready as soon as the microphone is allowed.")
        case .preparing: String(localized: "Loading the macOS model, on this Mac.")
        case .downloading:
            String(localized: "macOS is downloading the model (\(Language.name(Language.current))), just once.")
        case .ready: String(localized: "Ready: everything happens on this Mac.")
        case .failed: String(localized: "Can't download it right now. Check the connection.")
        }
    }

    @ViewBuilder private var trailing: some View {
        switch speech.state {
        case .ready:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .downloading(let progress):
            // Progress is not observable: read it a few times a second.
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                ProgressView(value: progress.fractionCompleted)
                    .frame(width: 70)
            }
        case .failed:
            Button("Try Again", action: retry)
                .buttonStyle(.glass)
                .controlSize(.small)
        case .unknown, .preparing:
            if micGranted { ProgressView().controlSize(.small) }
        }
    }
}
