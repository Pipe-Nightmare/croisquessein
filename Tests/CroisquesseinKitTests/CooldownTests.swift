import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends.
private struct TempFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-cooldown-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

/// A usage source and probe that gives whatever the test last set, and counts its reads.
private final class Scripted: UsageSource, @unchecked Sendable {
    let provider: Provider
    private let lock = NSLock()
    private var next: UsageRead
    private var count = 0

    init(_ provider: Provider, _ read: UsageRead) {
        self.provider = provider
        next = read
    }

    func set(_ read: UsageRead) { lock.withLock { next = read } }

    var reads: Int { lock.withLock { count } }

    func read() async -> UsageRead {
        lock.withLock {
            count += 1
            return next
        }
    }
}

/// Claude Code's reported 40% five-hour window, resetting at 15:45, and 20% weekly.
private func reportedForty(at time: String = "2026-12-10T12:00:00Z") -> UsageSnapshot {
    UsageSnapshot(provider: .claudeCode, source: .reported, observedAt: date(time), windows: [
        UsageWindow(kind: .fiveHour, usedPercent: 40, resetsAt: date("2026-12-10T15:45:00Z")),
        UsageWindow(kind: .weekly, usedPercent: 20, resetsAt: date("2026-12-14T00:00:00Z")),
    ])
}

private func makeLedger(
    in folder: URL, sources: [any UsageSource], probes: [UsageProbe]? = nil, clock: ManualClock
) async throws -> Ledger {
    try await Ledger(store: Store(folder: folder.appendingPathComponent("store")), sources: sources, probes: probes, clock: clock)
}

@Suite struct CooldownTests {
    @Test func aLimitErrorWithAStatedResetMarksTheWindowFullInferredAndCoolsUntilThen() async throws {
        let folder = try TempFolder()
        let clock = ManualClock(now: date("2026-12-10T12:00:30Z"))
        let ledger = try await makeLedger(in: folder.url, sources: [], clock: clock)
        let cooldown = await ledger.recordLimit(LimitError(
            provider: .claudeCode, at: clock.now, resetsAt: date("2026-12-10T15:45:00Z"), window: .fiveHour))
        #expect(cooldown == Cooldown(
            window: .fiveHour, since: date("2026-12-10T12:00:30Z"), until: date("2026-12-10T15:45:00Z"), basis: .stated))
        let claude = try #require(await ledger.state.account(.claudeCode))
        #expect(claude.window(.fiveHour) == UsageWindowReading(
            kind: .fiveHour, figure: UsageWindow(kind: .fiveHour, usedPercent: 100, resetsAt: date("2026-12-10T15:45:00Z")),
            source: .inferred, observedAt: date("2026-12-10T12:00:30Z")))
        #expect(claude.window(.weekly).sourceName == "no data")
        // A cooling account refuses new work, naming the reset.
        #expect(await ledger.eligibility(for: .claudeCode) == .cooling(until: date("2026-12-10T15:45:00Z")))
        #expect(await ledger.eligibility(for: .claudeCode).description == "cooling until 2026-12-10T15:45:00Z")
        #expect(await ledger.eligibility(for: .codex) == .eligible)
        #expect(claude.cooldownLog.map(\.description) == [
            "2026-12-10T12:00:30Z five-hour 100% inferred, cooling until 2026-12-10T15:45:00Z: limit error; reset stated",
        ])
    }

    @Test func anInferredFullWindowWinsOverAReportedFortyPercentForTheSameWindow() async throws {
        let folder = try TempFolder()
        let clock = ManualClock(now: date("2026-12-10T12:00:00Z"))
        let source = ClaudeUsageSource(file: Repository.fixture("usage/claude-status-forty.json"), clock: clock)
        let ledger = try await makeLedger(in: folder.url, sources: [source], clock: clock)
        #expect(await ledger.refresh().account(.claudeCode)?.window(.fiveHour).usedPercent == 40)
        clock.advance(by: .seconds(30))
        await ledger.recordLimit(LimitError(provider: .claudeCode, at: clock.now, resetsAt: date("2026-12-10T15:45:00Z")))
        clock.advance(by: .seconds(60))
        // The source still reports 40%; the limit error outranks it.
        let claude = try #require(await ledger.refresh().account(.claudeCode))
        #expect(claude.window(.fiveHour).usedPercent == 100)
        #expect(claude.window(.fiveHour).source == .inferred)
        #expect(claude.window(.weekly).usedPercent == 20)
        #expect(claude.window(.weekly).source == .reported)
        #expect(claude.snapshot?.window(.fiveHour)?.usedPercent == 40)
    }

    @Test func withNoStatedResetTheLastReportedResetIsUsedAndWithNeitherTheWindowsLength() {
        let error = LimitError(provider: .claudeCode, at: date("2026-12-10T12:00:30Z"), window: .fiveHour)
        #expect(Cooldown.start(error, history: [reportedForty()]) == Cooldown(
            window: .fiveHour, since: error.at, until: date("2026-12-10T15:45:00Z"), basis: .lastReported))
        // The newest snapshot names no five-hour window; an older one does.
        let weeklyOnly = UsageSnapshot(provider: .claudeCode, source: .reported, observedAt: date("2026-12-10T12:00:10Z"),
                                       windows: [UsageWindow(kind: .weekly, usedPercent: 20)])
        #expect(Cooldown.start(error, history: [reportedForty(), weeklyOnly]).until == date("2026-12-10T15:45:00Z"))
        #expect(Cooldown.start(error, history: []) == Cooldown(
            window: .fiveHour, since: error.at, until: date("2026-12-10T17:00:30Z"), basis: .windowLength))
        // A reported reset already past is no estimate.
        let late = LimitError(provider: .claudeCode, at: date("2026-12-10T16:00:00Z"), window: .fiveHour)
        #expect(Cooldown.start(late, history: [reportedForty()]).basis == .windowLength)
        let weekly = LimitError(provider: .codex, at: date("2026-12-10T12:00:00Z"), window: .weekly)
        #expect(Cooldown.start(weekly, history: []).until == date("2026-12-17T12:00:00Z"))
    }

    @Test func theWindowIsTheOneNamedThenTheOneWhoseResetMatchesThenTheFullest() {
        let at = date("2026-12-10T12:00:30Z")
        #expect(LimitError.window(named: "You've hit your session limit · resets 3:45pm") == .fiveHour)
        #expect(LimitError.window(named: "You\u{2019}ve hit your weekly limit · resets Mon 12:00am") == .weekly)
        #expect(LimitError.window(named: "You've hit your usage limit.") == nil)
        // Stated 23:59 on 13 December is within 30 minutes of the weekly reset at midnight.
        let nearWeekly = LimitError(provider: .claudeCode, at: at, resetsAt: date("2026-12-13T23:59:00Z"))
        #expect(Cooldown.start(nearWeekly, history: [reportedForty()]).window == .weekly)
        let unstated = LimitError(provider: .claudeCode, at: at)
        #expect(Cooldown.start(unstated, history: [reportedForty()]).window == .fiveHour)
        let weeklyOnly = UsageSnapshot(provider: .codex, source: .reported, observedAt: at,
                                       windows: [UsageWindow(kind: .weekly, usedPercent: 98)])
        #expect(Cooldown.start(LimitError(provider: .codex, at: at), history: [weeklyOnly]).window == .weekly)
    }

    @Test func atTheResetTheProbeRunsExactlyOnceAndAClearProbeReturnsTheAccountToWork() async throws {
        let folder = try TempFolder()
        let clock = ManualClock(now: date("2026-12-10T12:00:30Z"))
        let probe = Scripted(.claudeCode, .snapshot(reportedForty()))
        let ledger = try await makeLedger(in: folder.url, sources: [], probes: [UsageProbe(source: probe)], clock: clock)
        await ledger.recordLimit(LimitError(provider: .claudeCode, at: clock.now, resetsAt: date("2026-12-10T15:45:00Z")))
        clock.advance(to: date("2026-12-10T15:44:59Z"))
        #expect(await ledger.eligibility(for: .claudeCode) == .cooling(until: date("2026-12-10T15:45:00Z")))
        #expect(probe.reads == 0)

        clock.advance(to: date("2026-12-10T15:45:00Z"))
        probe.set(.snapshot(UsageSnapshot(
            provider: .claudeCode, source: .reported, observedAt: clock.now,
            windows: [UsageWindow(kind: .fiveHour, usedPercent: 0, resetsAt: date("2026-12-10T20:45:00Z"))])))
        #expect(await ledger.eligibility(for: .claudeCode) == .eligible)
        await ledger.refresh()
        #expect(await ledger.eligibility(for: .claudeCode) == .eligible)
        #expect(probe.reads == 1)
        let claude = try #require(await ledger.state.account(.claudeCode))
        #expect(claude.cooldown == nil)
        #expect(claude.window(.fiveHour).usedPercent == 0)
        #expect(claude.window(.fiveHour).source == .reported)
        #expect(claude.cooldownLog.last?.description
            == "2026-12-10T15:45:00Z five-hour back at work: the probe found 0% reported")
    }

    @Test func aProbeStillShowingTheLimitCoolsTheAccountAgainUntilTheNextReset() async throws {
        let folder = try TempFolder()
        let clock = ManualClock(now: date("2026-12-10T12:00:30Z"))
        let probe = Scripted(.codex, .nothing("not yet"))
        let ledger = try await makeLedger(in: folder.url, sources: [], probes: [UsageProbe(source: probe)], clock: clock)
        await ledger.recordLimit(LimitError(provider: .codex, at: clock.now, resetsAt: date("2026-12-10T15:45:00Z"), window: .fiveHour))
        clock.advance(to: date("2026-12-10T15:45:00Z"))
        probe.set(.snapshot(UsageSnapshot(
            provider: .codex, source: .reported, observedAt: clock.now,
            windows: [UsageWindow(kind: .fiveHour, usedPercent: 100, resetsAt: date("2026-12-10T16:30:00Z"))])))
        #expect(await ledger.eligibility(for: .codex) == .cooling(until: date("2026-12-10T16:30:00Z")))
        #expect(probe.reads == 1)
        let codex = try #require(await ledger.state.account(.codex))
        #expect(codex.cooldown?.basis == .probe)
        #expect(codex.window(.fiveHour).source == .inferred)
        #expect(codex.cooldownLog.map(\.kind) == [.cooling, .cooling])

        // With no future reset in the probe's figure, the window's length from the probe.
        clock.advance(to: date("2026-12-10T16:30:00Z"))
        probe.set(.snapshot(UsageSnapshot(
            provider: .codex, source: .reported, observedAt: clock.now,
            windows: [UsageWindow(kind: .fiveHour, usedPercent: 100)])))
        #expect(await ledger.eligibility(for: .codex) == .cooling(until: date("2026-12-10T21:30:00Z")))
        #expect(probe.reads == 2)
    }

    @Test func aFigureFromBeforeTheResetCannotKeepTheAccountCooling() async throws {
        let folder = try TempFolder()
        let clock = ManualClock(now: date("2026-12-10T12:00:30Z"))
        let stale = UsageSnapshot(provider: .claudeCode, source: .reported, observedAt: date("2026-12-10T12:00:20Z"),
                                  windows: [UsageWindow(kind: .fiveHour, usedPercent: 100, resetsAt: date("2026-12-10T15:45:00Z"))])
        let probe = Scripted(.claudeCode, .snapshot(stale))
        let ledger = try await makeLedger(in: folder.url, sources: [], probes: [UsageProbe(source: probe)], clock: clock)
        await ledger.recordLimit(LimitError(provider: .claudeCode, at: clock.now, resetsAt: date("2026-12-10T15:45:00Z")))
        clock.advance(to: date("2026-12-10T15:45:00Z"))
        #expect(await ledger.eligibility(for: .claudeCode) == .eligible)
        #expect(await ledger.state.account(.claudeCode)?.cooldownLog.last?.reason
            == "the probe found no figure for the window since the reset")
    }

    @Test func aCooldownAndItsInferredFigureSurviveReopeningTheStore() async throws {
        let folder = try TempFolder()
        let storeFolder = folder.url.appendingPathComponent("store")
        let clock = ManualClock(now: date("2026-12-10T12:00:30Z"))
        var store = try Store(folder: storeFolder)
        let ledger = try await Ledger(store: store, sources: [Scripted(.claudeCode, .snapshot(reportedForty()))], clock: clock)
        await ledger.refresh()
        await ledger.recordLimit(LimitError(provider: .claudeCode, at: clock.now, resetsAt: date("2026-12-10T15:45:00Z")))
        await store.close()

        store = try Store(folder: storeFolder)
        let inferred = try await store.usageHistory(for: .claudeCode, sources: [.inferred])
        #expect(inferred.map(\.windows) == [[UsageWindow(kind: .fiveHour, usedPercent: 100, resetsAt: date("2026-12-10T15:45:00Z"))]])
        let reopened = try await Ledger(store: store, sources: [], clock: clock)
        let claude = try #require(await reopened.state.account(.claudeCode))
        #expect(claude.snapshot == reportedForty())
        #expect(claude.cooldown?.until == date("2026-12-10T15:45:00Z"))
        #expect(claude.window(.fiveHour).source == .inferred)
        // With no probe set, the reset alone returns it to work, and that is stored too.
        clock.advance(to: date("2026-12-10T15:45:00Z"))
        #expect(await reopened.eligibility(for: .claudeCode) == .eligible)
        #expect(try await store.cooldowns().isEmpty)
    }

    @Test func aSessionEndingAtItsLimitGivesALimitErrorWithItsResetAndWindow() {
        let at = date("2026-12-10T12:00:30Z")
        let events: [SessionEvent] = [
            .limit(LimitNotice(text: "You've hit your session limit · resets 3:45pm", resetsAt: date("2026-12-10T15:45:00Z"))),
            .exit(SessionExit(status: 1)),
        ]
        #expect(LimitError(provider: .claudeCode, at: at, exit: .limitReached(resetsAt: date("2026-12-10T15:45:00Z")), events: events)
            == LimitError(provider: .claudeCode, at: at, resetsAt: date("2026-12-10T15:45:00Z"), window: .fiveHour))
        #expect(LimitError(provider: .claudeCode, at: at, exit: .completed, events: []) == nil)
    }

    @Test func theLimitCooldownScenarioExportsTheCooldownTheProbeAndTheAccountBackAtWork() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/limit-cooldown.json"))
        #expect(export.sessions.first?.exit == .limitReached(resetsAt: date("2026-12-10T15:45:00Z")))
        let claude = try #require(export.usage?.account(.claudeCode))
        #expect(claude.cooldownLog.map(\.description) == [
            "2026-12-10T12:00:30Z five-hour 100% inferred, cooling until 2026-12-10T15:45:00Z: limit error; reset stated",
            "2026-12-10T15:45:00Z five-hour back at work: the probe found no figure for the window since the reset",
        ])
        #expect(claude.eligibility == .eligible)
        #expect(claude.window(.fiveHour).usedPercent == 40)
        let json = String(decoding: try ScenarioRunner.encode(export), as: UTF8.self)
        #expect(json.contains(#""eligibility" : "eligible""#))
    }
}
