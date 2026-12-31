import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The history at the keyboard, Spotlight style: a glass panel over the
/// current app. Type to search, ↑↓ to choose, ↩︎ pastes the dictation where
/// the cursor was, ⌘↩︎ copies it, ⌘⌫ deletes it, ⇧⌘⌫ clears everything, ⎋
/// closes. The panel never activates Blablabla, so the app in front keeps
/// its focus and the paste lands in it.
final class HistoryPicker {
    static let shared = HistoryPicker()

    private let model = PickerModel()
    private var panel: PickerPanel?
    private var monitor: Any?

    private static let size = NSSize(width: 640, height: 430)

    var isShown: Bool { panel?.isVisible == true }

    func toggle() { isShown ? close() : show() }

    func show() {
        model.previewing = false
        model.load()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2,
                                         y: frame.maxY - frame.height * 0.2 - Self.size.height))
        }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        model.shown += 1 // focuses the search field
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0.1 : 0.18
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            panel.animator().alphaValue = 1
        }
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.handle(event) == true }
                return handled ? nil : event
            }
        }
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard let panel, panel.isVisible else { return }
        closing += 1
        let closing = closing
        Task {
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 0
            }
            // Unless it was opened again meanwhile.
            if closing == self.closing, monitor == nil {
                panel.orderOut(nil)
                model.unload()
            }
        }
    }

    private var closing = 0

    private func makePanel() -> PickerPanel {
        let panel = PickerPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false)
        panel.level = .modalPanel
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        // Dark glass and white text in light mode too, as the dictation pill.
        panel.appearance = NSAppearance(named: .darkAqua)

        model.paste = { [weak self] entry in self?.paste(entry) }
        model.copy = { [weak self] entry in self?.copy(entry) }
        let host = NSHostingView(rootView: PickerView(model: model))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: Self.size)

        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: Self.size))
        glass.cornerRadius = 26
        glass.tintColor = Overlay.tint
        glass.contentView = host
        panel.contentView = glass

        // A click in another app closes it, like Spotlight.
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        return panel
    }

    /// The keys the panel answers; anything else goes to the search field.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // Let the input method handle its own candidate window.
        if (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        switch Int(event.keyCode) {
        case kVK_Delete where model.previewing && flags.contains(.command):
            return true
        case kVK_Space where flags.isEmpty:
            guard model.canPreviewWithSpace else { return false }
            if !event.isARepeat { model.togglePreview() }
        case _ where flags == .command && event.charactersIgnoringModifiers?.lowercased() == "y":
            if !event.isARepeat { model.togglePreview() }
        case kVK_Escape where model.previewing:
            model.previewing = false
        case kVK_Escape:
            if model.confirmingClear { model.confirmingClear = false }
            else if !model.query.isEmpty { model.query = "" }
            else { close() }
        case kVK_DownArrow: model.move(1)
        case kVK_UpArrow: model.move(-1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if model.confirmingClear {
                if flags.isEmpty { model.clear() }
            } else if let entry = model.selected {
                flags == .command ? copy(entry) : paste(entry)
            }
        case kVK_Delete where flags == .command:
            if let entry = model.selected { model.delete(entry) }
        case kVK_Delete where flags == [.command, .shift]:
            if !model.entries.isEmpty { model.confirmingClear = true }
        case kVK_ANSI_W where flags == .command, kVK_ANSI_Q where flags == .command:
            close()
        default:
            return false
        }
        return true
    }

    /// Back to the app underneath, then paste there.
    private func paste(_ entry: History.Entry) {
        close()
        Task {
            try? await Task.sleep(for: .milliseconds(120)) // its window takes the focus back
            if Inserter.insert(entry.text) == .leftOnClipboard {
                Overlay.notice(String(localized: "Text copied: paste it with ⌘V."))
            }
        }
    }

    private func copy(_ entry: History.Entry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
        close()
        Overlay.notice(String(localized: "Dictation copied."), symbol: "doc.on.doc", for: .seconds(2))
    }
}

/// A borderless panel can't take the keyboard unless it says so.
private final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@Observable
final class PickerModel {
    var entries: [History.Entry] = [] {
        didSet {
            summary = makeSummary()
            filter()
        }
    }
    var query = "" { didSet { filter() } }
    var selection: Date?

    func editSearch(_ text: String) {
        confirmingClear = false
        query = text
    }

    var confirmingClear = false
    /// Bumped each time the panel opens, to focus the search field.
    var shown = 0
    var previewing = false

    // Space still separates words in the search field. ⌘Y works with a filter.
    var canPreviewWithSpace: Bool {
        previewing || (query.isEmpty && !confirmingClear && selected != nil)
    }

    func togglePreview() {
        guard !confirmingClear, selected != nil else { return }
        previewing.toggle()
    }

    @ObservationIgnored var paste: ((History.Entry) -> Void)?
    @ObservationIgnored var copy: ((History.Entry) -> Void)?

    // Arrow keys and redraws only read the results of the last search.
    private(set) var results: [History.Entry] = []
    private(set) var summary = ""

    private func filter() {
        results = query.isEmpty ? entries : entries.filter {
            $0.text.localizedStandardContains(query) || ($0.app?.localizedStandardContains(query) ?? false)
        }
        selection = results.first?.id
    }

    var selected: History.Entry? { results.first { $0.id == selection } }

    /// "128 dictations · 4,210 words · about 1h 20m saved", against typing
    /// at 40 words a minute (dictations before 1.2 count no time saved).
    private func makeSummary() -> String {
        guard !entries.isEmpty else { return "" }
        var done = 0, words = 0, saved = 0.0
        for entry in entries where entry.cancelled != true {
            let count = entry.words
            done += 1
            words += count
            if let seconds = entry.seconds { saved += max(0, Double(count) / 40 * 60 - seconds) }
        }
        var parts = [String(localized: "\(done) dictations"), String(localized: "\(words) words")]
        if saved >= 60 {
            let duration = Duration.seconds(saved).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
            // Two keys: some languages agree "saved" with the amount of time.
            parts.append(saved >= 120 ? String(localized: "about \(duration) saved")
                : String(localized: "saved.oneMinute", defaultValue: "about \(duration) saved"))
        }
        return parts.joined(separator: " · ")
    }

    func load() {
        confirmingClear = false
        query = ""
        entries = History.all()
    }

    func unload() {
        confirmingClear = false
        entries = []
        query = ""
    }

    func hover(_ id: Date) {
        guard selection != id else { return }
        confirmingClear = false
        selection = id
    }

    func move(_ step: Int) {
        confirmingClear = false
        let results = results
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == selection } ?? -step
        selection = results[min(max(index + step, 0), results.count - 1)].id
    }

    func delete(_ entry: History.Entry) {
        confirmingClear = false
        let results = results
        let index = results.firstIndex(of: entry) ?? 0
        History.delete(entry)
        entries.removeAll { $0 == entry }
        let left = self.results
        selection = left.isEmpty ? nil : left[min(index, left.count - 1)].id
    }

    func clear() {
        History.clear()
        unload()
    }
}

private struct PickerView: View {
    @Bindable var model: PickerModel
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search dictations", text: Binding(get: { model.query }, set: model.editSearch))
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($searching)
                if !model.entries.isEmpty {
                    Text(model.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                let label = model.previewing ? String(localized: "Close") : String(localized: "Preview")
                Button(label, systemImage: model.previewing ? "xmark.circle" : "eye") {
                    model.togglePreview()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .disabled(model.selection == nil || model.confirmingClear)
                .help(Text(verbatim: label + (model.canPreviewWithSpace ? " (" + String(localized: "Space") + ", ⌘Y)" : " (⌘Y)")))
                // A borderless panel: no title bar to carry it.
                if Build.isDev { DevBadge() }
            }
            .padding(.horizontal, 20)
            .frame(height: 58)

            Divider().opacity(0.6)

            if model.previewing, let entry = model.selected {
                ScrollView {
                    Text(verbatim: entry.text)
                        .font(.system(size: 16))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
                .id(entry.id)
            } else if model.results.isEmpty {
                ContentUnavailableView(
                    model.entries.isEmpty ? LocalizedStringKey("No Dictations") : LocalizedStringKey("No Results"),
                    systemImage: model.entries.isEmpty ? "ellipsis.bubble" : "magnifyingglass",
                    description: Text(model.entries.isEmpty ? LocalizedStringKey("Your dictations will appear here.")
                                                            : LocalizedStringKey("Try another word.")))
                    .frame(maxHeight: .infinity)
            } else {
                list
            }

            Divider().opacity(0.6)
            footer
                .font(.system(size: 12))
                .padding(.horizontal, 18)
                .frame(height: 38)
        }
        .onChange(of: model.query) { model.previewing = false }
        .onChange(of: model.shown, initial: true) { searching = true }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.results) { entry in
                        PickerRow(entry: entry, selected: entry.id == model.selection) { model.delete(entry) }
                            .id(entry.id)
                            .onTapGesture { model.paste?(entry) }
                            .onHover { if $0 { model.hover(entry.id) } }
                            .contextMenu {
                                Button("Paste") { model.paste?(entry) }
                                Button("Copy") { model.copy?(entry) }
                                Button("Delete", role: .destructive) { model.delete(entry) }
                            }
                    }
                }
                .padding(8)
            }
            .scrollIndicators(.never)
            .onChange(of: model.selection, initial: true) { _, id in
                guard let id else { return }
                withAnimation(.snappy(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if model.confirmingClear {
            HStack {
                Label("Clear the \(model.entries.count) dictations from this Mac?", systemImage: "trash")
                    .foregroundStyle(.red)
                Spacer()
                Button { model.clear() } label: { Hint(key: "↩︎", label: "clear") }
                    .buttonStyle(.plain)
                Button { model.confirmingClear = false } label: { Hint(key: "⎋", label: "cancel") }
                    .buttonStyle(.plain)
            }
        } else {
            HStack(spacing: 14) {
                Hint(key: "↩︎", label: "paste")
                Hint(key: "⌘↩︎", label: "copy")
                if !model.previewing { Hint(key: "⌘⌫", label: "delete") }
                Spacer()
                if model.previewing {
                    Hint(key: "↑↓", label: "Preview")
                } else {
                    Button { if !model.entries.isEmpty { model.confirmingClear = true } } label: {
                        Hint(key: "⇧⌘⌫", label: "clear all")
                    }
                    .buttonStyle(.plain)
                    .help("Clear all dictations from this Mac")
                }
                Hint(key: "⎋", label: "close")
            }
        }
    }
}

private struct Hint: View {
    let key: String
    let label: LocalizedStringKey

    var body: some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.quaternary, in: .rect(cornerRadius: 4))
            Text(label)
        }
        .foregroundStyle(.secondary)
    }
}

private struct PickerRow: View {
    let entry: History.Entry
    let selected: Bool
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let icon = AppIcons.icon(for: entry.bundle) {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.text)
                    .font(.system(size: 14))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text(entry.date, format: .relative(presentation: .named))
                    if let app = entry.app { Text(verbatim: "· \(app)") }
                    if entry.cancelled == true {
                        Label("Cancelled", systemImage: "escape").foregroundStyle(.orange)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            // On the row under the pointer or the keyboard selection: delete with the mouse too.
            Button("Delete", systemImage: "trash", action: delete)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Delete this dictation (⌘⌫)")
                .opacity(selected ? 1 : 0)
                .disabled(!selected)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.47, green: 0.49, blue: 0.93).opacity(selected ? 0.28 : 0))
        }
        .contentShape(.rect(cornerRadius: 14))
        .animation(.snappy(duration: 0.12), value: selected)
    }
}
