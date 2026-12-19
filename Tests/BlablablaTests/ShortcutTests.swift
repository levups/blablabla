import AppKit
import Carbon.HIToolbox
import Testing
@testable import Blablabla

/// Recording a shortcut, including one another app takes before it arrives.
struct ShortcutTests {
    private func key(_ code: Int, _ flags: NSEvent.ModifierFlags, _ characters: String) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: UInt16(code))!
    }

    @Test func controlSpaceIsAShortcut() throws {
        let shortcut = try Shortcut.from(key(kVK_Space, .control, " ")).get()
        #expect(shortcut.code == UInt32(kVK_Space))
        #expect(shortcut.modifiers == UInt32(controlKey))
        #expect(shortcut.label == "⌃" + String(localized: "Space"))
    }

    @Test func spaceAloneNeedsAModifier() {
        #expect(throws: Shortcut.Problem.needsModifier) { try Shortcut.from(key(kVK_Space, [], " ")).get() }
    }

    // MARK: New defaults (⌃⇧Space dictates, ⌃⌥⇧Space opens the history)

    private func defaults(dictation: Shortcut? = nil, history: Shortcut? = nil, historyOff: Bool = false) throws
        -> UserDefaults {
        let defaults = try #require(UserDefaults(suiteName: "ShortcutTests-\(UUID())"))
        if let dictation { defaults.set(try JSONEncoder().encode(dictation), forKey: "shortcut") }
        if let history { defaults.set(try JSONEncoder().encode(history), forKey: "historyShortcut") }
        if historyOff { defaults.set(true, forKey: "historyShortcutOff") }
        return defaults
    }

    private func stored(_ defaults: UserDefaults, _ name: String) -> Hotkeys.Key? {
        defaults.data(forKey: name).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }?.key
    }

    private let custom = Shortcut(code: UInt32(kVK_F5), modifiers: 0, label: "F5")

    @Test func theDefaultsSitOnSpace() {
        #expect(Shortcut.standard.key == .init(code: UInt32(kVK_Space), modifiers: UInt32(controlKey | shiftKey)))
        #expect(Shortcut.standardHistory.key
            == .init(code: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey | shiftKey)))
        #expect(Shortcut.standardHistory.key == Shortcut.earlierStandard.key)
    }

    @Test func nothingStoredMovesToTheNewDefaults() throws {
        let defaults = try defaults()
        Shortcut.adoptNewDefaults(defaults)
        #expect(stored(defaults, "shortcut") == nil)
        #expect(stored(defaults, "historyShortcut") == nil)
        #expect(defaults.object(forKey: "historyShortcutOff") == nil) // not a trace of an earlier version
    }

    @Test func storedEarlierDefaultsCountAsDefaults() throws {
        // "Default" stores the shortcut too: the same keys mean the default.
        let defaults = try defaults(dictation: .earlierStandard, history: .earlierStandardHistory)
        Shortcut.adoptNewDefaults(defaults)
        #expect(stored(defaults, "shortcut") == nil)
        #expect(stored(defaults, "historyShortcut") == nil)
    }

    @Test func chosenShortcutsStay() throws {
        let history = Shortcut(code: UInt32(kVK_ANSI_J), modifiers: UInt32(cmdKey | shiftKey), label: "⇧⌘J")
        let defaults = try defaults(dictation: custom, history: history)
        Shortcut.adoptNewDefaults(defaults)
        #expect(stored(defaults, "shortcut") == custom.key)
        #expect(stored(defaults, "historyShortcut") == history.key)
    }

    @Test func aChosenDictationKeepsItsKeysAndTheHistoryMoves() throws {
        let defaults = try defaults(dictation: custom)
        Shortcut.adoptNewDefaults(defaults)
        #expect(stored(defaults, "shortcut") == custom.key)
        #expect(stored(defaults, "historyShortcut") == nil) // ⌃⌥⇧Space, free since the dictation is on F5
    }

    @Test func aDictationAlreadyOnTheNewDefaultStays() throws {
        let defaults = try defaults(dictation: .standard)
        Shortcut.adoptNewDefaults(defaults)
        #expect(stored(defaults, "shortcut") == Shortcut.standard.key)
        #expect(stored(defaults, "historyShortcut") == nil)
    }

    @Test func aHistoryOnTheNewDictationDefaultKeepsItAndTheDictationStays() throws {
        // ⌃⇧Space already opens their history: the dictation keeps ⌃⌥⇧Space.
        let defaults = try defaults(history: .standard)
        Shortcut.adoptNewDefaults(defaults)
        #expect(stored(defaults, "shortcut") == Shortcut.earlierStandard.key)
        #expect(stored(defaults, "historyShortcut") == Shortcut.standard.key)
    }

    @Test func aHistoryTurnedOffStaysOff() throws {
        let defaults = try defaults(history: .standard, historyOff: true)
        Shortcut.adoptNewDefaults(defaults)
        #expect(defaults.bool(forKey: "historyShortcutOff"))
        #expect(stored(defaults, "shortcut") == nil) // the history is off: ⌃⇧Space is free
    }

    @Test func doneOnlyOnce() throws {
        let defaults = try defaults()
        Shortcut.adoptNewDefaults(defaults)
        // Chosen after the move: ⌃⌥⇧Space is now a choice, not the earlier default.
        defaults.set(try JSONEncoder().encode(Shortcut.earlierStandard), forKey: "shortcut")
        defaults.set(try JSONEncoder().encode(custom), forKey: "historyShortcut")
        Shortcut.adoptNewDefaults(defaults)
        #expect(stored(defaults, "shortcut") == Shortcut.earlierStandard.key)
        #expect(stored(defaults, "historyShortcut") == custom.key)
    }

    @Test func aKeyThatArrivesIsNotSwallowed() {
        // It usually arrives before the poll sees it down…
        #expect(SwallowedKeys.verdict(seenDown: 10, reached: 9.99, now: 10.02) == .reached)
        // …or just after.
        #expect(SwallowedKeys.verdict(seenDown: 10, reached: 10.01, now: 10.02) == .reached)
    }

    @Test func aKeyThatNeverArrivesIsSwallowedAfterTheGrace() {
        #expect(SwallowedKeys.verdict(seenDown: 10, reached: nil, now: 10.1) == .wait)
        #expect(SwallowedKeys.verdict(seenDown: 10, reached: nil, now: 10 + SwallowedKeys.grace) == .swallowed)
    }

    @Test func anOldPressOfTheSameKeyDoesNotCount() {
        #expect(SwallowedKeys.verdict(seenDown: 10, reached: 5, now: 10.1) == .wait)
        #expect(SwallowedKeys.verdict(seenDown: 10, reached: 5, now: 11) == .swallowed)
    }
}
