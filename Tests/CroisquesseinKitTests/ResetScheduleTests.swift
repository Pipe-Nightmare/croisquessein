import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends.
private struct TempFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-reset-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

private let noon = date("2026-12-10T12:00:00Z")

/// A usage source that gives whatever the test last set.
private final class Scripted: UsageSource, @unchecked Sendable {
    let provider: Provider
    private let lock = NSLock()
    private var next: UsageRead = .nothing("not set yet")

    init(_ provider: Provider) { self.provider = provider }

    /// A reported snapshot at `at` holding `windows`.
    func report(_ windows: [UsageWindow], at: Date = noon) {
        lock.withLock {
            next = .snapshot(UsageSnapshot(provider: provider, source: .reported, observedAt: at, windows: windows))
        }
    }

    func read() async -> UsageRead { lock.withLock { next } }
}

/// A store with both canaries passed, a ledger over one scripted source per account, and a manual
/// clock at noon.
private struct Bench {
    let store: Store
    let ledger: Ledger
    let clock = ManualClock(now: noon)
    let claude = Scripted(.claudeCode)
    let codex = Scripted(.codex)

    init(in folder: URL) async throws {
        store = try Store(folder: folder.appendingPathComponent("store"))
        let current = CanaryValue("cq-current")
        for provider in Provider.allCases {
            try await store.recordCanaryRender(current, for: provider, at: noon - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: noon - 300, asked: current.value, answer: current.value, passed: true, reason: nil),
                for: provider)
        }
        ledger = try await Ledger(store: store, sources: [claude, codex], probes: [], clock: clock)
    }

    func nextReset(_ provider: Provider) async -> Date? {
        await ledger.state.account(provider)?.nextReset
    }
}

private func window(_ kind: UsageWindowKind, _ used: Double, resets: String?) -> UsageWindow {
    UsageWindow(kind: kind, usedPercent: used, resetsAt: resets.map(date))
}

@Suite struct ResetScheduleTests {
    @Test func eachAccountsNextResetIsTheEarliestResetAmongItsWindows() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        bench.claude.report([
            window(.fiveHour, 40, resets: "2026-12-10T15:00:00Z"), window(.weekly, 20, resets: "2026-12-10T14:00:00Z"),
        ])
        bench.codex.report([window(.fiveHour, 10, resets: "2026-12-10T16:30:00Z")])
        await bench.ledger.refresh()
        #expect(await bench.nextReset(.claudeCode) == date("2026-12-10T14:00:00Z"))
        #expect(await bench.nextReset(.codex) == date("2026-12-10T16:30:00Z"))

        // A cooldown's end is the cooled window's reset.
        await bench.ledger.recordLimit(LimitError(
            provider: .codex, at: noon, resetsAt: date("2026-12-10T13:15:00Z"), window: .weekly))
        #expect(await bench.nextReset(.codex) == date("2026-12-10T13:15:00Z"))

        // A reset that has passed is no longer next; with none ahead there is no next reset.
        bench.clock.advance(to: date("2026-12-10T14:30:00Z"))
        await bench.ledger.refresh()
        #expect(await bench.nextReset(.claudeCode) == date("2026-12-10T15:00:00Z"))
        bench.clock.advance(to: date("2026-12-10T15:00:00Z"))
        await bench.ledger.refresh()
        #expect(await bench.nextReset(.claudeCode) == nil)
        let state = try JSONEncoder().encode(await bench.ledger.state)
        #expect(String(decoding: state, as: UTF8.self).contains(#""nextReset":"2026-12-10T16:30:00Z""#))
    }

    @Test(arguments: [
        ("2026-12-10T15:00:00Z", "2026-12-10T15:45:00Z", Provider.claudeCode),
        ("2026-12-10T16:00:00Z", "2026-12-10T15:45:00Z", Provider.codex),
    ])
    func anItemBlockedByAFiveHourWindowAndACooldownWaitsForWhicheverEndsFirst(
        _ claudeReset: String, _ codexCooldown: String, _ first: Provider
    ) async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        bench.claude.report([window(.fiveHour, 90, resets: claudeReset)])
        await bench.ledger.refresh()
        await bench.ledger.recordLimit(LimitError(
            provider: .codex, at: noon, resetsAt: date(codexCooldown), window: .fiveHour))
        let wait = await bench.ledger.itemWait()
        let until = first == .claudeCode ? claudeReset : codexCooldown
        #expect(wait == .held(until: date(until), account: first))
        #expect(wait.description == "held until \(until) for \(first.rawValue)")
    }

    @Test func aResetOfAWindowThatIsNotBlockingDoesNotReleaseTheItem() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        try await bench.store.setPaused(true, for: .codex)
        bench.claude.report([
            window(.fiveHour, 90, resets: "2026-12-10T15:00:00Z"), window(.weekly, 20, resets: "2026-12-10T14:00:00Z"),
        ])
        await bench.ledger.refresh()
        #expect(await bench.ledger.itemWait() == .held(until: date("2026-12-10T15:00:00Z"), account: .claudeCode))

        bench.clock.advance(to: date("2026-12-10T14:00:01Z"))
        #expect(await bench.ledger.itemWait() == .held(until: date("2026-12-10T15:00:00Z"), account: .claudeCode))
        #expect(await bench.ledger.accountEligibility(for: .claudeCode).description
            == "reserve: five-hour window at 90% is above the 85% reserve")
    }

    @Test func whenThatResetPassesTheItemBecomesEligibleOnThatAccount() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        bench.claude.report([window(.fiveHour, 90, resets: "2026-12-10T15:00:00Z")])
        await bench.ledger.refresh()
        await bench.ledger.recordLimit(LimitError(
            provider: .codex, at: noon, resetsAt: date("2026-12-10T15:45:00Z"), window: .fiveHour))
        #expect(await bench.ledger.itemWait() == .held(until: date("2026-12-10T15:00:00Z"), account: .claudeCode))

        bench.clock.advance(to: date("2026-12-10T15:00:00Z"))
        let released = await bench.ledger.itemWait()
        #expect(released == .eligible([.claudeCode]))
        #expect(released.description == "eligible on claude-code")
        #expect(await bench.ledger.itemWait(accounts: [.codex])
            == .held(until: date("2026-12-10T15:45:00Z"), account: .codex), "only the accounts asked about count")
    }

    @Test func pacingIsReleasedWhenTheWeekCatchesUpWithTheShareUsed() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        try await bench.store.setPaused(true, for: .codex)
        // Two days into the week at 40%: the pace reaches 40% at 2.8 days in.
        bench.claude.report([window(.weekly, 40, resets: "2026-12-15T12:00:00Z")])
        await bench.ledger.refresh()
        #expect(await bench.ledger.itemWait() == .held(until: date("2026-12-11T07:12:00Z"), account: .claudeCode))
        bench.clock.advance(to: date("2026-12-11T07:12:00Z"))
        #expect(await bench.ledger.itemWait() == .eligible([.claudeCode]))
    }

    @Test func withNoKnownResetTheItemsWaitSaysSo() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        try await bench.store.setPaused(true, for: .codex)
        // Over the reserve on a window that states no reset.
        bench.claude.report([window(.fiveHour, 95, resets: nil)])
        await bench.ledger.refresh()
        let wait = await bench.ledger.itemWait()
        #expect(wait == .noKnownReset)
        #expect(wait.description == "held: no known reset")
        #expect(await bench.nextReset(.claudeCode) == nil)
        // Paused alone is no reset's to clear either.
        try await bench.store.setPaused(true, for: .claudeCode)
        bench.claude.report([window(.fiveHour, 10, resets: "2026-12-10T15:00:00Z")], at: noon + 60)
        await bench.ledger.refresh()
        #expect(await bench.ledger.itemWait() == .noKnownReset)
    }

    @Test func theResetWaitScenarioExportsEachNextResetAndTheItemHeldThenReleased() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/reset-wait.json"))
        let log = try #require(export.eligibilityLog)
        #expect(log.map(\.step) == ["read usage", "advance 30s", "run", "advance 7170s", "advance 3600s"])
        #expect(log.map(\.itemWait) == [
            "eligible on codex",
            "eligible on codex",
            "held until 2026-12-10T15:00:00Z for claude-code",
            "held until 2026-12-10T15:00:00Z for claude-code",
            "eligible on claude-code",
        ])
        #expect(log.map { $0.nextResets["claude-code"] } == [
            "2026-12-10T14:00:00Z", "2026-12-10T14:00:00Z", "2026-12-10T14:00:00Z", "2026-12-10T15:00:00Z",
            "no known reset",
        ])
        #expect(log.map { $0.nextResets["codex"] } == [
            "no known reset", "no known reset", "2026-12-10T15:45:00Z", "2026-12-10T15:45:00Z", "2026-12-10T15:45:00Z",
        ])
        #expect(log.last?.accounts["codex"] == "cooling until 2026-12-10T15:45:00Z")
        #expect(export.usage?.account(.codex)?.nextReset == date("2026-12-10T15:45:00Z"))
    }
}
