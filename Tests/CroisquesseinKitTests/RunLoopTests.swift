import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL
private let noon = try! Date("2026-12-10T12:00:00Z", strategy: .iso8601)

/// `text` quoted for `/bin/sh`.
private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// A usage source that gives, at its `n`th read, the `n`th of `percents` for its five-hour window
/// (the last one once they run out), observed at the clock's now.
private actor ScriptedUsage: UsageSource {
    nonisolated let provider: Provider
    private let percents: [Double]
    private let clock: ManualClock
    private var reads = 0

    init(_ provider: Provider, _ percents: [Double], clock: ManualClock) {
        self.provider = provider
        self.percents = percents
        self.clock = clock
    }

    func read() async -> UsageRead {
        let used = percents[min(reads, percents.count - 1)]
        reads += 1
        return .snapshot(UsageSnapshot(provider: provider, source: .reported, observedAt: clock.now, windows: [
            UsageWindow(kind: .fiveHour, usedPercent: used, resetsAt: noon.addingTimeInterval(5 * 3600)),
        ]))
    }
}

/// An adapter whose every session takes `duration` on the clock before it starts streaming.
private struct TimedAdapter: AgentAdapter {
    let base: any AgentAdapter
    let clock: ManualClock
    let duration: Duration

    var provider: Provider { base.provider }
    var limitPatterns: LimitPatterns { base.limitPatterns }
    func arguments(for request: SessionRequest) -> [String] { base.arguments(for: request) }
    func launch(_ request: SessionRequest) throws -> AgentSession {
        clock.advance(by: duration)
        return try base.launch(request)
    }
    func canaryArguments() -> [String] { base.canaryArguments() }
    func canary(in folder: URL) throws -> AgentSession { try base.canary(in: folder) }
    func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass {
        base.classifyExit(events, stopRequested: stopRequested)
    }
    func stop(_ session: AgentSession) async -> StopReport { await base.stop(session) }
    func readUsage() async -> UsageSnapshot? { await base.readUsage() }
}

/// A repository, a store whose accounts have both passed their canary, both fake CLIs, a work
/// source over a queue file the test may rewrite, and a run folder, on one `ManualClock` at noon.
struct RunLoopBench {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let runFolder: RunFolder
    /// The queue file the work source's command prints.
    let queueFile: URL

    var home: URL { repo.folder.appendingPathComponent("home", isDirectory: true) }

    static func make(
        queue: String = "queues/unattended.json", order: AccountOrder = .standard
    ) async throws -> RunLoopBench {
        let repo = try await TempRepo.make()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let value = CanaryValue("cq-current")
        for provider in Provider.allCases {
            try await store.recordCanaryRender(value, for: provider, at: noon - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: noon - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        try await store.setPromptSettings(PromptSettings(templates: [.slice: "Run /do-slice {id} ({title})."]))
        try await store.setAccountOrder(order)
        let queueFile = repo.folder.appendingPathComponent("queue.json")
        try FileManager.default.copyItem(at: Repository.fixture(queue), to: queueFile)
        return RunLoopBench(
            repo: repo, clock: ManualClock(now: noon), store: store,
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: noon),
            queueFile: queueFile)
    }

    func environment(_ stream: String) -> [String: String] {
        [
            "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
            "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/\(stream)").path,
        ]
    }

    /// The fake Claude Code and Codex, replaying `claude` and `codex`; each session takes `duration`.
    func adapters(
        claude: String = "claude-landed.jsonl", codex: String = "codex-landed.jsonl", duration: Duration = .zero
    ) -> [any AgentAdapter] {
        let real: [any AgentAdapter] = [
            ClaudeAdapter(
                executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
                environment: environment(claude), policy: .fixture(.claudeCode)),
            CodexAdapter(
                executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
                environment: environment(codex), policy: .fixture(.codex)),
        ]
        return real.map { TimedAdapter(base: $0, clock: clock, duration: duration) }
    }

    /// A run whose waits move the clock straight to the time waited for.
    func loop(
        _ bound: RunBound, adapters: [any AgentAdapter]? = nil, usage: [any UsageSource] = [],
        mode: RunMode = .unattended, decisionsCommand: String = "",
        remoteCIState: (@Sendable () async -> RemoteCIState)? = nil, plan: StagePlan? = nil
    ) async throws -> UnattendedRun {
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: "\(quoted(fixtureBin.appendingPathComponent("queue").path)) "
                + quoted(queueFile.path), decisionsCommand: decisionsCommand),
            runner: SystemProcessRunner(), clock: clock, home: home)
        let clone = repo.clone
        var dispatcher = Dispatcher(
            store: store, ledger: try await Ledger(store: store, sources: usage, probes: [], clock: clock),
            workSource: source,
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: adapters ?? self.adapters(), checkout: { _ in clone }, runFolder: runFolder, clock: clock,
            remoteCIState: remoteCIState)
        if let plan { dispatcher.stagePlan = { _ in plan } }
        let clock = clock
        return UnattendedRun(
            dispatcher: dispatcher, git: repo.git, bound: bound, home: home, sleep: { clock.advance(to: $0) }, mode: mode)
    }

    /// Rewrites the queue file with the rows of `fixture` whose ids are in `ids`, in that order.
    func writeQueue(
        _ ids: [String], from fixture: String = "queues/unattended.json", waits: [String: [String]] = [:],
        repositories: [String: String] = [:]
    ) throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: Repository.fixture(fixture))) as? [String: Any])
        let rows = try #require(object["items"] as? [[String: Any]])
        object["items"] = ids.compactMap { id -> [String: Any]? in
            guard var row = rows.first(where: { $0["id"] as? String == id }) else { return nil }
            if let waiting = waits[id] { row["waitsOnItems"] = waiting }
            if let repository = repositories[id] { row["repository"] = repository }
            return row
        }
        try JSONSerialization.data(withJSONObject: object).write(to: queueFile)
    }
}

/// One test at a time: each runs fake CLIs and git, and the suite beside time-limited ones (`ConfigPipelineTests`)
/// must not crowd them on CI's runner.
@Suite(.serialized) struct RunLoopTests {

    @Test func stubbornFailuresParkOnceAndAChangedCandidateCarriesBothLogs() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/tier-escalation.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let scenario = try decoder.decode(Scenario.self, from: Data(contentsOf: Repository.fixture("scenarios/tier-escalation.json")))
        try await bench.store.setWorkerSettings(try #require(scenario.workerSettings))
        let adapter = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: bench.clock,
            environment: bench.environment("codex-stubborn.jsonl"), cliVersion: "0.173.0", policy: .fixture(.codex))
        let loop = try await bench.loop(.items(3), adapters: [adapter])
        guard case .took(let first) = try await loop.next(), case .took(let second) = try await loop.next() else {
            Issue.record("expected both attempts")
            return
        }
        #expect(first.step == "marked")
        #expect(second.step == "park")
        let brief = try String(contentsOf: bench.runFolder.url.appendingPathComponent(second.briefFile), encoding: .utf8)
        #expect(brief.contains("Previous failed approach"))
        let firstFolder = try #require(first.sessions.last?.folder)
        #expect(brief.contains(firstFolder + "/last-output.txt"))
        let dispatcher = await loop.dispatcher
        let queue = try #require(await dispatcher.workSource?.state)
        let row = try #require(queue.items.first)
        #expect(try await bench.store.tierFailures(item: row.id, repository: row.repository, tier: 1).count == 2)
        #expect(try await bench.store.itemOverride(item: row.id, repository: row.repository).tier == 2)
        #expect(try await bench.store.decisions(item: row.id).filter { $0.kind == .park }.count == 1)
        let refused = try await dispatcher.dispatch(item: row, account: .codex, reason: .byHand)
        #expect(refused.refusals.contains(.worker(FailedApproach.reason)))
        #expect(try await bench.store.leaseCount(item: row.id, repository: row.repository) == 2)

        let reopened = try Store(folder: bench.repo.folder.appendingPathComponent("store", isDirectory: true))
        #expect(try await reopened.parkedItems(item: row.id).count == 1)
        let inbox = Inbox(store: reopened, git: bench.repo.git)
        let entries = try await inbox.state(queue: queue).entries
        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        #expect(entry.reason.contains("Greeting: error: missing name"))
        #expect(entry.lastOutput?.contains("missing name") == true)
        let worktree = try #require(second.sessions.last?.worktree)
        try "new input".write(to: URL(fileURLWithPath: worktree).appendingPathComponent("README.md"),
                              atomically: true, encoding: .utf8)
        let command = WorkSourceCommand(runner: SystemProcessRunner(), clock: bench.clock, home: bench.home)
        let actions = InboxActions(inbox: inbox, tool: DecisionToolAdapter(command: command), clock: bench.clock)
        try await actions.perform(.requeue, entryID: entry.id, queue: queue, settings: WorkSourceSettings())
        guard case .took(let third) = try await loop.next() else { Issue.record("not requeued"); return }
        let next = try String(contentsOf: bench.runFolder.url.appendingPathComponent(third.briefFile), encoding: .utf8)
        print("Changed candidate brief", next.components(separatedBy: "## Repeated failed approach").last ?? "")
        #expect(next.contains("Repeated failed approach"))
        #expect(next.components(separatedBy: "/last-output.txt").count == 3)
        #expect(next.contains("new hypothesis"))
        #expect(third.step == "marked")
        #expect(try await reopened.parkedItems(item: row.id).isEmpty)
        let attempts = try await reopened.attempts()
        #expect(attempts.map { $0.identity.worker?.inputs.choice.model } == ["fixture-small", "fixture-large", "fixture-large"])
        #expect(attempts.last?.lockedDefault == true)
        let stop = try await loop.run()
        #expect(stop.kind == .bound && stop.taken == 3)
    }

    @Test func aThreeItemQueueWithBoundTwoTakesExactlyTwoItemsThenStopsNamingTheBound() async throws {
        let bench = try await RunLoopBench.make()
        let loop = try await bench.loop(.items(2))
        let stop = try await loop.run()
        #expect(stop.kind == .bound)
        #expect(stop.reason == "the bound is reached: 2 of 2 items taken")
        #expect(stop.taken == 2)
        let items = await loop.items
        #expect(items.map(\.item) == ["S-901", "S-902"])
        #expect(items.map(\.step) == ["closed", "closed"])
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
        #expect(try await bench.store.decisions(item: "S-903").isEmpty)
        // Once stopped, a run stays stopped.
        #expect(try await loop.next() == .stopped(stop))
        let runs = try await bench.store.runs()
        #expect(runs.count == 1)
        #expect(runs.first?.run == bench.runFolder.url.lastPathComponent)
        #expect(runs.first?.bound == .items(2))
        #expect(runs.first?.stop == stop)
        #expect(try await bench.store.runItems(run: await loop.run).map(\.item) == ["S-901", "S-902"])
    }

    @Test func withFixtureUsageMakingEachAccountCheaperInTurnTheTwoItemsRunOnDifferentAccounts() async throws {
        let bench = try await RunLoopBench.make(order: AccountOrder(places: [.claudeCode: 1, .codex: 1]))
        let usage: [any UsageSource] = [
            ScriptedUsage(.claudeCode, [20, 60], clock: bench.clock), ScriptedUsage(.codex, [60, 20], clock: bench.clock),
        ]
        let loop = try await bench.loop(.items(2), usage: usage)
        guard case .took(let first) = try await loop.next() else { Issue.record("no first item"); return }
        bench.clock.advance(by: .seconds(60))
        guard case .took(let second) = try await loop.next() else { Issue.record("no second item"); return }
        #expect(first.accounts == [.claudeCode])
        #expect(second.accounts == [.codex])
        let dispatches = try await bench.store.decisions().filter { $0.kind == .dispatch }
        #expect(dispatches.map(\.account) == [.claudeCode, .codex])
        #expect(dispatches[0].reason.contains("Codex passed over: tied in the cost order with 40% of its tightest window left, against 80%"))
        #expect(dispatches[1].reason.contains("Claude Code passed over: tied in the cost order with 40% of its tightest window left, against 80%"))
    }

    @Test func everyDispatchOutcomeAndStopIsInTheDecisionLogAndTheRunsLedgerWithItsReason() async throws {
        let bench = try await RunLoopBench.make()
        let loop = try await bench.loop(.items(2))
        try await loop.run()
        let run = await loop.run
        let decisions = try await bench.store.decisions()
        #expect(decisions.map(\.kind) == [.dispatch, .outcome, .dispatch, .outcome, .stop])
        #expect(decisions.map(\.item) == ["S-901", "S-901", "S-902", "S-902", run])
        #expect(decisions.allSatisfy { $0.run == run && !$0.reason.isEmpty && $0.inputs != nil })
        #expect(decisions[0].line
            == "S-901 → Codex, tier 1, cheapest eligible in the cost order; Claude Code passed over: later in the cost order")
        // An outcome reads as the step taken on it; the stop, under the run's name, as its reason.
        #expect(decisions[1].line == "S-901: landed → closed (origin/master..HEAD counts 0 after a fetch)")
        #expect(decisions[1].account == nil && decisions[1].inputs?.item.id == "S-901")
        #expect(decisions[4].line == "\(run): the bound is reached: 2 of 2 items taken")
        #expect(decisions[4].inputs?.queue?.rows.map(\.id) == ["S-901", "S-902", "S-903"])
        #expect(try await bench.store.decisions(item: run).map(\.kind) == [.stop])
        // The run folder's log holds the same decisions, in the same order.
        #expect(try DecisionLog.read(runFolder: bench.runFolder.url) == decisions)
        let ledger = try RunFolder.ledger(runFolder: bench.runFolder.url)
        #expect(ledger.allSatisfy { !$0.reason.isEmpty })
        #expect(ledger[0].outcomes == ["S-901: landed → closed (origin/master..HEAD counts 0 after a fetch)"])
        #expect(ledger[1].outcomes == ["S-902: landed → closed (origin/master..HEAD counts 0 after a fetch)"])
        #expect(ledger[2].item == nil)
        #expect(ledger[2].reason == "the bound is reached: 2 of 2 items taken")
        #expect(try await bench.store.latestOutcome(item: "S-901")?.step == .closed)
        let items = try await bench.store.runItems(run: await loop.run)
        #expect(items.map(\.reason) == Array(repeating: "origin/master..HEAD counts 0 after a fetch", count: 2))
    }

    @Test func theRunFolderHoldsTheLedgerAndEachItemsBriefAndReceipt() async throws {
        let bench = try await RunLoopBench.make()
        let loop = try await bench.loop(.items(2))
        try await loop.run()
        let ledger = try RunFolder.ledger(runFolder: bench.runFolder.url)
        #expect(ledger.map(\.item) == ["S-901", "S-902", nil])
        #expect(ledger.map(\.step) == ["closed", "closed", "stopped"])
        #expect(ledger.last?.reason == "the bound is reached: 2 of 2 items taken")
        for entry in ledger.dropLast() {
            let item = try #require(entry.item)
            #expect(entry.accounts == [.codex])
            #expect(entry.brief == "\(item)/brief-1.md")
            let brief = try String(
                contentsOf: bench.runFolder.url.appendingPathComponent(try #require(entry.brief)), encoding: .utf8)
            #expect(brief.hasPrefix("Run /do-slice \(item) ("))
            #expect(entry.sessions.count == 1)
            let receipt = try String(
                contentsOf: bench.runFolder.url.appendingPathComponent(entry.sessions[0])
                    .appendingPathComponent(RunFolder.receiptFile),
                encoding: .utf8)
            #expect(receipt.contains("Outcome: landed"))
            #expect(entry.exit == "completed")
        }
    }

    @Test func aQueueChangedBetweenItemsIsHonouredAtTheNextBoundary() async throws {
        let bench = try await RunLoopBench.make()
        let loop = try await bench.loop(.items(3))
        guard case .took(let first) = try await loop.next() else { Issue.record("no first item"); return }
        #expect(first.item == "S-901")
        // Between items the work source drops S-902 and ranks S-903 first.
        try bench.writeQueue(["S-903", "S-901"])
        guard case .took(let second) = try await loop.next() else { Issue.record("no second item"); return }
        #expect(second.item == "S-903")
        guard case .stopped(let stop) = try await loop.next() else { Issue.record("not stopped"); return }
        #expect(stop.kind == .nothingEligible)
        #expect(stop.reason == "nothing eligible: no row of the queue is left to take")
        #expect(try await bench.store.decisions(item: "S-902").isEmpty)
    }

    @Test func aWallClockBoundStopsTheRunAtTheBoundaryAfterItPassesNeverMidItem() async throws {
        let bench = try await RunLoopBench.make()
        let deadline = noon.addingTimeInterval(30 * 60)
        // Each session takes 40 minutes, so the bound passes while the first item runs.
        let loop = try await bench.loop(.until(deadline), adapters: bench.adapters(duration: .seconds(40 * 60)))
        let stop = try await loop.run()
        let items = await loop.items
        #expect(items.map(\.item) == ["S-901"])
        #expect(items.first?.step == "closed")
        #expect(items.first?.sessions.first?.exit == .completed)
        #expect(stop.kind == .bound)
        #expect(stop.at == noon.addingTimeInterval(40 * 60))
        #expect(stop.reason == "the bound is reached: 2026-12-10T12:40:00Z is past 2026-12-10T12:30:00Z after 1 item")
    }

    @Test func aStopAtALimitIsHandedOffWhereTheResumePolicySays() async throws {
        let bench = try await RunLoopBench.make(order: AccountOrder(places: [.claudeCode: 1, .codex: 2]))
        // S-902 waits on S-901, so S-901 blocks others and resumes at once on Codex.
        try bench.writeQueue(["S-901", "S-902"], waits: ["S-902": ["S-901"]])
        let loop = try await bench.loop(.items(1), adapters: bench.adapters(claude: "claude-limit.jsonl"))
        try await loop.run()
        let item = try #require(await loop.items.first)
        #expect(item.accounts == [.claudeCode, .codex])
        #expect(item.sessions.map(\.exit.name) == ["limit reached", "completed"])
        #expect(item.step == "closed")
        #expect(try await bench.store.handoffCount(item: "S-901") == 1)
        #expect(item.resumes.count == 1)
        let handoff = try #require(try await bench.store.handoffs(item: item.item).first)
        let delta = try String(contentsOfFile: handoff.bundleFile, encoding: .utf8)
        let history = try await bench.store.attempts()
        let first = try #require(history.first)
        #expect(delta.contains("bound 1 item"))
        #expect(delta.contains("Locked default: false"))
        #expect(delta.contains(first.evidence))
        #expect(delta.contains("Next: continue the unfinished single work"))
        #expect(delta.contains(WorktreeManager.branch(for: item.item)))
        #expect(history.last?.identity.previous == first.identity.execution)
        #expect(item.sessions.first?.snapshot == handoff.snapshot)
        #expect(item.resumes.first?.hasPrefix("S-901: resume on codex (blocks S-902") == true)
        // The hand-off is in the decision log, to the account handed to, between dispatch and outcome.
        let decisions = try await bench.store.decisions(item: "S-901")
        #expect(decisions.map(\.kind) == [.dispatch, .resume, .outcome])
        #expect(decisions[1].account == .codex)
        #expect(decisions[1].line.hasPrefix("S-901 → Codex, handed off from Claude Code: blocks S-902"))
        let entry = try #require(try RunFolder.ledger(runFolder: bench.runFolder.url).first)
        #expect(entry.accounts == [.claudeCode, .codex])
        #expect(entry.resumes == item.resumes)
        #expect(entry.sessions.count == 2)
    }

    @Test func aStopAtALimitTheResumePolicyHoldsIsLoggedAsItsWait() async throws {
        let bench = try await RunLoopBench.make(order: AccountOrder(places: [.claudeCode: 1, .codex: 2]))
        // Nothing waits on S-901, so it waits for its own account rather than handing off.
        try bench.writeQueue(["S-901"])
        let loop = try await bench.loop(.items(1), adapters: bench.adapters(claude: "claude-limit.jsonl"))
        try await loop.run()
        let item = try #require(await loop.items.first)
        #expect(item.step == "wait")
        let decisions = try await bench.store.decisions(item: "S-901")
        #expect(decisions.map(\.kind) == [.dispatch, .wait])
        #expect(decisions[1].account == nil)
        #expect(decisions[1].line == "S-901: " + String(try #require(item.outcomes.first).dropFirst("S-901: ".count)))
        #expect(decisions[1].reason.hasPrefix("wait until "))
    }

    @Test func aRefusedRowIsPassedOverAndAParkedOneIsNotTaken() async throws {
        let bench = try await RunLoopBench.make()
        // S-901 is parked by hand (S-37) and S-903 by a runaway rule (S-23); S-902 has no template.
        try await bench.store.setItemOverride(ItemOverride(parked: true), item: "S-901", repository: "example/alpha", at: noon)
        try await bench.store.park(ParkedItem(item: "S-903", reason: "no progress", detail: "", parkedAt: noon))
        try await bench.store.setPromptSettings(PromptSettings(templates: [:]))
        let loop = try await bench.loop(.items(2))
        guard case .passed(let item, let reason) = try await loop.next() else { Issue.record("not passed"); return }
        #expect(item == "S-902")
        #expect(reason.contains("template"))
        guard case .stopped(let stop) = try await loop.next() else { Issue.record("not stopped"); return }
        #expect(stop.kind == .nothingEligible)
        #expect(try RunFolder.ledger(runFolder: bench.runFolder.url).map(\.step) == ["refused", "stopped"])
    }

    @Test func aRowNoAccountMayTakeWaitsForTheEarliestResetOrStopsWithNoneKnown() async throws {
        let bench = try await RunLoopBench.make()
        try await bench.store.setCooldowns([
            .claudeCode: Cooldown(window: .fiveHour, since: noon, until: noon.addingTimeInterval(3600), basis: .stated),
            .codex: Cooldown(window: .fiveHour, since: noon, until: noon.addingTimeInterval(1800), basis: .stated),
        ])
        // Codex resets first, at half past; the run waits for it, then takes the row there.
        let loop = try await bench.loop(.items(1))
        #expect(try await loop.next() == .waited(item: "S-901", until: noon.addingTimeInterval(1800)))
        #expect(bench.clock.now == noon.addingTimeInterval(1800))
        guard case .took(let item) = try await loop.next() else { Issue.record("not taken"); return }
        #expect(item.accounts == [.codex])
        #expect(try await bench.store.decisions().map(\.kind) == [.wait, .dispatch, .outcome])

        // A wall-clock bound before the reset: the run wakes at the bound, and stops there.
        let bounded = try await RunLoopBench.make()
        try await bounded.store.setCooldowns([
            .claudeCode: Cooldown(window: .fiveHour, since: noon, until: noon.addingTimeInterval(3600), basis: .stated),
            .codex: Cooldown(window: .fiveHour, since: noon, until: noon.addingTimeInterval(1800), basis: .stated),
        ])
        let early = try await bounded.loop(.until(noon.addingTimeInterval(900)))
        #expect(try await early.next() == .waited(item: "S-901", until: noon.addingTimeInterval(900)))
        guard case .stopped(let stop) = try await early.next() else { Issue.record("not stopped"); return }
        #expect(stop.kind == .bound)
        #expect(try await bounded.store.decisions().map(\.kind) == [.wait, .stop])
        #expect(try await bounded.store.decisions().last?.reason == stop.reason)
        #expect(try RunFolder.ledger(runFolder: bounded.runFolder.url).map(\.step) == ["waiting", "stopped"])

        let paused = try await RunLoopBench.make()
        for provider in Provider.allCases { try await paused.store.setPaused(true, for: provider) }
        let stopped = try await paused.loop(.items(1)).run()
        #expect(stopped.kind == .noAccount)
        #expect(stopped.taken == 0)
        let last = try #require(try await paused.store.decisions().last)
        #expect(last.kind == .stop && last.item == paused.runFolder.url.lastPathComponent && last.reason == stopped.reason)
    }

    @Test func theUnattendedBoundScenarioShowsTwoItemsAcrossBothAccountsTheLogAndTheRunFolder() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/unattended-bound.json"))
        let run = try #require(export.unattended?.first)
        #expect(run.items.map(\.item) == ["S-901", "S-902"])
        #expect(run.items.map(\.accounts) == [[.claudeCode], [.codex]])
        #expect(run.items.map(\.step) == ["closed", "closed"])
        #expect(run.stop.reason == "the bound is reached: 2 of 2 items taken")
        #expect(run.ledger.map(\.step) == ["closed", "closed", "stopped"])
        #expect(run.files.contains("ledger.jsonl") && run.files.contains("decisions.jsonl"))
        #expect(run.files.contains("S-901/brief-1.md") && run.files.contains("S-902/brief-1.md"))
        #expect(run.files.contains("S-901/20261210T120000Z-claude-code/receipt.md"))
        #expect(run.files.contains("S-902/20261210T122000Z-codex/receipt.md"))
        #expect(export.decisions?.map(\.kind) == [.dispatch, .outcome, .dispatch, .outcome, .stop])
        #expect(run.ledger.first?.outcomes == ["S-901: landed → closed (origin/master..HEAD counts 0 after a fetch)"])
    }

    @Test func theRepairScenarioDispatchesOnlyTheRejectedItemAndClosesItFromLockkeeper() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("repair-runs-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let export = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/repair.json"), runsFolder: folder)
        let runs = try #require(export.unattended)
        #expect(runs.map { $0.items.map(\.item).sorted() } == [["S-903", "S-922"], ["S-903"]])
        #expect(runs.flatMap(\.items).map(\.step) == Array(repeating: "following the merge queue", count: 3))
        #expect(runs.last?.stop.kind == .nothingEligible)
        let repair = try #require(export.repairs?.first)
        #expect(repair.branch == "croisquessein/S-903")
        #expect(repair.failingTests == ["Tests/first", "Tests/second"])
        let actions = try #require(export.outcomes)
        #expect(actions.filter { $0.item == "S-903" }.map(\.next) == ["repair", "closed"])
        #expect(actions.filter { $0.item == "S-922" }.map(\.next) == ["following the merge queue"])
        #expect(actions.last?.reason == "Lockkeeper says landed")
        let second = try #require(runs.last?.items.first)
        #expect(second.brief == "S-903/brief-2.md")
        let runFolders = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let briefFile = try #require(runFolders.map { $0.appendingPathComponent(second.brief) }
            .first { FileManager.default.fileExists(atPath: $0.path) })
        let brief = try String(contentsOf: briefFile, encoding: .utf8)
        #expect(brief.contains("- Branch: croisquessein/S-903"))
        #expect(brief.contains("- Failing tests: Tests/first, Tests/second"))
        #expect(brief.contains("- Log: /example/logs/batch-1.log"))
    }

    @Test func aRepairReusesTheRejectedBranchAndLeavesFailureCountersAlone() async throws {
        let bench = try await RunLoopBench.make(order: AccountOrder(places: [.codex: 1, .claudeCode: 2]))
        try bench.writeQueue(["S-901", "S-902"])
        let manager = WorktreeManager(git: bench.repo.git, store: bench.store, root: bench.repo.worktreeRoot,
                                      clock: bench.clock)
        let previous = try await manager.worktree(for: "S-902", in: bench.repo.clone)
        let worktree = URL(fileURLWithPath: previous.path, isDirectory: true)
        let rejected = try await bench.repo.commit("candidate.txt", "First attempt\n", message: "Rejected candidate", in: worktree)
        let repair = RepairItem(
            id: "repair-S-902-1", item: "S-902", branch: previous.branch, blocker: "check failed", log: "",
            createdAt: noon)
        let waiting = OutcomeAction(
            item: "S-901", outcome: .queued, step: .followingQueue, reason: "waiting for Lockkeeper status",
            repository: "example/alpha", at: noon)
        let rejection = OutcomeAction(
            item: "S-902", outcome: .queued, step: .repair, reason: repair.blocker, branch: previous.branch,
            repair: repair, repository: "example/alpha", at: noon)
        try await bench.store.recordOutcomes([waiting, rejection])
        let loop = try await bench.loop(.items(2), adapters: bench.adapters(codex: "codex-repair-queued.jsonl"))
        let stop = try await loop.run()
        let items = await loop.items
        #expect(items.count == 1)
        let taken = try #require(items.first)
        #expect(stop.kind == .nothingEligible)
        #expect(taken.item == repair.item)
        #expect(taken.sessions.first?.worktree == previous.path)
        #expect(try await bench.store.liveWorktree(item: repair.item, repository: bench.repo.clone.path) == previous)
        #expect(try await bench.repo.git.run(["branch", "--show-current"], in: worktree).first == previous.branch)
        #expect(try await bench.repo.git.commit("HEAD^", in: worktree) == rejected)
        #expect(try await bench.store.latestOutcome(item: repair.item)?.step == .followingQueue)
        #expect(try await bench.store.tierFailures(item: repair.item, repository: "example/alpha").isEmpty)
        #expect(try await bench.store.outcomes(item: repair.item).map(\.step) == [.repair, .followingQueue])

        var conditions = StopConditions()
        let failed = OutcomeAction(
            item: repair.item, outcome: .landed, step: .failedLanding, reason: "unconfirmed", at: noon)
        #expect(conditions.after(item: repair.item, action: rejection, hardAsk: nil) == nil)
        #expect(conditions.after(item: repair.item, action: failed, hardAsk: nil) == nil)
        #expect(conditions.after(item: repair.item, action: failed, hardAsk: nil)?.0 == .failedLanding)
    }

    @Test func aSessionRepeatingACallIsParkedWithItsRuleAndReleasedAndTheRunTakesTheNextItem() async throws {
        let bench = try await RunLoopBench.make(order: AccountOrder(places: [.claudeCode: 1, .codex: 1]))
        let usage: [any UsageSource] = [
            ScriptedUsage(.claudeCode, [20, 60], clock: bench.clock), ScriptedUsage(.codex, [60, 20], clock: bench.clock),
        ]
        // S-901 goes to Claude Code, whose session repeats one call six times; S-902 to Codex, which lands.
        let loop = try await bench.loop(.items(2), adapters: bench.adapters(claude: "runaway-repeat.jsonl"), usage: usage)
        let stop = try await loop.run()
        let items = await loop.items
        #expect(items.map(\.item) == ["S-901", "S-902"])
        #expect(items.map(\.step) == ["park", "closed"])
        #expect(items.first?.reason.hasPrefix("repetition: ") == true)
        #expect(items.first?.sessions.first?.runaway?.rule == "repetition")
        #expect(stop.reason == "the bound is reached: 2 of 2 items taken")
        #expect(try await bench.store.parkedItems(item: "S-901").map(\.reason) == ["repetition"])
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
        #expect(try await bench.store.latestOutcome(item: "S-901") == nil, "a runaway stop is not an outcome")
        #expect(try await bench.store.decisions(item: "S-901").map(\.kind) == [.dispatch, .park])
        #expect(try RunFolder.ledger(runFolder: bench.runFolder.url).map(\.step) == ["park", "closed", "stopped"])
        #expect(try await bench.store.sessions(item: "S-901").count == 1)
    }

    @Test func theUnattendedRunawayScenarioParksTheFirstItemWithItsRuleAndTakesTheSecond() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/unattended-runaway.json"))
        let run = try #require(export.unattended?.first)
        #expect(run.items.map(\.item) == ["S-901", "S-902"])
        #expect(run.items.map(\.accounts) == [[.claudeCode], [.codex]])
        #expect(run.items.map(\.step) == ["park", "closed"])
        #expect(run.items.first?.reason.hasPrefix("repetition: ") == true)
        #expect(run.items.first?.exits == ["killed"])
        #expect(run.ledger.map(\.step) == ["park", "closed", "stopped"])
        #expect(run.stop.reason == "the bound is reached: 2 of 2 items taken")
        #expect(export.decisions?.map(\.kind) == [.dispatch, .park, .dispatch, .outcome, .stop])
    }

    @Test func aBoundReadsAndWritesAsOneFieldAndOnlyOne() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(RunBound.self, from: Data(#"{"items":2}"#.utf8)) == .items(2))
        #expect(try decoder.decode(RunBound.self, from: Data(#"{"until":"2026-12-10T20:00:00Z"}"#.utf8))
            == .until(try Date("2026-12-10T20:00:00Z", strategy: .iso8601)))
        #expect(throws: DecodingError.self) {
            try decoder.decode(RunBound.self, from: Data(#"{"items":2,"until":"2026-12-10T20:00:00Z"}"#.utf8))
        }
        #expect(throws: DecodingError.self) { try decoder.decode(RunBound.self, from: Data("{}".utf8)) }
        #expect(RunBound.items(1).description == "1 item")
        #expect(RunBound.items(1).reached(taken: 0, at: noon) == nil)
        #expect(RunBound.items(1).reached(taken: 1, at: noon) == "the bound is reached: 1 of 1 item taken")
        #expect(RunBound.until(noon).description == "until 2026-12-10T12:00:00Z")
        let closed = OutcomeAction(item: "S-901", outcome: .landed, step: .closed, reason: "", at: noon)
        let failedLanding = OutcomeAction(item: "S-901", outcome: .landed, step: .failedLanding, reason: "", at: noon)
        let failed = OutcomeAction(item: "S-901", outcome: .failed, step: .marked, reason: "", at: noon)
        let escalated = OutcomeAction(item: "S-901", outcome: .escalated, step: .marked, reason: "", at: noon)
        #expect(!UnattendedRun.retries(closed) && UnattendedRun.retries(failedLanding))
        #expect(UnattendedRun.retries(failed) && !UnattendedRun.retries(escalated))
    }
}

extension RunLoopTests {
    @Test("staged-direct", arguments: [
        StagedDirect.Variant.direct, .queue, .rejected, .failed, .pending, .dirty, .drift, .stale,
    ])
    func stagedDirect(_ variant: StagedDirect.Variant) async throws {
        let bench = try await RunLoopBench.make()
        let scenario = StagedDirect(bench: bench, variant: variant)
        let run = try await scenario.loop()
        if variant == .pending {
            guard case .took = try await run.next() else { Issue.record("missing pending item"); return }
            await run.requestStop(now: true)
        }
        let stop = try await run.run()
        let item = try #require(await run.items.first)
        #expect(stop.taken == 1)
        #expect(await run.items.count == 1)
        #expect(try await bench.store.leaseCount(item: item.item, repository: item.repository) == 1)
        #expect(try await bench.store.repairItems().isEmpty)
        let attempts = try await bench.store.attempts()
        let starts = await scenario.fixture.starts
        print("Stage result \(variant) \(item.step): \(item.reason)")
        let branch = WorktreeManager.branch(for: item.item)
        let repo = bench.repo
        let remote = try await repo.git.run(["rev-parse", "origin/master"], in: repo.clone)
        let commit = try await repo.git.run(["rev-parse", branch], in: repo.clone)
        let locked = try await bench.store.lockedDefault(repository: item.repository, item: item.item)
        switch variant {
        case .queue:
            #expect(attempts.map(\.identity.stage) == ["single"])
            #expect(item.step == OutcomeAction.Step.followingQueue.rawValue)
            #expect(item.reason == "waiting for Lockkeeper status")
            #expect(starts.isEmpty)
        case .pending:
            #expect(item.pendingTicket?.id == starts.first)
            let waiting = try #require(await run.dispatcher.workSource?.state.items.first)
            let history = try await bench.store.failedAttempts(for: waiting)
            #expect(history.isEmpty)
            #expect(try await bench.store.parkedItems(item: waiting.id).isEmpty)
            #expect(starts.count == 1)
            #expect(try await bench.store.gateAttempts(pendingOnly: true).map(\.ticket.id) == starts)
            #expect(try await bench.store.liveLease(item: item.item, repository: item.repository) != nil)
            #expect(attempts.count == 1)
            #expect(!locked)
        case .dirty, .drift:
            #expect(starts.isEmpty)
            #expect(item.step == "parked")
            #expect(attempts.count == 1)
        case .direct, .failed, .rejected, .stale:
            #expect(starts.count == 1)
            #expect(item.sessions.count == 2)
            #expect(attempts.map(\.identity.stage) == ["implement", "finish"])
            #expect(attempts.map(\.identity.attempt) == [1, 1])
            #expect(attempts.map(\.identity.worker?.inputs.choice.model) == ["Atlas", "Swiftlet"])
            #expect(attempts.last?.identity.previous == attempts.first?.identity.execution)
            #expect(attempts.last?.identity.lifecycle == attempts.first?.identity.lifecycle)
            #expect(item.resumes.isEmpty)
            if variant == .direct {
                #expect(!locked)
                #expect(item.step == "closed")
                #expect(remote == commit)
                #expect(try await repo.git.run(["rev-list", "--count", "origin/master..\(branch)"], in: repo.clone) == ["0"])
            } else {
                #expect(locked)
                #expect(item.step == (variant == .stale ? "parked" : "failed landing"))
                #expect(remote != commit)
            }
        }
        if variant == .failed {
            let row = try #require(await run.dispatcher.workSource?.state.items.first)
            let retry = try #require(try await run.dispatcher.dispatch(item: row).dispatched)
            #expect(retry.request.worker?.lockedDefault == true)
            #expect(retry.request.worker?.inputs.choice.model == "Atlas")
            _ = try await ItemWorker(dispatcher: run.dispatcher, git: repo.git, home: bench.home)
                .work(retry, startedAt: bench.clock.now, queue: [row])
            let repaired = try #require(try await bench.store.attempts().last)
            #expect(repaired.identity.previous == attempts.last?.identity.execution)
            #expect(repaired.identity.attempt == 2)
            #expect(repaired.identity.stage == "single")
            #expect(await scenario.fixture.starts == starts)
        }
        if variant == .direct || variant == .queue {
            let root = bench.runFolder.url.appendingPathComponent(item.item)
            let briefs = try FileManager.default.contentsOfDirectory(atPath: root.path)
                .filter { $0.hasPrefix("brief-") }.sorted().map { try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }
            #expect(briefs.count == (variant == .direct ? 2 : 1))
            #expect(briefs.first?.contains("## Implement") == (variant == .direct))
            #expect(briefs.last?.contains("## Finish only") == (variant == .direct))
            print("staged-direct \(variant), \(item.step), gates \(starts.count), fetched \(remote), candidate \(commit)")
            for brief in briefs { print(brief.replacingOccurrences(of: repo.folder.path, with: "<fixture>")) }
        }
    }
}
