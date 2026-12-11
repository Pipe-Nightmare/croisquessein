import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends.
private struct TempFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-capacity-\(UUID().uuidString)", isDirectory: true)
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
    func report(_ windows: [UsageWindow], at: Date) {
        lock.withLock {
            next = .snapshot(UsageSnapshot(provider: provider, source: .reported, observedAt: at, windows: windows))
        }
    }

    func read() async -> UsageRead { lock.withLock { next } }
}

/// A store with Claude Code's capacity guesses set, a ledger over one scripted source per
/// account with no probes, and a manual clock at noon.
private struct Bench {
    let folder: URL
    let store: Store
    let ledger: Ledger
    let clock = ManualClock(now: noon)
    let claude = Scripted(.claudeCode)
    let codex = Scripted(.codex)

    init(in folder: URL, fiveHourGuess: Int? = 1_000_000, weeklyGuess: Int? = nil) async throws {
        self.folder = folder
        store = try Store(folder: folder.appendingPathComponent("store"))
        try await store.setAccountRules(AccountRules(
            claudeCode: AccountRule(fiveHourCapacityGuess: fiveHourGuess, weeklyCapacityGuess: weeklyGuess)))
        ledger = try await Ledger(store: store, sources: [claude, codex], probes: [], clock: clock)
    }

    /// Stores a finished session of `item` that spent `tokens`, ending at `at` (default now).
    func session(
        _ item: String, tokens: Int, exit: ExitClass = .completed, account: Provider = .claudeCode, at: Date? = nil
    ) async throws {
        let end = at ?? clock.now
        try await store.recordSession(SessionRecord(
            item: item, account: account, startedAt: end - 60, endedAt: end, exit: exit,
            worktree: folder.path, tokens: TokenCounts(input: tokens / 2, output: tokens - tokens / 2)))
    }

    func claudeState() async throws -> AccountUsage {
        try #require(await ledger.state.account(.claudeCode))
    }

    func capacity(_ kind: UsageWindowKind) async throws -> CapacityWindow? {
        try await claudeState().capacity.first { $0.window == kind }
    }
}

@Suite struct CapacityProfileTests {
    @Test func withNoReportedFigureAWindowShowsTokensOverTheConfiguredGuessTaggedEstimated() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        try await bench.session("S-1", tokens: 300_000)
        await bench.ledger.refresh()
        let claude = try await bench.claudeState()
        #expect(claude.window(.fiveHour).usedPercent == 30)
        #expect(claude.window(.fiveHour).source == .estimated)
        #expect(claude.window(.fiveHour).observedAt == noon)
        let five = try #require(try await bench.capacity(.fiveHour))
        #expect(five.tokens == 300_000)
        #expect(five.capacity?.tokens == 1_000_000)
        #expect(five.capacity?.basis == .guess)
        #expect(five.capacity?.evidence == "the configured guess")
        // No weekly guess and nothing learned: the weekly window has no estimate.
        #expect(!claude.window(.weekly).hasData)
        #expect(try await bench.capacity(.weekly)?.capacity == nil)
        // Codex has neither a guess nor a session, so it shows nothing new.
        let codex = try #require(await bench.ledger.state.account(.codex))
        #expect(codex.capacity.isEmpty && codex.estimate == nil)
    }

    @Test func afterALimitAt1Point2MillionTokensTheCapacityIs1Point2MillionAndTheEstimateUsesIt() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        try await bench.session("S-1", tokens: 700_000)
        bench.clock.advance(by: .seconds(600))
        try await bench.session("S-2", tokens: 500_000, exit: .limitReached(resetsAt: date("2026-12-10T15:00:00Z")))
        await bench.ledger.recordLimit(LimitError(
            provider: .claudeCode, at: bench.clock.now, resetsAt: date("2026-12-10T15:00:00Z"), window: .fiveHour))
        let learned = try #require(try await bench.capacity(.fiveHour)?.capacity)
        #expect(learned.tokens == 1_200_000)
        #expect(learned.basis == .limit)
        #expect(learned.evidence
            == "a limit error at 2026-12-10T12:10:00Z after 1200000 tokens since 2026-12-10T10:00:00Z")
        #expect(learned.learnedAt == date("2026-12-10T12:10:00Z"))
        #expect(learned.resetsAt == date("2026-12-10T15:00:00Z"))
        // While cooling, the window reads inferred, not the estimate.
        #expect(try await bench.claudeState().window(.fiveHour).source == .inferred)
        // After the reset the window counts from it: 300,000 tokens over the learned 1.2 million.
        bench.clock.advance(to: date("2026-12-10T15:30:00Z"))
        try await bench.session("S-3", tokens: 300_000)
        await bench.ledger.refresh()
        let five = try await bench.claudeState().window(.fiveHour)
        #expect(five.source == .estimated)
        #expect(five.usedPercent == 25)
        #expect(five.resetsAt == date("2026-12-10T20:00:00Z"))
        #expect(try await bench.capacity(.fiveHour)?.since == date("2026-12-10T15:00:00Z"))
        // The learned capacity is stored, so a relaunched ledger estimates the same.
        let reopened = try await Ledger(store: bench.store, sources: [], probes: [], clock: bench.clock)
        await reopened.refresh()
        #expect(await reopened.state.account(.claudeCode)?.window(.fiveHour).usedPercent == 25)
        #expect(try await bench.store.capacityHistory(for: .claudeCode) == [learned])
    }

    @Test func whenAReportedFigureExistsTheReportedOneIsShownAndTheEstimateIsNot() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url, weeklyGuess: 10_000_000)
        try await bench.session("S-1", tokens: 300_000)
        bench.claude.report([UsageWindow(kind: .fiveHour, usedPercent: 0, resetsAt: date("2026-12-10T15:00:00Z"))], at: noon)
        await bench.ledger.refresh()
        let claude = try await bench.claudeState()
        #expect(claude.window(.fiveHour).source == .reported)
        #expect(claude.window(.fiveHour).usedPercent == 0)
        #expect(claude.estimate?.window(.fiveHour) == nil)
        // The profile still knows what the estimate would be, but the reading is the report's.
        #expect(try await bench.capacity(.fiveHour)?.estimatedPercent == 30)
        // A window the report does not name still gets its estimate.
        #expect(claude.window(.weekly).source == .estimated)
        #expect(claude.window(.weekly).usedPercent == 3)
        // Once the reported figure's reset passes it is from the window before, and the estimate shows.
        bench.clock.advance(to: date("2026-12-10T15:10:00Z"))
        try await bench.session("S-2", tokens: 100_000)
        await bench.ledger.refresh()
        let later = try await bench.claudeState().window(.fiveHour)
        #expect(later.source == .estimated)
        #expect(later.usedPercent == 10)
    }

    @Test func itemsCompletedPerTierAreCountedPerWindow() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        await bench.ledger.setItemTiers(["S-1": .tier(1), "S-2": .tier(1), "S-3": .tier(3)])
        // Six days ago: inside the weekly window only.
        try await bench.session("S-3", tokens: 1_000, at: date("2026-12-04T13:00:00Z"))
        try await bench.session("S-1", tokens: 1_000)
        try await bench.session("S-1", tokens: 1_000)
        try await bench.session("S-2", tokens: 1_000)
        try await bench.session("S-4", tokens: 1_000)
        try await bench.session("S-5", tokens: 1_000, exit: .failed(reason: "tests failed"))
        try await bench.session("S-6", tokens: 1_000, account: .codex)
        await bench.ledger.refresh()
        let five = try #require(try await bench.capacity(.fiveHour))
        #expect(five.completed == ["tier 1": 2, "untiered": 1])
        #expect(five.tokens == 5_000)
        let weekly = try #require(try await bench.capacity(.weekly))
        #expect(weekly.completed == ["tier 1": 2, "tier 3": 1, "untiered": 1])
        #expect(weekly.tokens == 6_000)
        // Codex's own session counts on Codex's profile, never on Claude Code's.
        let codex = try #require(await bench.ledger.state.account(.codex))
        #expect(codex.capacity.first { $0.window == .fiveHour }?.completed == ["untiered": 1])
    }

    @Test func aReported50PercentWith600000TokensSpentCalibratesCapacityTo1Point2Million() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        try await bench.session("S-1", tokens: 600_000)
        bench.clock.advance(by: .seconds(60))
        bench.claude.report(
            [UsageWindow(kind: .fiveHour, usedPercent: 50, resetsAt: date("2026-12-10T15:00:00Z"))], at: bench.clock.now)
        await bench.ledger.refresh()
        let learned = try #require(try await bench.capacity(.fiveHour)?.capacity)
        #expect(learned.tokens == 1_200_000)
        #expect(learned.basis == .reported)
        #expect(learned.evidence == "reported 50% with 600000 tokens since 2026-12-10T10:00:00Z")
        // Reading the same report again learns nothing new.
        await bench.ledger.refresh()
        #expect(try await bench.store.capacityHistory(for: .claudeCode).count == 1)
        // After the reset the calibrated capacity measures the next window.
        bench.clock.advance(to: date("2026-12-10T15:05:00Z"))
        try await bench.session("S-2", tokens: 120_000)
        await bench.ledger.refresh()
        let five = try await bench.claudeState().window(.fiveHour)
        #expect(five.source == .estimated)
        #expect(five.usedPercent == 10)
    }

    @Test func aLimitAfterNoTokensOrAReportOfNothingTeachesNothing() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url, fiveHourGuess: nil)
        bench.claude.report([UsageWindow(kind: .fiveHour, usedPercent: 0, resetsAt: date("2026-12-10T15:00:00Z"))], at: noon)
        try await bench.session("S-1", tokens: 10_000)
        await bench.ledger.refresh()
        await bench.ledger.recordLimit(LimitError(provider: .codex, at: noon, window: .fiveHour))
        #expect(try await bench.store.capacityHistory(for: .claudeCode).isEmpty)
        #expect(try await bench.store.capacityHistory(for: .codex).isEmpty)
        // With no guess and nothing learned there is no estimate: the window keeps its report.
        let claude = try await bench.claudeState()
        #expect(claude.estimate == nil)
        #expect(try await bench.capacity(.fiveHour)?.capacity == nil)
    }

    @Test func theEstimateCountsTowardTheReserve() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        try await bench.session("S-1", tokens: 900_000)
        #expect(await bench.ledger.eligibility(for: .claudeCode).description
            == "reserve: five-hour window at 90% is above the 85% reserve")
    }

    @Test func theGuessesAreStoredWithTheRulesAndOldRulesReadNone() throws {
        var rule = AccountRule()
        rule.setCapacityGuess(2_000_000, for: .weekly)
        rule.setCapacityGuess(0, for: .fiveHour)
        #expect(rule.capacityGuess(.weekly) == 2_000_000)
        #expect(rule.capacityGuess(.fiveHour) == nil)
        let encoded = try JSONEncoder().encode(rule)
        #expect(try JSONDecoder().decode(AccountRule.self, from: encoded) == rule)
        let old = try JSONDecoder().decode(AccountRule.self, from: Data(#"{"reservePercent": 70}"#.utf8))
        #expect(old.fiveHourCapacityGuess == nil && old.weeklyCapacityGuess == nil)
        #expect(Capacity.guess(.weekly, rule: rule)?.tokens == 2_000_000)
        #expect(Capacity.guess(.fiveHour, rule: rule) == nil)
    }

    @Test func aStateFileKeepsTheEstimateAndTheCapacityWithItsEvidence() throws {
        let capacity = Capacity(
            window: .fiveHour, tokens: 1_200_000, basis: .limit, evidence: "a limit error",
            learnedAt: noon, resetsAt: date("2026-12-10T15:00:00Z"))
        let account = AccountUsage(
            provider: .claudeCode,
            estimate: UsageSnapshot(
                provider: .claudeCode, source: .estimated, observedAt: noon,
                windows: [UsageWindow(kind: .fiveHour, usedPercent: 25)]),
            capacity: [CapacityWindow(
                window: .fiveHour, since: noon - 3600, tokens: 300_000, completed: ["tier 2": 1],
                capacity: capacity, estimatedPercent: 25)])
        let decoded = try JSONDecoder().decode(AccountUsage.self, from: try JSONEncoder().encode(account))
        #expect(decoded == account)
        #expect(decoded.window(.fiveHour).source == .estimated)
        let empty = try JSONDecoder().decode(AccountUsage.self, from: Data(#"{"provider": "codex"}"#.utf8))
        #expect(empty.capacity.isEmpty && empty.estimate == nil)
    }

    @Test func theCapacityEstimateScenarioExportsEstimatesBeforeAndAfterALimitWithTheCapacitysEvidence() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/capacity-estimate.json"))
        let log = try #require(export.capacityLog)
        func five(_ index: Int) throws -> (reading: UsageWindowReading, capacity: CapacityWindow) {
            let account = try #require(log[index].accounts[Provider.claudeCode.rawValue])
            return (
                try #require(account.windows.first { $0.kind == .fiveHour }),
                try #require(account.capacity.first { $0.window == .fiveHour }))
        }
        #expect(log.map(\.step) == ["read usage", "run", "read usage", "run", "read usage", "read usage", "run", "read usage"])
        let tokens = try #require(export.sessions.first?.tokens.total)
        // Before the limit: the session's tokens over the configured guess of 5,000.
        let before = try five(2)
        #expect(before.reading.source == .estimated)
        #expect(before.reading.usedPercent == UsageWindow(kind: .fiveHour, usedPercent: Double(tokens) / 50).usedPercent)
        #expect(before.capacity.capacity?.basis == .guess)
        // The limit: the window reads inferred and the capacity is the tokens spent in it.
        let limit = try five(3)
        #expect(limit.reading.source == .inferred)
        #expect(limit.capacity.capacity?.tokens == tokens)
        #expect(limit.capacity.capacity?.evidence
            == "a limit error at 2026-12-10T12:01:00Z after \(tokens) tokens since 2026-12-10T10:45:00Z")
        // After the reset: 0%, then one more session fills the learned capacity.
        #expect(try five(5).reading.usedPercent == 0)
        let after = try five(7)
        #expect(after.reading.source == .estimated)
        #expect(after.reading.usedPercent == 100)
        #expect(after.capacity.capacity?.basis == .limit)
        #expect(export.eligibilityLog?.last?.accounts[Provider.claudeCode.rawValue]
            == "reserve: five-hour window at 100% is above the 85% reserve")
        let json = String(decoding: try ScenarioRunner.encode(export), as: UTF8.self)
        #expect(json.contains(#""basis" : "limit error""#))
    }
}
