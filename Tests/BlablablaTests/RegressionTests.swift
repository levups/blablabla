import AppKit
import Testing
@testable import Blablabla

struct RegressionTests {
    @Test func lostFocusCopiesWithoutPostingKeys() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let result = Inserter.insert("hello", board: board, canPaste: { false })
        #expect(result == .targetLost)
        #expect(board.string(forType: .string) == "hello")
    }

    @Test func overlappingPastesRestoreOriginal() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("original", forType: .string)
        Paste(text: "first", board: board).run(post: {})
        let second = Paste(text: "second", board: board)
        second.run(post: {})
        #expect(board.string(forType: .string) == "second")
        second.finish()
        #expect(board.string(forType: .string) == "original")
    }

    @Test func oldModelCannotFinishNewPreparation() {
        let model = SpeechModel()
        let old = model.generation
        model.reset()
        model.state = .preparing
        model.publish(.ready, for: old)
        model.publish(.failed("old"), for: old)
        guard case .preparing = model.state else {
            Issue.record("Stale model changed the new preparation")
            return
        }
        model.publish(.ready, for: model.generation)
        #expect(model.isReady)
    }

    @Test func shortHistoryIsBoundedAndMenuSkipsCancelledEntries() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        func row(_ text: String, cancelled: Bool = false) -> String {
            #"{"date":"2026-01-01T00:00:00Z","text":"\#(text)","cancelled":\#(cancelled)}"# + "\n"
        }
        let initial = row("oldest") + String(repeating: row("other"), count: History.limit - 1)
        try Data(initial.utf8).write(to: url)
        let index = History.Index(url: url)
        #expect(index.latest?.text == "other")
        index.append(Data(row("new").utf8))
        index.append(Data(row("cancelled", cancelled: true).utf8))
        let contents = try String(contentsOf: url, encoding: .utf8)
        #expect(contents.split(separator: "\n").count == History.limit)
        #expect(!contents.contains("oldest"))
        #expect(index.latest?.text == "new")
        #expect(index.latest?.text == "new")
        try FileManager.default.removeItem(at: url)
        #expect(index.latest == nil)
    }
}
