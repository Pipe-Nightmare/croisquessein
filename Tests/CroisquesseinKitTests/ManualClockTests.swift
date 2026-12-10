import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// Set once by a sleeper when it wakes.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    func raise() { lock.withLock { raised = true } }
    var isRaised: Bool { lock.withLock { raised } }
}

@Suite struct ManualClockTests {
    @Test func aSleepingTaskResumesOnlyOnceTheClockPassesItsDeadline() async throws {
        let clock = ManualClock()
        let start = clock.now
        let woke = Flag()
        let sleeper = Task {
            try await clock.sleep(for: .seconds(15 * 60))
            woke.raise()
        }
        await clock.waitForSleepers(1)

        clock.advance(by: .seconds(15 * 60 - 1))
        for _ in 0..<20 { await Task.yield() }
        #expect(!woke.isRaised)
        #expect(clock.sleeperCount == 1)

        clock.advance(by: .seconds(1))
        try await sleeper.value
        #expect(woke.isRaised)
        #expect(clock.sleeperCount == 0)
        #expect(clock.now == start.addingTimeInterval(15 * 60))
    }

    @Test func sleepersWakeInDeadlineOrder() async throws {
        let clock = ManualClock()
        let order = Order()
        let late = Task { try await clock.sleep(for: .seconds(20)); order.append("late") }
        let early = Task { try await clock.sleep(for: .seconds(10)); order.append("early") }
        await clock.waitForSleepers(2)
        clock.advance(by: .seconds(10))
        try await early.value
        #expect(order.items == ["early"])
        clock.advance(by: .seconds(10))
        try await late.value
        #expect(order.items == ["early", "late"])
    }

    @Test func aDeadlineAlreadyPastReturnsAtOnce() async throws {
        let clock = ManualClock()
        try await clock.sleep(until: clock.now.addingTimeInterval(-1))
        try await clock.sleep(for: .zero)
        #expect(clock.sleeperCount == 0)
    }

    @Test func aCancelledSleeperThrowsAndLeavesTheClock() async throws {
        let clock = ManualClock()
        let sleeper = Task { try await clock.sleep(for: .seconds(60)) }
        await clock.waitForSleepers(1)
        sleeper.cancel()
        await #expect(throws: CancellationError.self) { try await sleeper.value }
        #expect(clock.sleeperCount == 0)
    }

    @Test func theClockNeverMovesBackwards() {
        let clock = ManualClock()
        let start = clock.now
        clock.advance(to: start.addingTimeInterval(-60))
        #expect(clock.now == start)
    }

    @Test func theSystemClockReadsTheWallClock() async throws {
        let before = Date()
        let now = SystemClock().now
        #expect(now >= before && now.timeIntervalSince(before) < 60)
        try await SystemClock().sleep(until: before) // already past: returns at once
        #expect(Duration.milliseconds(1500).timeInterval == 1.5)
    }
}

private final class Order: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) { lock.withLock { values.append(value) } }
    var items: [String] { lock.withLock { values } }
}
