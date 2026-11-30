import AppKit
import AVFoundation
import SwiftUI

/// First-launch window: explains the two permissions Blablabla needs, shows
/// whether each is granted, and opens the right System Settings pane. It
/// polls while open, so granting a permission updates it live.
final class Onboarding {
    static let shared = Onboarding()

    /// Called once the microphone is authorized (to warm up the engine).
    var onMicrophoneGranted: (() -> Void)?

    private let model = PermissionsModel()
    private var window: NSWindow?
    private var polling: Task<Void, Never>?

    static var needed: Bool { !PermissionsModel.micGranted || !Inserter.trusted(prompt: false) }

    func show() {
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
            let view = OnboardingView(model: model) { [weak self] in self?.close() }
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
            window.center()
            self.window = window
            // Back from System Settings: check again right away.
            NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        startPolling()
    }

    private func close() {
        window?.close()
    }

    private func check() {
        model.refresh()
        if model.mic == .granted { onMicrophoneGranted?() } // idempotent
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

    var ready: Bool { mic == .granted && accessibility == .granted }

    func refresh() {
        mic = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        accessibility = Inserter.trusted(prompt: false) ? .granted : .denied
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
    let model: PermissionsModel
    let done: () -> Void

    static let width: CGFloat = 480

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 72, height: 72)
                Text("Bienvenue dans Blablabla")
                    .font(.system(size: 22, weight: .semibold))
                Text("Dicte n'importe où, la transcription reste sur ton Mac.\nDeux autorisations, et c'est parti.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                PermissionRow(
                    symbol: "mic.fill", title: "Micro",
                    detail: "Pour entendre ta voix, seulement pendant une dictée.",
                    status: model.mic,
                    action: model.mic == .notAsked ? "Autoriser" : "Ouvrir les Réglages",
                    perform: model.askMicrophone)
                PermissionRow(
                    symbol: "accessibility", title: "Accessibilité",
                    detail: "Pour coller le texte dans l'app où tu écris. Active Blablabla dans la liste.",
                    status: model.accessibility,
                    action: "Ouvrir les Réglages",
                    perform: model.askAccessibility)
            }

            Spacer(minLength: 0)

            // Same height in both states, so the window never jumps.
            VStack(spacing: 12) {
                Text("\(Shortcut.current.label) pour dicter · ↩︎ insère · ⎋ annule")
                    .font(.system(size: 13, weight: .medium))
                    .opacity(model.ready ? 1 : 0)
                if model.ready {
                    Button("C'est parti", action: done)
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Plus tard", action: done)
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
        .animation(.smooth, value: model.ready)
    }
}

private struct PermissionRow: View {
    let symbol: String
    let title: String
    let detail: String
    let status: PermissionsModel.Status
    let action: String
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
