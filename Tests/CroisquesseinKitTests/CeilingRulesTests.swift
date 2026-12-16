import CroisquesseinTestSupport
import Foundation
import Testing
import os

@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI or command from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

/// One item's worktree in a temporary repository, a store, a run folder and a home, on one
/// `ManualClock`, with the fake Claude and the fixture lease command.
private struct Bench {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let record: WorktreeRecord
    let runs: URL
    let home: URL
    var worktree: URL { URL(fileURLWithPath: record.path, isDirectory: true) }

    static func make(item: String = "S-24") async throws -> Bench {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let manager = WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
        let record = try await manager.worktree(for: item, in: repo.clone)
        let home = repo.folder.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return Bench(
            repo: repo, clock: clock, store: store, record: record,
            runs: repo.folder.appendingPathComponent("runs", isDirectory: true), home: home)
    }

    /// A stream file of `lines` in the bench's folder.
    func stream(_ lines: [String]) throws -> URL {
        let url = repo.folder.appendingPathComponent("stream-\(UUID().uuidString).jsonl")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    /// `count` completed Claude Code sessions before now, each spending `tokens` in `minutes`.
    func history(_ count: Int, tokens: Int = 10_000, minutes: Double = 10) async throws {
        for index in 0..<count {
            let ended = clock.now.addingTimeInterval(-3600 * Double(index + 1))
            _ = try await store.recordSession(SessionRecord(
                item: "S-\(900 + index)", account: .claudeCode, startedAt: ended.addingTimeInterval(-minutes * 60),
                endedAt: ended, exit: .completed, worktree: worktree.path, tokens: TokenCounts(input: tokens)))
        }
    }

    func monitor(lease: (any LeaseStatusAdapter)? = nil, settings: RunawaySettings = RunawaySettings()) -> RunawayMonitor {
        RunawayMonitor(
            capture: ExitCapture(
                git: repo.git, store: store, clock: clock, settings: CaptureSettings(),
                runFolder: RunFolder(root: runs, startedAt: clock.now)),
            settings: settings, lease: lease ?? StepLease(waitingChecks: 0), log: { _ in })
    }

    /// Launches the fake Claude on `stream` in the worktree under `monitor`.
    func supervise(_ stream: URL, monitor: RunawayMonitor) throws -> RunawaySupervision {
        let adapter = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
            environment: [
                "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path, "CROISQUESSEIN_FIXTURE": stream.path,
            ], grace: .seconds(10), policy: .fixture(.claudeCode))
        let session = try adapter.launch(SessionRequest(item: record.item, prompt: "Keep going.", worktree: worktree))
        return monitor.supervise(
            session, adapter: adapter, worktree: worktree, baseCommit: record.baseCommit, startedAt: clock.now)
    }
}

/// A lease status that reads a build lease waited on for its first `waitingChecks` readings, then
/// no lease at all.
private final class StepLease: LeaseStatusAdapter {
    private let waitingChecks: Int
    private let readings = OSAllocatedUnfairLock(initialState: 0)

    init(waitingChecks: Int) { self.waitingChecks = waitingChecks }

    func status(worktree: URL) async -> LeaseStatus {
        let reading = readings.withLock { count in
            count += 1
            return count
        }
        return .read(reading <= waitingChecks ? [Lease(kind: "build", state: .waiting, label: "S-24")] : [])
    }
}

/// What driving a supervision gave: the rule that fired, if one did, and whether the session ended.
private struct Driven {
    var fired: RunawayStop?
    var ended = false
}

/// Reads `supervision`'s progress and, once the session's first message is in, moves the clock to
/// each check in turn while the check falls within `seconds` of the start, as the scenario runner
/// does. Returns when the session ends or the next check falls beyond `seconds`.
///
/// With `releasing`, the fake CLI's `#worker-gate` in that worktree is released after the first
/// check, and the clock waits for the session's next message, so its tokens arrive after the
/// start-up minute.
private func drive(
    _ supervision: RunawaySupervision, clock: ManualClock, for seconds: TimeInterval, releasing worktree: URL? = nil
) async -> Driven {
    let end = clock.now.addingTimeInterval(seconds)
    var driven = Driven()
    var sawMessage = false
    var pending: Date?
    var release = worktree?.appendingPathComponent(".fixture-worker-release")
    for await progress in supervision.progress {
        switch progress {
        case .message: sawMessage = true
        case .waiting(let until): pending = until
        case .check:
            if let file = release {
                FileManager.default.createFile(atPath: file.path, contents: nil)
                release = nil
                sawMessage = false
            }
        case .fired(let stop): driven.fired = stop
        case .ended: driven.ended = true
        }
        if driven.ended { break }
        if driven.fired != nil || !sawMessage { continue }
        if let until = pending {
            if until > end { break }
            pending = nil
            clock.advance(to: until)
        }
    }
    return driven
}

private let initLine = #"{"type":"system","subtype":"init","session_id":"t-24","model":"claude-fixture-1"}"#

/// An assistant message spending `input` input tokens.
private func spend(_ input: Int, id: String = "m-1") -> String {
    #"{"type":"assistant","message":{"id":"\#(id)","content":[{"type":"text","text":"Working."}],"usage":{"input_tokens":\#(input),"output_tokens":0}}}"#
}

/// An assistant line calling Bash with `command`.
private func bashLine(_ index: Int) -> String {
    #"{"type":"assistant","message":{"id":"b\#(index)","content":[{"type":"tool_use","id":"toolu_\#(index)","name":"Bash","input":{"command":"step \#(index)"}}],"usage":{"input_tokens":10,"output_tokens":5}}}"#
}

private func limits(_ limits: SessionLimits) -> RunawaySettings {
    var settings = RunawaySettings()
    settings.setLimits(limits, for: .claudeCode)
    return settings
}

private func status(_ rule: String, in outcome: RunawayOutcome) -> String? {
    outcome.rules.first { $0.rule == rule }?.status
}

@Suite struct CeilingRulesTests {
    // MARK: - Burn rate

    @Test func theNormalRateIsTheMedianOfRecentCompletedSessions() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func session(_ tokens: Int, minutes: Double, exit: ExitClass = .completed) -> SessionRecord {
            SessionRecord(
                item: "S-1", account: .claudeCode, startedAt: start, endedAt: start + minutes * 60, exit: exit,
                worktree: "/w", tokens: TokenCounts(input: tokens))
        }
        let records = [
            session(9000, minutes: 10), session(10_000, minutes: 10), session(99_000, minutes: 10, exit: .killed),
            session(500, minutes: 0.5), session(11_000, minutes: 10), session(20_000, minutes: 20),
            session(0, minutes: 10), session(5000, minutes: 5),
        ]
        #expect(BurnRateRule.baseline(from: records) == .normal(tokensPerMinute: 1000, sessions: 5))
        #expect(BurnRateRule.baseline(from: Array(records.prefix(5))) == .learning(sessions: 3),
                "killed, sub-minute and token-less sessions do not count")
    }

    @Test func aRateAboveThreeTimesNormalAfterTheStartUpMinuteFiresAndOneBelowDoesNot() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func rule() -> BurnRateRule { BurnRateRule(baseline: .normal(tokensPerMinute: 1000, sessions: 5)) }
        var above = rule()
        #expect(above.check(at: start + 30, start: start, tokens: 1_000_000) == nil, "nothing is judged in the start-up")
        #expect(above.check(at: start + 60, start: start, tokens: 1_000_000) == nil, "the start-up's end sets the mark")
        #expect(above.mark == BurnRateRule.Mark(at: start + 60, tokens: 1_000_000))
        #expect(above.check(at: start + 90, start: start, tokens: 1_100_000) == nil, "not before a minute since the mark")
        let stop = above.check(at: start + 120, start: start, tokens: 1_003_100)
        #expect(stop?.rule == "burn rate")
        #expect(stop?.detail == "3100 tokens a minute after the start-up minute, 3.1 times the account's normal 1000, "
            + "more than the 3 times allowed")
        var below = rule()
        _ = below.check(at: start + 60, start: start, tokens: 1_000_000)
        #expect(below.check(at: start + 120, start: start, tokens: 1_002_900) == nil)
        #expect(below.status == "normal 1000 tokens a minute over 5 sessions; stops above 3000")
    }

    /// B-23: Studio decision 19 parked H-07 at 562765 tokens a minute against a normal 127014, the
    /// cached context every Claude Code session reads as it starts.
    @Test func aStartUpMinuteOf526kTokensThenANormalRateIsNotStopped() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var rule = BurnRateRule(baseline: .normal(tokensPerMinute: 127_014, sessions: 20))
        #expect(BurnRateRule.rate(at: start + 60, start: start, tokens: 526_000)! > 127_014 * 3,
                "the whole-session average alone is past the limit")
        var tokens = 526_000
        for minute in 1...10 {
            #expect(rule.check(at: start + Double(minute) * 60, start: start, tokens: tokens) == nil, "minute \(minute)")
            tokens += 127_014
        }
    }

    @Test func aSustainedRateAboveThreeTimesNormalAfterTheStartUpMinuteIsStoppedAMinuteLater() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var rule = BurnRateRule(baseline: .normal(tokensPerMinute: 127_014, sessions: 20))
        #expect(rule.check(at: start + 60, start: start, tokens: 526_000) == nil)
        let stop = rule.check(at: start + 120, start: start, tokens: 526_000 + 400_000)
        #expect(stop?.rule == "burn rate")
        #expect(stop?.at == start + 120)
    }

    @Test func theThresholdIsStillMoreThanThreeTimesTheMedianNormalRate() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(BurnRateRule.defaultMultiple == 3)
        #expect(BurnRateRule.startUp == 60)
        var exactly = BurnRateRule(baseline: .normal(tokensPerMinute: 1000, sessions: 5))
        _ = exactly.check(at: start + 60, start: start, tokens: 0)
        #expect(exactly.check(at: start + 120, start: start, tokens: 3000) == nil, "three times is allowed")
        #expect(exactly.check(at: start + 180, start: start, tokens: 6001) != nil, "more than three times is not")
        var learning = BurnRateRule(baseline: .learning(sessions: 4))
        _ = learning.check(at: start + 60, start: start, tokens: 0)
        #expect(learning.check(at: start + 120, start: start, tokens: 10_000_000) == nil)
    }

    @Test func aSessionAt3Point1TimesItsAccountsNormalRateAfterItsStartUpIsStoppedAndParked() async throws {
        let bench = try await Bench.make()
        try await bench.history(5)
        let supervision = try bench.supervise(
            try bench.stream([initLine, spend(100), "#worker-gate", spend(3200, id: "m-2"), "#hang"]),
            monitor: bench.monitor())
        let driven = await drive(supervision, clock: bench.clock, for: 600, releasing: bench.worktree)
        let outcome = try await supervision.outcome()

        #expect(driven.fired?.rule == "burn rate")
        #expect(outcome.stop?.at == outcome.record.startedAt + 120)
        #expect(outcome.stop?.detail.hasPrefix("3200 tokens a minute after the start-up minute, 3.2 times") == true)
        #expect(outcome.checks.map(\.tokens) == [100, 3300])
        #expect(outcome.record.runaway?.rule == "burn rate")
        #expect(outcome.record.exit == .killed)
        #expect(try await bench.store.parkedItems(item: "S-24").map(\.reason) == ["burn rate"])
    }

    /// B-23: the start-up minute alone, at 526 times normal, stops nothing.
    @Test func aSessionWhoseStartUpMinuteSpendsHalfAMillionTokensKeepsRunning() async throws {
        let bench = try await Bench.make()
        try await bench.history(5)
        let supervision = try bench.supervise(
            try bench.stream([initLine, spend(526_000), "#hang"]), monitor: bench.monitor())
        let driven = await drive(supervision, clock: bench.clock, for: 300)
        #expect(driven.fired == nil)
        #expect(!driven.ended)
        await supervision.stop()
        let outcome = try await supervision.outcome()
        #expect(outcome.stop == nil)
        #expect(outcome.checks.first?.tokensPerMinute == 526_000)
        #expect(try await bench.store.parkedItems().isEmpty)
    }

    @Test func aSessionAt2Point9TimesItsAccountsNormalRateAfterItsStartUpKeepsRunning() async throws {
        let bench = try await Bench.make()
        try await bench.history(5)
        let supervision = try bench.supervise(
            try bench.stream([initLine, spend(100), "#worker-gate", spend(2900, id: "m-2"), "#hang"]),
            monitor: bench.monitor())
        let driven = await drive(supervision, clock: bench.clock, for: 300, releasing: bench.worktree)
        #expect(driven.fired == nil)
        #expect(!driven.ended)
        await supervision.stop()
        let outcome = try await supervision.outcome()
        #expect(outcome.stop == nil)
        #expect(outcome.checks.count == 5)
        #expect(try await bench.store.parkedItems().isEmpty)
    }

    @Test func withTooLittleHistoryTheBurnRuleReadsLearningAndDoesNotFire() async throws {
        let bench = try await Bench.make()
        try await bench.history(4)
        let supervision = try bench.supervise(
            try bench.stream([initLine, spend(1_000_000), "#hang"]), monitor: bench.monitor())
        let driven = await drive(supervision, clock: bench.clock, for: 180)
        #expect(driven.fired == nil)
        await supervision.stop()
        let outcome = try await supervision.outcome()
        #expect(outcome.stop == nil)
        #expect(status("burn rate", in: outcome) == "learning: 4 of 5 completed sessions")
        #expect(outcome.checks.first?.tokensPerMinute == 1_000_000)
    }

    // MARK: - Child agents

    @Test func theProcessTreeFindsTheGroupsDescendantsWithoutItsLeader() {
        let entries = ProcessTree.parse([
            "  100     1   100 /bin/bash /repo/Tests/Fixtures/bin/claude -p prompt",
            "  101   100   100 claude",
            "  102   100   100 /usr/bin/git status",
            "  103   101   103 node /opt/homebrew/bin/codex exec",
            "  104     1   104 /usr/local/bin/claude unrelated",
            "  bad line",
        ])
        #expect(entries.count == 5)
        let descendants = ProcessTree.descendants(ofGroup: 100, in: entries)
        #expect(descendants.map(\.pid) == [101, 102, 103], "a child in a group of its own is still counted")
        #expect(ChildAgentRule.agents(in: descendants).map(\.pid) == [101, 103])
        #expect(entries[0].names == ["bash", "claude"])
    }

    @Test func spawningOneMoreChildAgentThanAllowedStopsTheSession() async throws {
        let bench = try await Bench.make()
        let stream = try bench.stream([initLine, "#spawn 3", spend(200), "#hang"])
        let supervision = try bench.supervise(stream, monitor: bench.monitor(settings: limits(SessionLimits(maxChildAgents: 2))))
        let driven = await drive(supervision, clock: bench.clock, for: 300)
        let outcome = try await supervision.outcome()

        #expect(driven.fired?.rule == "child agents")
        #expect(outcome.stop?.detail.hasPrefix("3 child agents, more than the 2 allowed: claude (") == true)
        #expect(outcome.checks.first?.childAgents == 3)
        #expect(try await bench.store.parkedItems(item: "S-24").map(\.reason) == ["child agents"])
    }

    @Test func exactlyTheMaximumChildAgentsKeepsTheSessionRunning() async throws {
        let bench = try await Bench.make()
        let stream = try bench.stream([initLine, "#spawn 2", spend(200), "#hang"])
        let supervision = try bench.supervise(stream, monitor: bench.monitor(settings: limits(SessionLimits(maxChildAgents: 2))))
        let driven = await drive(supervision, clock: bench.clock, for: 180)
        #expect(driven.fired == nil)
        #expect(!driven.ended)
        await supervision.stop()
        let outcome = try await supervision.outcome()
        #expect(outcome.stop == nil)
        #expect(outcome.checks.map(\.childAgents) == [2, 2, 2])
        #expect(status("child agents", in: outcome) == "at most 2")
    }

    // MARK: - Maximum length

    @Test func theWallClockMaximumCountsOnlyTimeNotSpentWaitingOnALease() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rule = SessionCeilingRule(limits: SessionLimits(maxMinutes: 10))
        #expect(rule.check(at: now, elapsed: 900, leaseWaiting: 300) == nil, "10 minutes running is not past 10")
        let stop = rule.check(at: now, elapsed: 960, leaseWaiting: 300)
        #expect(stop?.rule == "maximum length")
        #expect(stop?.detail == "11 minutes running, past the 10 allowed, with 5 minutes waiting on a lease not counted")
        #expect(rule.lengthStatus == "10 minutes, lease waits not counted")
    }

    @Test func aSessionPastItsWallClockMaximumIsStoppedOnlyOnceLeaseWaitingIsSubtracted() async throws {
        let bench = try await Bench.make()
        let start = bench.clock.now
        let supervision = try bench.supervise(
            try bench.stream([initLine, spend(200), "#hang"]),
            monitor: bench.monitor(lease: StepLease(waitingChecks: 5), settings: limits(SessionLimits(maxMinutes: 10))))
        let driven = await drive(supervision, clock: bench.clock, for: 1200)
        let outcome = try await supervision.outcome()

        #expect(driven.fired?.rule == "maximum length")
        #expect(outcome.stop?.at == start + 960, "16 minutes on the clock, 5 of them waiting on the build lease")
        #expect(outcome.checks.first { $0.at == start + 660 }?.fired == nil, "11 minutes on the clock is not enough")
        #expect(outcome.checks.last?.activeSeconds == 660)
        #expect(outcome.record.lease?.use == .waitedOn)
        #expect(try await bench.store.parkedItems(item: "S-24").map(\.reason) == ["maximum length"])
    }

    @Test func aSessionPastItsTurnMaximumIsStopped() async throws {
        let bench = try await Bench.make()
        let stream = try bench.stream([initLine] + (1...4).map(bashLine) + [spend(200), "#hang"])
        let supervision = try bench.supervise(stream, monitor: bench.monitor(settings: limits(SessionLimits(maxTurns: 3))))
        let driven = await drive(supervision, clock: bench.clock, for: 60)
        let outcome = try await supervision.outcome()

        #expect(driven.fired?.rule == "maximum turns")
        #expect(outcome.stop?.detail == "4 turns, past the 3 allowed")
        #expect(try await bench.store.parkedItems(item: "S-24").map(\.reason) == ["maximum turns"])
    }

    // MARK: - Unset limits

    @Test func unsetLimitsNeverFireAndReadNotSet() async throws {
        let rule = SessionCeilingRule(limits: SessionLimits())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(rule.check(at: now, elapsed: 86_400 * 7, leaseWaiting: 0) == nil)
        #expect(rule.check(at: now, turns: 1_000_000) == nil)
        #expect(ChildAgentRule(maximum: nil).check(at: now, agents: Array(repeating: ProcessEntry(
            pid: 2, parent: 1, group: 1, command: "claude"), count: 50)) == nil)

        let bench = try await Bench.make()
        let stream = try bench.stream([initLine, "#spawn 3"] + (1...4).map(bashLine) + [spend(200), "#hang"])
        let supervision = try bench.supervise(stream, monitor: bench.monitor())
        let driven = await drive(supervision, clock: bench.clock, for: 180)
        #expect(driven.fired == nil)
        await supervision.stop()
        let outcome = try await supervision.outcome()
        #expect(outcome.stop == nil)
        #expect(outcome.checks.allSatisfy { $0.childAgents == nil }, "no maximum, so no process listing")
        #expect(status("child agents", in: outcome) == "not set")
        #expect(status("maximum length", in: outcome) == "not set")
        #expect(status("maximum turns", in: outcome) == "not set")
        #expect(status("burn rate", in: outcome) == "learning: 0 of 5 completed sessions")
    }

    @Test func limitsAndTheBurnMultipleRoundTripThroughTheStore() async throws {
        let bench = try await Bench.make()
        #expect(try await bench.store.runawaySettings().limits(for: .codex) == SessionLimits())
        var settings = RunawaySettings(burnMultiple: 4)
        settings.setLimits(SessionLimits(maxMinutes: 90, maxTurns: 200, maxChildAgents: 1), for: .codex)
        try await bench.store.setRunawaySettings(settings)
        let read = try await bench.store.runawaySettings()
        #expect(read == settings)
        #expect(read.limits(for: .codex).maxChildAgents == 1)
        #expect(read.limits(for: .claudeCode) == SessionLimits())
        let older = try JSONDecoder().decode(RunawaySettings.self, from: Data(#"{"repeatLimit":3}"#.utf8))
        #expect(older.burnMultiple == 3)
        #expect(older.accounts.isEmpty)
    }

    // MARK: - Scenarios

    /// B-23: the scenario spends 3100 tokens in its first minute and nothing after, so the start-up
    /// exemption keeps it running; the stop after the start-up is the supervision tests' above.
    @Test func theRunawayBurnScenarioDoesNotStopOnItsStartUpMinute() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/runaway-burn.json"))
        let runaway = try #require(export.runaways?.first)
        #expect(runaway.stopped == nil)
        #expect(runaway.parked.isEmpty)
        #expect(runaway.checks.first?.tokensPerMinute == 3100)
        #expect(runaway.rules?.first { $0.rule == "burn rate" }?.status
            == "normal 1000 tokens a minute over 5 sessions; stops above 3000")
    }

    @Test func theRunawaySpawnScenarioStopsOnTheChildAgentRule() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/runaway-spawn.json"))
        let runaway = try #require(export.runaways?.first)
        #expect(runaway.stopped?.rule == "child agents")
        #expect(runaway.checks.first?.childAgents == 3)
        #expect(runaway.parked.map(\.reason) == ["child agents"])
    }

    @Test func theCeilingScenarioStopsOnTheMaximumLength() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/ceiling.json"))
        let runaway = try #require(export.runaways?.first)
        #expect(runaway.stopped?.rule == "maximum length")
        #expect(runaway.checks.count == 11)
        #expect(runaway.parked.map(\.reason) == ["maximum length"])
        #expect(runaway.rules?.first { $0.rule == "maximum turns" }?.status == "40 turns")
    }
}
