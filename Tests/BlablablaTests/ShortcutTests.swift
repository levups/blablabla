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
