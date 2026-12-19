import Testing
@testable import Blablabla

struct AudioRecoveryTests {
    @Test func transientDeviceFailureRecovers() async throws {
        var attempts = 0
        try await Dictation.retryInput(delays: [.zero, .zero]) {
            attempts += 1
            if attempts == 1 { throw DictationError.noMicrophone }
        }
        #expect(attempts == 2)
    }

    @Test func permanentFailureStopsRetrying() async {
        var attempts = 0
        await #expect(throws: DictationError.self) {
            try await Dictation.retryInput(delays: [.zero, .zero]) {
                attempts += 1
                throw DictationError.noMicrophone
            }
        }
        #expect(attempts == 3)
    }

    @Test func cancelledRecoveryCannotReopenSharedEngine() async {
        var attempts = 0
        let task = Task {
            try await Dictation.retryInput(delays: [.zero]) {
                attempts += 1
                withUnsafeCurrentTask { $0?.cancel() }
                throw DictationError.noMicrophone
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(attempts == 1)
    }

    @Test func stalledConsumerKeepsOnlyTheFirstFiftyBuffers() async {
        // Use sequence numbers: constructing AnalyzerInput traps in the test host.
        let (stream, input) = Dictation.audioStream(of: Int.self)
        var dropped = 0
        for i in 0..<500 {
            if case .dropped = input.yield(i) { dropped += 1 }
        }
        input.finish()
        var received: [Int] = []
        for await i in stream { received.append(i) }
        #expect(received == Array(0..<50))
        #expect(dropped == 450)
    }

    @Test func deadlineDoesNotWaitForStalledStartup() async {
        let (stream, input) = AsyncStream<Int>.makeStream()
        let startup = Task { for await _ in stream {} }
        let completed = await Dictation.firstOf(.milliseconds(10)) { await startup.value }
        input.finish()
        await startup.value
        #expect(!completed)
    }
}
