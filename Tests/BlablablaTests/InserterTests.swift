import Testing
@testable import Blablabla

/// The space added before dictated text, from the character before the caret.
struct InserterTests {
    @Test(arguments: ["a", "Z", "é", "7", ".", ",", "!", "?", ":", ")", "»"] as [Character])
    func addsASpaceAfterAWordOrPunctuation(previous: Character) {
        #expect(Inserter.needsSpace(after: previous))
    }

    @Test(arguments: [" ", "\n", "\t", "(", "[", "«", "\"", "'", "’", "/", "-", "@", "#"] as [Character])
    func noSpaceAfterASpaceOrAnOpening(previous: Character) {
        #expect(!Inserter.needsSpace(after: previous))
    }

    @Test func noSpaceAtTheStartOfAField() {
        #expect(!Inserter.needsSpace(after: nil))
    }
}
