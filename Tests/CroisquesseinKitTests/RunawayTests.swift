import CroisquesseinTestSupport
import Foundation
import Testing

@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI or command from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

/// A tool call event, for the pure rule tests.
private func call(_ name: String = "Bash", _ arguments: String = #"{"command":"git status --short"}"#, id: String = "t")
    -> SessionEvent
{
    .toolCall(id: id, name: name, arguments: arguments)
}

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

    static func make(item: String = "S-23") async throws -> Bench {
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

    func adapter(_ stream: URL) -> ClaudeAdapter {
        ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
            environment: [
                "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path, "CROISQUESSEIN_FIXTURE": stream.path,
            ], grace: .seconds(10), policy: .fixture(.claudeCode))
    }

    /// The fixture `lease-status` printing `leases/<fixture>`.
    func lease(_ fixture: String) -> CommandLeaseStatusAdapter {
        CommandLeaseStatusAdapter(
            template: [fixtureBin.appendingPathComponent("lease-status"), Repository.fixture("leases/\(fixture)")]
                .map { CommandVerificationAdapter.quoted($0.standardizedFileURL.path) }.joined(separator: " ")
                + " --repo {worktree}",
            runner: SystemProcessRunner(), clock: clock, home: home)
    }

    func monitor(lease: String? = "idle.json", settings: RunawaySettings = RunawaySettings()) -> RunawayMonitor {
        RunawayMonitor(
            capture: ExitCapture(
                git: repo.git, store: store, clock: clock, settings: CaptureSettings(),
                runFolder: RunFolder(root: runs, startedAt: clock.now)),
            settings: settings, lease: lease.map(self.lease), log: { _ in })
    }

    /// Launches the fake Claude on `stream` in the worktree under `monitor`.
    func supervise(_ stream: URL, monitor: RunawayMonitor) throws -> RunawaySupervision {
        let adapter = adapter(stream)
        let session = try adapter.launch(SessionRequest(item: record.item, prompt: "Keep going.", worktree: worktree))
        return monitor.supervise(
            session, adapter: adapter, worktree: worktree, baseCommit: record.baseCommit, startedAt: clock.now)
    }
}

/// What driving a supervision gave: whether a rule fired, and whether the session ended.
private struct Driven {
    var fired: RunawayStop?
    var ended = false
}

/// Reads `supervision`'s progress and, once the session's first message is in, moves the clock to
/// each check in turn while the check falls within `seconds` of the start; as the scenario
/// runner does. Returns when the session ends or the next check falls beyond `seconds`.
private func drive(_ supervision: RunawaySupervision, clock: ManualClock, for seconds: TimeInterval) async -> Driven {
    let end = clock.now.addingTimeInterval(seconds)
    var driven = Driven()
    var sawMessage = false
    var pending: Date?
    for await progress in supervision.progress {
        switch progress {
        case .message: sawMessage = true
        case .waiting(let until): pending = until
        case .check: break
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

private let initLine = #"{"type":"system","subtype":"init","session_id":"t-23","model":"claude-fixture-1"}"#

/// An assistant line calling Bash with `command`, spending a few tokens.
private func bashLine(_ index: Int, command: String = "git status --short") -> String {
    #"{"type":"assistant","message":{"id":"m\#(index)","content":[{"type":"tool_use","id":"toolu_\#(index)","name":"Bash","input":{"command":"\#(command)"}}],"usage":{"input_tokens":10,"output_tokens":5}}}"#
}

private func textLine(_ text: String, tokens: Bool = true) -> String {
    let usage = tokens ? #","usage":{"input_tokens":200,"output_tokens":30}"# : ""
    return #"{"type":"assistant","message":{"id":"m-text","content":[{"type":"text","text":"\#(text)"}]\#(usage)}}"#
}

private let resultLine = #"{"type":"result","subtype":"success","is_error":false,"result":"Done.","usage":{"input_tokens":100,"output_tokens":20}}"#

private func items(_ ids: [String]) -> [QueueItem] {
    ids.map {
        QueueItem(
            id: $0, title: $0, repository: "fixture", itemClass: .chore, version: "", lane: "", landing: "origin/master")
    }
}

@Suite struct RunawayTests {
    // MARK: - Repetition

    @Test func sixIdenticalToolCallsFireAtTheSixthAndFiveDoNot() {
        var rule = RepetitionRule()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 1...5 {
            #expect(rule.observe(call(id: "t\(index)"), at: start) == nil, "call \(index)")
            #expect(rule.observe(.toolResult(id: "t\(index)", isError: false, output: ""), at: start) == nil)
            #expect(rule.observe(.message("Checking again."), at: start) == nil)
        }
        let stop = rule.observe(call(id: "t6"), at: start)
        #expect(stop?.rule == "repetition")
        #expect(stop?.detail.contains("6 times in a row") == true)
        #expect(stop?.detail.contains(#"Bash {"command":"git status --short"}"#) == true)
    }

    @Test func aDifferentArgumentOrNameResetsTheCount() {
        var rule = RepetitionRule()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for _ in 1...5 { #expect(rule.observe(call(), at: now) == nil) }
        #expect(rule.observe(call("Bash", #"{"command":"git diff"}"#), at: now) == nil)
        #expect(rule.count == 1)
        for _ in 1...4 { #expect(rule.observe(call(), at: now) == nil) }
        #expect(rule.observe(call("Read", #"{"command":"git status --short"}"#), at: now) == nil)
        for _ in 1...5 { #expect(rule.observe(call(), at: now) == nil) }
        #expect(rule.observe(call(), at: now)?.rule == "repetition")
    }

    // MARK: - No progress

    @Test func fifteenQuietMinutesWithTokensRisingAndAnIdleLeaseFire() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var rule = NoProgressRule(start: start, content: "tree-a")
        for minute in 1...14 {
            #expect(rule.check(at: start + Double(minute * 60), content: "tree-a", tokens: minute * 100, lease: .read([]))
                == nil, "minute \(minute)")
        }
        let stop = rule.check(at: start + 900, content: "tree-a", tokens: 1500, lease: .read([]))
        #expect(stop?.rule == "no progress")
        #expect(stop?.at == start + 900)
        #expect(stop?.detail.contains("unchanged for 15 minutes while 1500 tokens were spent") == true)
    }

    @Test func aLeaseWaitedOnOrHeldKeepsAQuietSessionRunning() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let waiting = LeaseStatus.read([Lease(kind: "build", state: .waiting)])
        var rule = NoProgressRule(start: start, content: "tree-a")
        for minute in 1...20 {
            #expect(rule.check(at: start + Double(minute * 60), content: "tree-a", tokens: minute * 100, lease: waiting)
                == nil, "minute \(minute)")
        }
        var held = NoProgressRule(start: start, content: "tree-a")
        for minute in 1...20 {
            #expect(held.check(
                at: start + Double(minute * 60), content: "tree-a", tokens: minute * 100,
                lease: .read([Lease(kind: "ui-gate", state: .holding)])) == nil)
        }
    }

    @Test func unchangedContentWithNoTokensSpentDoesNotFire() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var rule = NoProgressRule(start: start, content: "tree-a", tokens: 400)
        for minute in 1...30 {
            #expect(rule.check(at: start + Double(minute * 60), content: "tree-a", tokens: 400, lease: .read([])) == nil)
        }
    }

    @Test func aContentChangeOrAFailedLeaseReadStopsTheRuleFiring() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var rule = NoProgressRule(start: start, content: "tree-a")
        #expect(rule.check(at: start + 600, content: "tree-b", tokens: 100, lease: .read([])) == nil)
        #expect(rule.since == start + 600)
        #expect(rule.check(at: start + 1440, content: "tree-b", tokens: 900, lease: .read([])) == nil, "14 minutes")
        #expect(rule.check(at: start + 1500, content: "tree-b", tokens: 900, lease: .failed("exited 2")) == nil)
        #expect(rule.check(at: start + 1500, content: nil, tokens: 900, lease: .read([])) == nil)
        #expect(rule.check(at: start + 1500, content: "tree-b", tokens: 900, lease: .notSet)?.rule == "no progress",
                "with no lease command there is no lease to wait on")
    }

    // MARK: - Sessions

    @Test func aSessionRepeatingOneToolCallSixTimesIsStoppedSnapshottedAndParkedWithTheRuleNamed() async throws {
        let bench = try await Bench.make(item: "S-930")
        try bench.repo.write("WIP.md", "Half done.\n", in: bench.worktree)
        let supervision = try bench.supervise(
            Repository.fixture("streams/runaway-repeat.jsonl"), monitor: bench.monitor())
        let driven = await drive(supervision, clock: bench.clock, for: 60)
        let outcome = try await supervision.outcome()

        #expect(driven.fired?.rule == "repetition")
        #expect(outcome.stop?.detail.contains("6 times in a row") == true)
        #expect(outcome.stopReport?.steps.map(\.step) == ["interrupt", "exited", "verification stop"])
        #expect(outcome.record.exit == .killed)
        #expect(outcome.record.runaway == outcome.stop)
        let snapshot = try #require(try await Snapshotter(git: bench.repo.git, clock: bench.clock)
            .latest("S-930", in: bench.worktree))
        let files = try await bench.repo.git.run(["ls-tree", "-r", "--name-only", snapshot], in: bench.worktree)
        #expect(files.contains("WIP.md"), "the stopped session's work is in its snapshot")
        let parked = try await bench.store.parkedItems(item: "S-930")
        #expect(parked == [ParkedItem(
            item: "S-930", reason: "repetition", detail: outcome.stop?.detail ?? "", account: .claudeCode,
            snapshot: snapshot, folder: outcome.record.folder, parkedAt: bench.clock.now)])
        #expect(outcome.parked == parked.first)
    }

    @Test func aParkedItemIsNotOfferedAgainAsEligible() async throws {
        let bench = try await Bench.make(item: "S-930")
        let supervision = try bench.supervise(
            Repository.fixture("streams/runaway-repeat.jsonl"), monitor: bench.monitor())
        _ = await drive(supervision, clock: bench.clock, for: 60)
        _ = try await supervision.outcome()

        let order = Order.decide(items(["S-930", "S-931"]), currentVersion: nil, parked: try await bench.store.parkedReasons())
        #expect(order.eligible == ["S-931"])
        #expect(order.next?.id == "S-931")
        #expect(order.skip("S-930")?.reasons == [SkipReason(.parked, ["repetition"])])
        #expect(order.skip("S-930")?.description == "S-930: parked: repetition")
        #expect(Order.decide(items(["S-930"]), currentVersion: nil).eligible == ["S-930"], "only a park skips it")
    }

    @Test func fiveIdenticalToolCallsLetTheSessionComplete() async throws {
        let bench = try await Bench.make()
        let stream = try bench.stream([initLine] + (1...5).map { bashLine($0) } + [textLine("Done."), resultLine])
        let supervision = try bench.supervise(stream, monitor: bench.monitor())
        let driven = await drive(supervision, clock: bench.clock, for: 60)
        let outcome = try await supervision.outcome()

        #expect(driven.fired == nil)
        #expect(outcome.stop == nil)
        #expect(outcome.stopReport == nil)
        #expect(outcome.record.exit == .completed)
        #expect(outcome.record.runaway == nil)
        #expect(try await bench.store.parkedItems().isEmpty)
    }

    @Test func fifteenQuietMinutesWithTokensSpentAndAnIdleLeaseStopTheSession() async throws {
        let bench = try await Bench.make()
        let start = bench.clock.now
        let supervision = try bench.supervise(
            Repository.fixture("streams/lease-wait.jsonl"), monitor: bench.monitor(lease: "idle.json"))
        let driven = await drive(supervision, clock: bench.clock, for: 1200)
        let outcome = try await supervision.outcome()

        #expect(driven.fired?.rule == "no progress")
        #expect(outcome.stop?.at == start + 900)
        #expect(outcome.checks.count == 15)
        #expect(outcome.checks.last?.fired == "no progress")
        #expect(outcome.checks.allSatisfy { $0.lease == "none" && $0.contentChanged == false })
        #expect(outcome.record.lease == LeaseRecord(use: .none, leases: [], at: start + 60))
        #expect(try await bench.store.parkedItems(item: "S-23").map(\.reason) == ["no progress"])
    }

    /// B-14: Claude Code in print mode reports a successful turn while a background command still
    /// runs, and exits 0 when the clean stop interrupts it. A session a rule stopped is recorded as
    /// `killed`, never `completed`; any other end keeps the adapter's own classification.
    @Test func aRuleStopIsRecordedAsKilledEvenAfterASuccessfulTurnAndExitZero() async throws {
        let bench = try await Bench.make()
        let adapter = bench.adapter(try bench.stream([initLine]))
        let events: [SessionEvent] = [
            .result(isError: false, text: "Waiting for the before-fix run to finish."), .exit(SessionExit(status: 0)),
        ]
        let stop = RunawayStop(rule: NoProgressRule.name, at: bench.clock.now, detail: "quiet")

        #expect(RunawaySupervision.exitClass(events, adapter: adapter, stopRequested: true, fired: stop) == .killed)
        #expect(RunawaySupervision.exitClass(events, adapter: adapter, stopRequested: true, fired: nil) == .completed)
        #expect(RunawaySupervision.exitClass(events, adapter: adapter, stopRequested: false, fired: nil) == .completed)
    }

    @Test func twentyMinutesWaitingOnTheBuildLeaseKeepTheSessionRunning() async throws {
        let bench = try await Bench.make()
        let start = bench.clock.now
        let supervision = try bench.supervise(
            Repository.fixture("streams/lease-wait.jsonl"), monitor: bench.monitor(lease: "waiting.json"))
        let driven = await drive(supervision, clock: bench.clock, for: 1200)
        #expect(driven.fired == nil)
        #expect(!driven.ended, "still running after 20 minutes")
        #expect(bench.clock.now == start + 1200)
        await supervision.stop()
        let outcome = try await supervision.outcome()

        #expect(outcome.stop == nil)
        #expect(outcome.checks.count == 20)
        #expect(outcome.checks.allSatisfy { $0.lease == "waited on" && $0.fired == nil })
        #expect(outcome.record.lease?.use == .waitedOn)
        #expect(outcome.record.lease?.leases == [Lease(
            kind: "build", state: .waiting, label: "S-931", since: ISO8601DateFormatter().date(
                from: "2026-12-10T12:00:30Z"))])
        #expect(try await bench.store.parkedItems().isEmpty, "a stop outside the rules parks nothing")
        let calls = try String(contentsOf: bench.home.appendingPathComponent("lease-status.log"), encoding: .utf8)
            .split(separator: "\n")
        #expect(calls.count == 20)
        #expect(calls.allSatisfy { $0.hasSuffix("--repo \(bench.worktree.path)") })
    }

    @Test func unchangedContentWithNoTokensSpentKeepsTheSessionRunning() async throws {
        let bench = try await Bench.make()
        let stream = try bench.stream([initLine, textLine("Thinking.", tokens: false), "#hang"])
        let supervision = try bench.supervise(stream, monitor: bench.monitor(lease: "idle.json"))
        let driven = await drive(supervision, clock: bench.clock, for: 1200)
        #expect(driven.fired == nil)
        #expect(!driven.ended)
        await supervision.stop()
        let outcome = try await supervision.outcome()
        #expect(outcome.stop == nil)
        #expect(outcome.checks.count == 20)
        #expect(outcome.checks.allSatisfy { $0.tokens == 0 })
    }

    @Test func aContentChangeStartsTheQuietPeriodAgain() async throws {
        let bench = try await Bench.make()
        let start = bench.clock.now
        let supervision = try bench.supervise(
            Repository.fixture("streams/lease-wait.jsonl"), monitor: bench.monitor(lease: "idle.json"))
        var sawMessage = false
        var pending: Date?
        var fired: RunawayStop?
        watching: for await progress in supervision.progress {
            switch progress {
            case .message: sawMessage = true
            case .waiting(let until): pending = until
            case .fired(let stop):
                fired = stop
                break watching
            case .check: break
            case .ended: break watching
            }
            guard sawMessage, let until = pending else { continue }
            if until > start + 1440 { break }
            pending = nil
            // Ten minutes in the agent edits a file, so 15 minutes from the start is no longer quiet.
            if until == start + 600 { try bench.repo.write("PROGRESS.md", "Step one.\n", in: bench.worktree) }
            bench.clock.advance(to: until)
        }
        await supervision.stop()
        let outcome = try await supervision.outcome()
        #expect(fired == nil, "quiet for 14 minutes since the edit, not 15")
        #expect(outcome.checks.filter { $0.contentChanged == true }.map(\.at) == [start + 600])
        #expect(outcome.checks.last?.at == start + 1440)
        #expect(outcome.checks.last?.quietSeconds == 840)
    }

    @Test func theSessionRecordHoldsTheLeaseItHeld() async throws {
        let bench = try await Bench.make()
        let supervision = try bench.supervise(
            Repository.fixture("streams/lease-wait.jsonl"), monitor: bench.monitor(lease: "holding.json"))
        _ = await drive(supervision, clock: bench.clock, for: 180)
        await supervision.stop()
        let outcome = try await supervision.outcome()

        let lease = try #require(outcome.record.lease)
        #expect(lease.use == .held)
        #expect(lease.leases.map(\.kind) == ["build", "ui-gate"])
        #expect(lease.leases.map(\.state) == [.holding, .waiting])
        let stored = try await bench.store.sessions(item: "S-23")
        #expect(stored.last?.lease == lease)
        let folder = try #require(outcome.record.folder)
        let json = try String(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent("session.json"), encoding: .utf8)
        #expect(json.contains(#""use" : "held""#))
    }

    @Test func withNoLeaseCommandTheRecordReadsNotRead() async throws {
        let bench = try await Bench.make()
        let supervision = try bench.supervise(
            Repository.fixture("streams/lease-wait.jsonl"), monitor: bench.monitor(lease: nil))
        let driven = await drive(supervision, clock: bench.clock, for: 1200)
        let outcome = try await supervision.outcome()
        #expect(driven.fired?.rule == "no progress", "no command means no lease to wait on")
        #expect(outcome.record.lease == LeaseRecord(use: .notRead))
        #expect(outcome.checks.first?.lease == "not set")
    }

    // MARK: - Lease status command

    @Test func theLeaseCommandsFixturesReadAsIdleWaitingAndHolding() async throws {
        let bench = try await Bench.make()
        #expect(await bench.lease("idle.json").status(worktree: bench.worktree) == .read([]))
        #expect(await bench.lease("waiting.json").status(worktree: bench.worktree).use == .waitedOn)
        #expect(await bench.lease("holding.json").status(worktree: bench.worktree).use == .held)
        let none = CommandLeaseStatusAdapter(template: "  ", runner: SystemProcessRunner(), clock: bench.clock, home: bench.home)
        #expect(await none.status(worktree: bench.worktree) == .notSet)
    }

    @Test func theLeaseCommandGetsTheWorktreeQuotedAndAFailureIsNoReading() async throws {
        let bench = try await Bench.make()
        let odd = bench.repo.folder.appendingPathComponent("work tree's", isDirectory: true)
        try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
        let adapter = bench.lease("idle.json")
        #expect(adapter.command(for: odd).hasSuffix(#"--repo '\#(bench.repo.folder.path)/work tree'\''s'"#))
        #expect(await adapter.status(worktree: odd) == .read([]))
        let log = try String(contentsOf: bench.home.appendingPathComponent("lease-status.log"), encoding: .utf8)
        #expect(log.hasSuffix("--repo \(odd.path)\n"))

        let failing = CommandLeaseStatusAdapter(
            template: CommandVerificationAdapter.quoted(fixtureBin.appendingPathComponent("lease-status").path)
                + " /no/such/file.json",
            runner: SystemProcessRunner(), clock: bench.clock, home: bench.home)
        guard case .failed(let reason) = await failing.status(worktree: odd) else {
            Issue.record("a failing command is no reading")
            return
        }
        #expect(reason.contains("exited 66"))
        #expect(LeaseStatus.failed(reason).use == .notRead)
    }

    @Test func leaseOutputThatCannotBeReadIsRefusedWhole() {
        #expect(CommandLeaseStatusAdapter.parse("not json") == .failure(.unreadable(
            "not JSON: The given data was not valid JSON.")))
        guard case .failure(.unreadable(let newer)) = CommandLeaseStatusAdapter.parse(#"{"format":2,"leases":[]}"#) else {
            Issue.record("a newer format is unreadable")
            return
        }
        #expect(newer == "format 2 is newer than the 1 this build reads")
        guard case .failure(.unreadable(let state)) = CommandLeaseStatusAdapter.parse(
            #"{"format":1,"leases":[{"kind":"build","state":"queued"}]}"#)
        else {
            Issue.record("an unknown state is unreadable")
            return
        }
        #expect(state.hasPrefix("leases.0.state"))
    }

    // MARK: - Settings and store

    @Test func runawaySettingsDefaultToSpecsThresholdsAndRoundTripThroughTheStore() async throws {
        let bench = try await Bench.make()
        #expect(try await bench.store.runawaySettings() == RunawaySettings(
            noProgressMinutes: 15, repeatLimit: 5, leaseStatusCommand: ""))
        let settings = RunawaySettings(noProgressMinutes: 30, repeatLimit: 8, leaseStatusCommand: "lease-status {worktree}")
        try await bench.store.setRunawaySettings(settings)
        #expect(try await bench.store.runawaySettings() == settings)
        let older = try JSONDecoder().decode(RunawaySettings.self, from: Data(#"{"repeatLimit":3}"#.utf8))
        #expect(older == RunawaySettings(noProgressMinutes: 15, repeatLimit: 3))
        #expect(RunawaySettings(noProgressMinutes: 0).quiet == 60)
    }

    @Test func aSettingsRepeatLimitIsTheOneTheMonitorUses() async throws {
        let bench = try await Bench.make()
        let stream = try bench.stream([initLine] + (1...3).map { bashLine($0) } + [textLine("Again."), "#hang"])
        let supervision = try bench.supervise(stream, monitor: bench.monitor(settings: RunawaySettings(repeatLimit: 2)))
        let driven = await drive(supervision, clock: bench.clock, for: 60)
        _ = try await supervision.outcome()
        #expect(driven.fired?.detail.contains("3 times in a row, more than the 2 allowed") == true)
    }

    // MARK: - Scenarios

    @Test func theRunawayRepeatScenarioStopsParksAndNamesTheRule() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/runaway-repeat.json"))
        let runaway = try #require(export.runaways?.first)
        #expect(runaway.item == "S-930")
        #expect(runaway.stopped?.rule == "repetition")
        #expect(!runaway.stillRunning)
        #expect(runaway.exit == .killed)
        #expect(runaway.parked.map(\.reason) == ["repetition"])
        #expect(runaway.order.skip("S-930")?.reasons == [SkipReason(.parked, ["repetition"])])
        #expect(runaway.order.eligible == ["S-999"])
        #expect(export.captures?.first?.stored.runaway?.rule == "repetition")
        #expect(export.sessions.first?.toolCalls.count == 6)
    }

    @Test func theLeaseWaitScenarioKeepsTheSessionRunning() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/lease-wait.json"))
        let runaway = try #require(export.runaways?.first)
        #expect(runaway.item == "S-931")
        #expect(runaway.stopped == nil)
        #expect(runaway.stillRunning)
        #expect(runaway.checks.count == 20)
        #expect(runaway.checks.allSatisfy { $0.lease == "waited on" })
        #expect(runaway.lease?.use == .waitedOn)
        #expect(runaway.parked.isEmpty)
        #expect(runaway.order.eligible == ["S-931", "S-999"])
        #expect(export.steps.last?.step == "supervise 1200s")
    }
}
