import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private let now = try! Date("2026-12-31T00:00:00Z", strategy: .iso8601)
private let hour: TimeInterval = 3600
private let day: TimeInterval = 86_400

/// A store seeded with the fixture month in a temporary folder, and the figures worked out from it
/// at the month's `now` on a `ManualClock`.
private struct Month {
    let folder: URL
    let store: Store
    let month: MetricsMonth

    static func make() async throws -> Month {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-metrics-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        let month = try MetricsMonth.read(Repository.fixture("metrics/month.json"))
        try await month.seed(into: store)
        return Month(folder: folder, store: store, month: month)
    }

    func state() async throws -> MetricsState {
        try await MetricsQuery(store: store, clock: ManualClock(now: month.now)).state()
    }
}

/// The figures one test expects, as the fixture's notes work them out.
private struct Expected {
    var sessions: Int
    var items: Int
    var completed: [Int]
    var firstAttempt: (Int, Int)
    var escalation: (Int, Int)
    var handoff: (Int, Int)
    var tokens: Int
    var perItem: Int?
    var cooldown: Int
    var runaway: Int

    func check(_ figures: MetricsFigures, _ label: String) {
        #expect(figures.sessions == sessions, "\(label): sessions")
        #expect(figures.items == items, "\(label): items")
        #expect(figures.completed.map(\.items) == completed, "\(label): completed by tier")
        #expect((figures.firstAttempt.count, figures.firstAttempt.of) == firstAttempt, "\(label): first attempt")
        #expect((figures.escalation.count, figures.escalation.of) == escalation, "\(label): escalation")
        #expect((figures.handoff.count, figures.handoff.of) == handoff, "\(label): hand-off")
        #expect(figures.tokens == tokens, "\(label): tokens")
        #expect(figures.tokensPerCompletedItem == perItem, "\(label): tokens per completed item")
        #expect(figures.cooldownSeconds == cooldown, "\(label): cooldown")
        #expect(figures.runawayStops == runaway, "\(label): runaway stops")
    }
}

/// One session of `item` on `account`, an hour long, ending `endsAgo` before now.
private func session(
    _ item: String, _ account: Provider = .claudeCode, endsAgo: TimeInterval, commit: String = "a1a1a1a",
    tokens: Int = 100
) -> MetricsRecords.Session {
    MetricsRecords.Session(
        item: item, account: account, startedAt: now - endsAgo - hour, endedAt: now - endsAgo, tokens: tokens,
        commit: commit)
}

@Suite struct MetricsTests {
    @Test func eachFigureForEachAccountOverSevenAndThirtyDaysEqualsTheFixturesNotes() async throws {
        let month = try await Month.make()
        let state = try await month.state()
        #expect(state.minimumItems == 3)
        #expect(state.accounts.map(\.account) == [.claudeCode, .codex])
        let claude = try #require(state.account(.claudeCode))
        let codex = try #require(state.account(.codex))
        #expect(claude.periods.map(\.days) == [7, 30])
        Expected(
            sessions: 5, items: 5, completed: [2, 1, 1], firstAttempt: (3, 4), escalation: (0, 5), handoff: (1, 5),
            tokens: 530_000, perItem: 132_500, cooldown: 25_200, runaway: 0
        ).check(try #require(claude.period(days: 7)).figures, "Claude Code, 7 days")
        Expected(
            sessions: 16, items: 15, completed: [5, 7, 2], firstAttempt: (12, 14), escalation: (0, 15),
            handoff: (1, 15), tokens: 1_670_000, perItem: 119_286, cooldown: 32_400, runaway: 0
        ).check(try #require(claude.period(days: 30)).figures, "Claude Code, 30 days")
        Expected(
            sessions: 4, items: 4, completed: [2, 1, 0], firstAttempt: (2, 3), escalation: (0, 4), handoff: (0, 4),
            tokens: 400_000, perItem: 133_333, cooldown: 0, runaway: 1
        ).check(try #require(codex.period(days: 7)).figures, "Codex, 7 days")
        Expected(
            sessions: 11, items: 10, completed: [7, 1, 0], firstAttempt: (7, 9), escalation: (1, 10), handoff: (0, 10),
            tokens: 820_000, perItem: 102_500, cooldown: 0, runaway: 1
        ).check(try #require(codex.period(days: 30)).figures, "Codex, 30 days")
        let thirty = try #require(claude.period(days: 30)).figures
        #expect(thirty.firstAttempt.text == "86% (12 of 14)")
        #expect(try #require(thirty.handoff.rate) == 1.0 / 15)
        #expect(thirty.completedItems == 14 && thirty.completed(tier: 2) == 7)
    }

    @Test func firstAttemptSuccessCountsAnItemThatNeededAHandOffOrEscalationAsNotFirstAttempt() {
        let records = MetricsRecords(
            sessions: [
                session("S-1", endsAgo: 5 * hour),
                session("S-2", endsAgo: 4 * hour), session("S-2", .codex, endsAgo: 3 * hour),
                session("S-3", endsAgo: 2 * hour),
                session("S-4", endsAgo: hour),
            ],
            closes: [
                .init(item: "S-1", at: now - 5 * hour), .init(item: "S-2", at: now - 3 * hour),
                .init(item: "S-3", at: now - 2 * hour),
            ],
            handoffs: [.init(item: "S-2", at: now - 4 * hour, account: .claudeCode)],
            // S-3 closed in one session, but an escalation is on its record: not a first attempt.
            escalations: [.init(item: "S-3", at: now - 2 * hour)])
        let claude = Metrics(records: records, now: now).figures(.claudeCode, from: now - 7 * day, commit: nil)
        // S-1 succeeded; S-2 was handed off, S-3 escalated, S-4 never closed.
        #expect((claude.firstAttempt.count, claude.firstAttempt.of) == (1, 4))
        #expect(claude.handoff.count == 1 && claude.escalation.count == 1)
        // The hand-off's closing session is Codex's, so the completion and its tier count there.
        let codex = Metrics(records: records, now: now).figures(.codex, from: now - 7 * day, commit: nil)
        #expect(codex.completedItems == 1 && codex.firstAttempt.of == 0)
        #expect(claude.completedItems == 2)
    }

    @Test func cooldownTimeSumsOnlyTimeInsideThePeriodAndAnOverlapOnce() {
        let records = MetricsRecords(
            sessions: [session("S-1", endsAgo: 8 * day)],
            cooldowns: [
                // Straddles the 7-day start: 2 hours inside.
                .init(account: .claudeCode, since: now - 7 * day - 3 * hour, until: now - 7 * day + 2 * hour),
                // Two overlapping cooldowns: 10:00 to 14:00 is 4 hours, once.
                .init(account: .claudeCode, since: now - 2 * day, until: now - 2 * day + 3 * hour),
                .init(account: .claudeCode, since: now - 2 * day + hour, until: now - 2 * day + 4 * hour),
                // Runs past now: only the hour before now counts.
                .init(account: .claudeCode, since: now - hour, until: now + 5 * hour),
                // Wholly before the period, and another account's.
                .init(account: .claudeCode, since: now - 9 * day, until: now - 9 * day + hour),
                .init(account: .codex, since: now - day, until: now - day + hour),
            ])
        let figures = Metrics(records: records, now: now).figures(.claudeCode, from: now - 7 * day, commit: nil)
        #expect(figures.cooldownSeconds == Int(7 * hour))
        #expect(Metrics.covered([]) == 0)
    }

    @Test func theSplitByCommitGivesEachCommitItsOwnFiguresAndAThinCommitSaysTooFewItems() async throws {
        let month = try await Month.make()
        let state = try await month.state()
        let claude = try #require(state.account(.claudeCode)?.period(days: 30))
        #expect(claude.commits.map(\.commit) == ["a1a1a1a", "b2b2b2b"])
        Expected(
            sessions: 6, items: 6, completed: [2, 3, 1], firstAttempt: (6, 6), escalation: (0, 6), handoff: (0, 6),
            tokens: 600_000, perItem: 100_000, cooldown: 0, runaway: 0
        ).check(try #require(claude.commit("a1a1a1a")), "Claude Code a1a1a1a")
        Expected(
            sessions: 10, items: 9, completed: [3, 4, 1], firstAttempt: (6, 8), escalation: (0, 9), handoff: (1, 9),
            tokens: 1_070_000, perItem: 133_750, cooldown: 32_400, runaway: 0
        ).check(try #require(claude.commit("b2b2b2b")), "Claude Code b2b2b2b")
        // Each commit's sessions and tokens add up to the whole.
        #expect(claude.commits.map(\.figures.sessions).reduce(0, +) == claude.figures.sessions)
        #expect(claude.commits.map(\.figures.tokens).reduce(0, +) == claude.figures.tokens)

        let codex = try #require(state.account(.codex)?.period(days: 30))
        Expected(
            sessions: 9, items: 8, completed: [6, 1, 0], firstAttempt: (6, 7), escalation: (1, 8), handoff: (0, 8),
            tokens: 560_000, perItem: 80_000, cooldown: 0, runaway: 0
        ).check(try #require(codex.commit("a1a1a1a")), "Codex a1a1a1a")
        let thin = try #require(codex.commit("b2b2b2b"))
        #expect(thin.items == 2 && thin.tooFewItems)
        for ratio in [thin.firstAttempt, thin.escalation, thin.handoff] {
            #expect(ratio.rate == nil && ratio.text == MetricsRatio.tooFew)
        }
        #expect(thin.tokensPerCompletedItem == nil)
        // The counts are still given: the session the runaway rule stopped is under its commit.
        #expect(thin.completedItems == 1 && thin.tokens == 260_000 && thin.runawayStops == 1)
        let week = try #require(state.account(.claudeCode)?.period(days: 7))
        #expect(week.commits.map(\.commit) == ["b2b2b2b"])
    }

    @Test func sessionsOutsideThePeriodAreExcluded() async throws {
        let month = try await Month.make()
        let state = try await month.state()
        // November's O-01 and O-02 are stored, but in neither period.
        #expect(try await month.store.sessions().count == 29)
        for account in state.accounts {
            for period in account.periods {
                #expect(period.figures.sessions < 17, "\(account.account) \(period.days) days")
            }
        }
        // A session ending at the period's start is outside it; one ending at now is inside.
        let records = MetricsRecords(
            sessions: [session("S-1", endsAgo: 7 * day), session("S-2", endsAgo: 0), session("S-3", endsAgo: -hour)],
            closes: [.init(item: "S-1", at: now - 7 * day), .init(item: "S-2", at: now)])
        let figures = Metrics(records: records, now: now).figures(.claudeCode, from: now - 7 * day, commit: nil)
        #expect(figures.sessions == 1 && figures.completedItems == 1 && figures.tokens == 100)
        // Fewer items than the minimum: the counts stand, the rates read "too few items".
        #expect(figures.tooFewItems && figures.firstAttempt.text == "too few items")
    }

    @Test func untieredOrUndispatchedItemsCountAsTierTwoAndAnEmptyRateReadsNone() {
        let records = MetricsRecords(
            sessions: (1...4).map { session("S-\($0)", endsAgo: TimeInterval($0) * hour) },
            closes: (1...4).map { .init(item: "S-\($0)", at: now - TimeInterval($0) * hour) },
            dispatches: [
                .init(item: "S-1", at: now - 2 * hour, tier: 1), .init(item: "S-2", at: now - 3 * hour, tier: nil),
                .init(item: "S-4", at: now - 5 * hour, tier: 3),
                // A dispatch after the closing session started is not read.
                .init(item: "S-4", at: now - hour, tier: 1),
            ])
        let figures = Metrics(records: records, now: now).figures(.claudeCode, from: now - 7 * day, commit: nil)
        #expect(figures.completed.map(\.items) == [1, 2, 1])
        let none = MetricsRatio(count: 0, of: 0, tooFewItems: false)
        #expect(none.rate == nil && none.text == "none")
        #expect(MetricsRatio(count: 1, of: 8, tooFewItems: false).text == "13% (1 of 8)")
    }

    @Test func theMedianIsTheMiddleValueOrTheMeanOfTheMiddleTwo() {
        #expect(MetricsQuery.median([]) == nil)
        #expect(MetricsQuery.median([5]) == 5)
        #expect(MetricsQuery.median([9, 1, 5]) == 5)
        #expect(MetricsQuery.median([4, 1, 3, 2]) == 2.5)
        #expect(MetricsQuery.commitName(nil) == "no commit")
        #expect(MetricsQuery.commitName(SourceCommit(sha: "c3", dirty: true)) == "c3 (dirty)")
    }

    @Test func theMetricsScenarioExportsBothAccountsOverBothPeriodsAndPerCommit() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/metrics.json"))
        let record = try #require(export.metrics?.first)
        #expect(record.step == "metrics ../metrics/month.json")
        #expect(record.now == now)
        let month = try await Month.make()
        #expect(record.metrics == (try await month.state()))
        for account in record.metrics.accounts {
            #expect(account.periods.map(\.days) == [7, 30])
            #expect(account.periods.allSatisfy { !$0.commits.isEmpty })
        }
    }

    @Test func aStateFileWithoutFiguresDecodesAndFiguresRoundTrip() async throws {
        let empty = try CroisquesseinSnapshot.decode(from: Data(#"{"version":1}"#.utf8))
        #expect(empty.metrics == MetricsState())
        #expect(empty.metrics.accounts.isEmpty && empty.metrics.minimumItems == MetricsQuery.minimumCount)
        let state = try await Month.make().state()
        let snapshot = CroisquesseinSnapshot(now: now, metrics: state)
        let decoded = try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(snapshot))
        #expect(decoded.metrics == state)
    }
}

extension MetricsTests {
    @Test func aReservedLiveAttemptCountsBeforeSessionCapture() async throws {
        let month = try await Month.make()
        let lease = ItemLease(item: "live", repository: "repo", account: .codex, run: "run", takenAt: now)
        try #require(try await month.store.takeLease(lease))
        let identity = try await month.store.attemptIdentity(
            repository: "repo", item: "live", run: "run", account: .codex)
        let running = RunningSession(account: .codex, startedAt: now, worktree: "", baseCommit: "",
                                     runFolder: "", attempt: identity)
        _ = try await month.store.recordRunningSession(running, lease: lease)
        let state = try await month.state()
        let period = try #require(state.itemPeriods.first)
        #expect(period.firstPass.of == 1 && period.pending == 1 && period.unconfirmed == 1)
    }

    @Test func stagedMonthExportsItemCohortsSeparatelyFromHistoricSessions() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/metrics-stages.json"))
        let state = try #require(export.metrics?.first?.metrics)
        #expect(state.itemPeriods.map(\.days) == [7, 30])
        for period in state.itemPeriods {
            #expect(period.firstPass == MetricsRatio(count: 1, of: 3, tooFewItems: false))
            #expect(period.repair == period.firstPass)
            #expect(period.pending == 1 && period.unknown == 0 && period.delivered == 2)
            #expect(period.firstFinish == MetricsRatio(count: 1, of: 1, tooFewItems: true))
            #expect(period.cheapEscalation == period.firstFinish)
            #expect(period.fastLaunch == MetricsRatio(count: 2, of: 5, tooFewItems: false))
            #expect(period.unconfirmed == 5 && period.fallbacks == 0)
        }
        let historic = try #require(state.account(.codex)?.period(days: 7))
        #expect(historic.figures.sessions == 5 && historic.figures.firstAttempt.count == 0)
        #expect(historic.commits.map(\.commit) == ["old", "new"])
        #expect(try JSONDecoder().decode(MetricsState.self, from: JSONEncoder().encode(state)) == state)
        #expect(try JSONDecoder().decode(MetricsState.self, from: Data("{}".utf8)).itemPeriods.isEmpty)
    }
}

extension MetricsTests {
    @Test func workerCostsReconcileAcrossRunsAndWindowBoundary() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/metrics-costs.json"))
        let state = try #require(export.metrics?.first?.metrics)
        #expect(state.workerCosts.map(\.days) == [7, 30])
        for period in state.workerCosts {
            #expect(Set(period.cohorts.map(\.status)) == [.landed, .pending, .failed, .abandoned])
            let landed = try #require(period.cohorts.first { $0.status == .landed })
            #expect(landed.startingTier == .default && landed.total.items == 1)
            #expect(landed.total.executions == 4 && landed.total.completeExecutions == 4)
            #expect(landed.total.observedTokens == 32 && landed.tokensPerLanding == 32)
            #expect(landed.unitsPerLanding == nil && landed.total.currency == nil)
            let parts = period.components.filter { $0.group.status == .landed }
            #expect(parts.map(\.group.stage).sorted() == ["finish", "implement", "parent", "repair", "scout"])
            let finish = try #require(parts.first { $0.group.stage == "finish" })
            #expect(finish.group.model == "small" && finish.group.launchTier == .fast)
            #expect(finish.group.effort == "low" && finish.group.skill == "do-slice")
            #expect(finish.group.config == "before" && finish.total.allowanceUnits == 3)
            #expect(parts.first { $0.group.stage == "repair" }?.total.allowanceUnits == 9)
            #expect(period.overhead.count == 1 && period.overhead.first?.run == "shared")
            #expect(period.overhead.first?.observedTokens == 5)
            #expect(period.cohorts.first { $0.status == .failed }?.total.observedTokens == nil)
            #expect(period.cohorts.first { $0.status == .pending }?.total.allowanceUnits == nil)
        }
        #expect(try JSONDecoder().decode(MetricsState.self, from: JSONEncoder().encode(state)) == state)
    }
}
