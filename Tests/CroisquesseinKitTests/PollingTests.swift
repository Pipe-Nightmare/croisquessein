import CroisquesseinTestSupport
import Foundation
import Testing

/// B-35: the shared test waits give up on no count of polls, only on their test's time limit.
@Suite(.timeLimit(.minutes(1))) struct PollingTests {
    @Test func aWaitOutlastsAnyCountOfPollsUntilItsConditionHolds() async throws {
        let reads = Reads()
        // A thousand reads: four times the most any former fixed-count wait made.
        try await pollUntil(every: .zero) { await reads.next() >= 1000 }
        #expect(await reads.count == 1000)
        let value = try await pollFor(every: .zero) { await reads.next() >= 2000 ? "held" : nil }
        #expect(value == "held")
        #expect(await reads.count == 2000)
    }

    @Test func aWaitForAConditionThatNeverComesEndsWhenItsTestIsCancelled() async {
        let until = Task { try await pollUntil { false } }
        let value = Task { try await pollFor { Optional<Int>.none } }
        until.cancel()
        value.cancel()
        await #expect(throws: CancellationError.self) { try await until.value }
        await #expect(throws: CancellationError.self) { try await value.value }
    }
}

private actor Reads {
    private(set) var count = 0
    func next() -> Int {
        count += 1
        return count
    }
}
