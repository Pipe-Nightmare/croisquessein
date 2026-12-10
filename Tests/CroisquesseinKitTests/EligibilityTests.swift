import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends.
private struct TempFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-eligibility-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

/// Thursday noon. The five-hour window resets at 15:00; the weekly window resets in five days,
/// so it is two days into its seven.
private let noon = date("2026-12-10T12:00:00Z")
private let fiveHourReset = date("2026-12-10T15:00:00Z")
private let weeklyReset = date("2026-12-15T12:00:00Z")

/// A usage source that gives whatever the test last set.
private final class Scripted: UsageSource, @unchecked Sendable {
    let provider: Provider
    private let lock = NSLock()
    private var next: UsageRead

    init(_ provider: Provider, _ read: UsageRead = .nothing("not set yet")) {
        self.provider = provider
        next = read
    }

    func set(_ read: UsageRead) { lock.withLock { next = read } }

    /// A reported snapshot at `at` with the five-hour and weekly figures given; nil leaves a window out.
    func report(fiveHour: Double? = nil, weekly: Double? = nil, at: Date = noon) {
        var windows: [UsageWindow] = []
        if let fiveHour { windows.append(UsageWindow(kind: .fiveHour, usedPercent: fiveHour, resetsAt: fiveHourReset)) }
        if let weekly { windows.append(UsageWindow(kind: .weekly, usedPercent: weekly, resetsAt: weeklyReset)) }
        set(.snapshot(UsageSnapshot(provider: provider, source: .reported, observedAt: at, windows: windows)))
    }

    func read() async -> UsageRead { lock.withLock { next } }
}

/// A store, a ledger over one scripted source per account, and a manual clock at noon.
private struct Bench {
    let store: Store
    let ledger: Ledger
    let clock = ManualClock(now: noon)
    let claude = Scripted(.claudeCode)
    let codex = Scripted(.codex)

    init(in folder: URL, rules: AccountRules? = nil) async throws {
        store = try Store(folder: folder.appendingPathComponent("store"))
        if let rules { try await store.setAccountRules(rules) }
        ledger = try await Ledger(store: store, sources: [claude, codex], probes: [], clock: clock)
    }

    /// Reads both sources, then asks for `provider`'s usage eligibility.
    func usage(_ provider: Provider) async -> Eligibility {
        await ledger.refresh()
        return await ledger.eligibility(for: provider)
    }
}

/// Runs children for real and counts every signal sent through them.
private final class SignalCounter: ProcessRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var signals: Int { lock.withLock { count } }

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        let process = try SystemProcessRunner().start(request)
        return RunningProcess(
            processID: process.processID, processGroup: process.processGroup, lines: process.lines,
            exit: { await process.exit() },
            signal: { signal in
                self.lock.withLock { self.count += 1 }
                process.signal(signal)
            })
    }
}

@Suite struct EligibilityTests {
    @Test func at84PercentAnAccountMayTakeWorkAndAt86ItIsRefusedNamingTheReserveAndTheWindow() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        bench.claude.report(fiveHour: 84)
        #expect(await bench.usage(.claudeCode) == .eligible)

        bench.claude.report(fiveHour: 86, at: noon + 60)
        let refused = await bench.usage(.claudeCode)
        #expect(refused == Eligibility([.reserve(window: .fiveHour, usedPercent: 86, reservePercent: 85)]))
        #expect(!refused.mayTakeWork)
        #expect(refused.description == "reserve: five-hour window at 86% is above the 85% reserve")
        #expect(await bench.ledger.state.account(.claudeCode)?.eligibility == refused, "the state keeps the answer")
        #expect(await bench.ledger.eligibility(for: .codex) == .eligible, "no figure refuses nothing")
    }

    @Test func fortyPercentWeeklyTwoDaysIntoTheWeekRefusesNamingPacingAndTwentyDoesNot() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        bench.codex.report(weekly: 40)
        let refused = await bench.usage(.codex)
        guard case .pacing(let used, let pace) = try #require(refused.refusals.first), refused.refusals.count == 1 else {
            Issue.record("expected pacing alone, got \(refused)")
            return
        }
        #expect(used == 40)
        #expect(abs(pace - 200.0 / 7) < 0.001, "two days of seven")
        #expect(refused.description == "pacing: weekly window at 40% is ahead of its 29% pace")

        bench.codex.report(weekly: 20, at: noon + 60)
        #expect(await bench.usage(.codex) == .eligible)
    }

    @Test func pacingTurnedOffNeverRefuses() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url, rules: AccountRules(codex: AccountRule(weeklyPacing: false)))
        bench.codex.report(weekly: 80)
        #expect(await bench.usage(.codex) == .eligible)
        // Claude Code keeps the default, pacing on.
        bench.claude.report(weekly: 80)
        #expect(await bench.usage(.claudeCode).description == "pacing: weekly window at 80% is ahead of its 29% pace")
    }

    @Test func pausedUnconfiguredAndCoolingAccountsEachRefuseWithTheirOwnReasonAndAllShowTogether() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        let current = CanaryValue("cq-current")
        for provider in Provider.allCases {
            try await bench.store.recordCanaryRender(current, for: provider, at: noon - 600)
            try await bench.store.recordCanaryResult(
                CanaryResult(ranAt: noon - 300, asked: current.value, answer: current.value, passed: true, reason: nil),
                for: provider)
        }
        #expect(await bench.ledger.accountEligibility(for: .claudeCode) == .eligible)

        try await bench.store.setPaused(true, for: .claudeCode)
        #expect(await bench.ledger.accountEligibility(for: .claudeCode).description == "paused")
        try await bench.store.setPaused(false, for: .claudeCode)

        try await bench.store.recordCanaryResult(
            CanaryResult(ranAt: noon, asked: current.value, answer: "cq-old", passed: false, reason: "answered cq-old"),
            for: .claudeCode)
        #expect(await bench.ledger.accountEligibility(for: .claudeCode).description == "unconfigured: answered cq-old")

        try await bench.store.recordCanaryRender(CanaryValue("cq-next"), for: .codex, at: noon)
        #expect(await bench.ledger.accountEligibility(for: .codex).description == "canary due")

        try await bench.store.recordCanaryResult(
            CanaryResult(ranAt: noon, asked: "cq-next", answer: "cq-next", passed: true, reason: nil), for: .codex)
        await bench.ledger.recordLimit(LimitError(provider: .codex, at: noon, resetsAt: fiveHourReset, window: .fiveHour))
        #expect(await bench.ledger.accountEligibility(for: .codex).description == "cooling until 2026-12-10T15:00:00Z")

        // Everything at once on Claude Code: paused, unconfigured, cooling, over the weekly reserve and ahead of pace.
        try await bench.store.setPaused(true, for: .claudeCode)
        bench.claude.report(weekly: 90)
        await bench.ledger.refresh()
        await bench.ledger.recordLimit(LimitError(provider: .claudeCode, at: noon, resetsAt: fiveHourReset, window: .fiveHour))
        let all = await bench.ledger.accountEligibility(for: .claudeCode)
        #expect(all.refusals.count == 5)
        #expect(all.description == "paused; unconfigured: answered cq-old; cooling until 2026-12-10T15:00:00Z; "
            + "reserve: weekly window at 90% is above the 85% reserve; pacing: weekly window at 90% is ahead of its 29% pace")
    }

    @Test func aCooledWindowIsRefusedByItsCooldownAloneAndAFigureFromBeforeItsResetJudgesNothing() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        bench.claude.report(fiveHour: 99)
        await bench.ledger.refresh()
        await bench.ledger.recordLimit(LimitError(provider: .claudeCode, at: noon, resetsAt: fiveHourReset, window: .fiveHour))
        #expect(await bench.ledger.eligibility(for: .claudeCode) == .cooling(until: fiveHourReset))

        // Past the reset the probe (none is set) returns the account to work, and the 99% read before the
        // reset no longer counts against the reserve: nothing has refreshed it.
        bench.clock.advance(to: fiveHourReset + 1)
        #expect(await bench.ledger.eligibility(for: .claudeCode) == .eligible)
        #expect(await bench.ledger.state.account(.claudeCode)?.window(.fiveHour).usedPercent == 99)
    }

    @Test func aRuleChangedInTheStoreTakesEffectAtTheNextDecision() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        bench.codex.report(fiveHour: 72)
        #expect(await bench.usage(.codex) == .eligible)
        try await bench.store.setAccountRules(AccountRules(codex: AccountRule(reservePercent: 70)))
        #expect(await bench.ledger.eligibility(for: .codex)
            == Eligibility([.reserve(window: .fiveHour, usedPercent: 72, reservePercent: 70)]))
        #expect(try await bench.store.accountRules() == AccountRules(codex: AccountRule(reservePercent: 70)))
    }

    @Test func aRunningSessionContinuesWhenItsAccountCrossesTheReserve() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        let worktree = folder.url.appendingPathComponent("worktree", isDirectory: true)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        bench.claude.report(fiveHour: 80)
        #expect(await bench.usage(.claudeCode) == .eligible)

        let bin = Repository.fixture("bin").standardizedFileURL
        let runner = SignalCounter()
        let adapter = ClaudeAdapter(
            executable: bin.appendingPathComponent("claude"), runner: runner, clock: bench.clock,
            environment: [
                "PATH": "\(bin.path):/usr/bin:/bin", "HOME": folder.url.path,
                "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/claude-complete.jsonl").path,
            ], policy: .fixture(.claudeCode))
        let session = try adapter.launch(SessionRequest(item: "S-28", prompt: "Keep going.", worktree: worktree))
        var events: [SessionEvent] = []
        var iterator = session.events.makeAsyncIterator()
        while let event = await iterator.next() {
            events.append(event)
            if case .message = event { break }
        }

        bench.claude.report(fiveHour: 90, at: noon + 60)
        #expect(await bench.usage(.claudeCode).description == "reserve: five-hour window at 90% is above the 85% reserve")

        while let event = await iterator.next() { events.append(event) }
        #expect(adapter.classifyExit(events, stopRequested: false) == .completed)
        #expect(runner.signals == 0, "nothing signalled the session")
    }

    @Test func theReservePacingScenarioExportsEachAccountsEligibilityAtEachStep() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/reserve-pacing.json"))
        let log = try #require(export.eligibilityLog)
        #expect(log.map(\.step) == ["read usage", "advance 7200s", "read usage", "advance 86400s"])
        #expect(log.map { $0.accounts["codex"] } == Array(repeating: "paused", count: 4))
        #expect(log.map { $0.accounts["claude-code"] } == [
            "reserve: five-hour window at 86% is above the 85% reserve; pacing: weekly window at 40% is ahead of its 29% pace",
            "pacing: weekly window at 40% is ahead of its 30% pace",
            "pacing: weekly window at 40% is ahead of its 30% pace",
            "eligible",
        ])
        #expect(export.usage?.account(.claudeCode)?.eligibility == .eligible)
        let text = String(decoding: try ScenarioRunner.encode(export), as: UTF8.self)
        #expect(text.contains(#""eligibilityLog""#))
    }

    @Test func refusalsAndRulesRoundTripThroughJSON() throws {
        let account = AccountUsage(provider: .codex, eligibility: Eligibility([
            .paused, .unconfigured("why"), .canaryDue, .cooling(until: fiveHourReset),
            .reserve(window: .weekly, usedPercent: 86.5, reservePercent: 85), .pacing(usedPercent: 40, pacePercent: 28.5),
            .unreadable("locked"),
        ]))
        let encoder = JSONEncoder()
        let decoded = try JSONDecoder().decode(AccountUsage.self, from: try encoder.encode(account))
        #expect(decoded.eligibility == account.eligibility)
        let rules = AccountRules(claudeCode: AccountRule(reservePercent: 70, weeklyPacing: false))
        #expect(try JSONDecoder().decode(AccountRules.self, from: try encoder.encode(rules)) == rules)
        let partial = try JSONDecoder().decode(AccountRules.self, from: Data(#"{"codex": {"reservePercent": 60}}"#.utf8))
        #expect(partial == AccountRules(codex: AccountRule(reservePercent: 60)))
    }
}
