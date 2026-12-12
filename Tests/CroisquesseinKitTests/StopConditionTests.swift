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

/// A usage source that gives, at its `n`th read, the `n`th of `percents` for its five-hour window.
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

/// A repository, a store whose accounts have both passed their canary, both fake CLIs, a work
/// source over a queue file the test may rewrite, and a run folder, on one `ManualClock` at noon.
/// Claude Code is first in the cost order unless the test says otherwise.
private struct Bench {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let runFolder: RunFolder
    let queueFile: URL

    var home: URL { repo.folder.appendingPathComponent("home", isDirectory: true) }

    static func make(
        queue: String = "queues/unattended.json", order: AccountOrder = AccountOrder(places: [.claudeCode: 1, .codex: 2])
    ) async throws -> Bench {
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
        return Bench(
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

    func adapters(claude: String = "claude-landed.jsonl", codex: String = "codex-landed.jsonl") -> [any AgentAdapter] {
        [
            ClaudeAdapter(
                executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
                environment: environment(claude), policy: .fixture(.claudeCode)),
            CodexAdapter(
                executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
                environment: environment(codex), policy: .fixture(.codex)),
        ]
    }

    /// A run whose waits move the clock straight to the time waited for.
    func loop(_ bound: RunBound, adapters: [any AgentAdapter]? = nil, usage: [any UsageSource] = []) async throws
        -> UnattendedRun
    {
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: "\(quoted(fixtureBin.appendingPathComponent("queue").path)) "
                + quoted(queueFile.path)),
            runner: SystemProcessRunner(), clock: clock, home: home)
        let clone = repo.clone
        let dispatcher = Dispatcher(
            store: store, ledger: try await Ledger(store: store, sources: usage, probes: [], clock: clock),
            workSource: source,
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: adapters ?? self.adapters(), checkout: { _ in clone }, runFolder: runFolder, clock: clock)
        let clock = clock
        return UnattendedRun(
            dispatcher: dispatcher, git: repo.git, bound: bound, home: home, sleep: { clock.advance(to: $0) })
    }

    /// Rewrites the queue file with `fixture`'s rows, each row's ruling wait dropped.
    func ruleAll(from fixture: String = "queues/stop-ruling.json") throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: Repository.fixture(fixture))) as? [String: Any])
        let rows = try #require(object["items"] as? [[String: Any]])
        object["items"] = rows.map { row in
            var row = row
            row["waitsOnDecisions"] = []
            return row
        }
        try JSONSerialization.data(withJSONObject: object).write(to: queueFile)
    }
}

/// One test at a time: each runs fake CLIs and git beside time-limited suites.
@Suite(.serialized) struct StopConditionTests {
    // MARK: - Nothing eligible

    @Test func nothingEligibleWithARowWaitingOnARulingRechecksOnItsIntervalAndStopsAfterTwelveHours() async throws {
        let bench = try await Bench.make(queue: "queues/stop-ruling.json")
        try await bench.store.setRunStopSettings(RunStopSettings(recheckMinutes: 45))
        let loop = try await bench.loop(.items(3))
        guard case .rechecked(let until, let reason) = try await loop.next() else { Issue.record("no recheck"); return }
        #expect(until == noon + 45 * 60)
        #expect(reason == "nothing eligible; rechecking at 2026-12-10T12:45:00Z: S-904: waits on decision D-90")
        let stop = try await loop.run()
        #expect(stop.kind == .nothingEligible)
        #expect(stop.reason == "nothing eligible after 12 hours of rechecks: S-904: waits on decision D-90")
        #expect(stop.at == noon + 12 * 3600)
        #expect(stop.taken == 0)
        // Twelve hours at 45 minutes: 16 rechecks, each in the ledger and the log under the run's name.
        let ledger = try RunFolder.ledger(runFolder: bench.runFolder.url)
        #expect(ledger.map(\.step) == Array(repeating: "rechecking", count: 16) + ["stopped"])
        let run = await loop.run
        let decisions = try await bench.store.decisions(item: run)
        #expect(decisions.map(\.kind) == Array(repeating: .wait, count: 16) + [.stop])
        #expect(decisions.allSatisfy { $0.inputs?.queue?.rows.map(\.id) == ["S-904"] })
    }

    @Test func aRulingArrivingDuringTheWaitMakesTheRowEligibleAndTheRunGoesOn() async throws {
        let bench = try await Bench.make(queue: "queues/stop-ruling.json")
        let loop = try await bench.loop(.items(1))
        guard case .rechecked(let until, _) = try await loop.next() else { Issue.record("no recheck"); return }
        #expect(until == noon + 30 * 60, "the default interval is SPEC's 30 minutes")
        #expect(bench.clock.now == until)
        try bench.ruleAll()
        guard case .took(let item) = try await loop.next() else { Issue.record("not taken"); return }
        #expect(item.item == "S-904")
        #expect(item.step == "closed")
        guard case .stopped(let stop) = try await loop.next() else { Issue.record("not stopped"); return }
        #expect(stop.kind == .bound)
    }

    @Test func nothingEligibleWithNoRowWaitingOnARulingStopsAtOnce() async throws {
        let bench = try await Bench.make(queue: "queues/empty.json")
        let stop = try await bench.loop(.items(1)).run()
        #expect(stop.kind == .nothingEligible)
        #expect(stop.reason == "nothing eligible: no row of the queue is left to take")
        #expect(stop.at == noon)
    }

    @Test func aWallClockBoundBeforeTheNextRecheckWakesTheRunToStopAtItsBound() async throws {
        let bench = try await Bench.make(queue: "queues/stop-ruling.json")
        let loop = try await bench.loop(.until(noon + 20 * 60))
        guard case .rechecked(let until, _) = try await loop.next() else { Issue.record("no recheck"); return }
        #expect(until == noon + 20 * 60)
        guard case .stopped(let stop) = try await loop.next() else { Issue.record("not stopped"); return }
        #expect(stop.kind == .bound)
    }

    // MARK: - Escalations, landings and hard asks

    @Test func twoConsecutiveEscalationsStopTheRun() async throws {
        let bench = try await Bench.make()
        let stop = try await bench.loop(.items(3), adapters: bench.adapters(claude: "claude-escalated.jsonl")).run()
        #expect(stop.kind == .escalations)
        #expect(stop.reason == "two consecutive escalations: S-901, S-902")
        #expect(stop.taken == 2)
        #expect(try await bench.store.decisions().last?.reason == stop.reason)
    }

    @Test func anEscalationASuccessAndAnEscalationDoNotStopTheRun() async throws {
        let bench = try await Bench.make(order: AccountOrder(places: [.claudeCode: 1, .codex: 1]))
        // Claude Code escalates and Codex lands; the usage puts S-901 and S-903 on Claude Code.
        let usage: [any UsageSource] = [
            ScriptedUsage(.claudeCode, [20, 60, 20], clock: bench.clock),
            ScriptedUsage(.codex, [60, 20, 60], clock: bench.clock),
        ]
        let loop = try await bench.loop(.items(3), adapters: bench.adapters(claude: "claude-escalated.jsonl"), usage: usage)
        let stop = try await loop.run()
        #expect(await loop.items.map(\.accounts) == [[.claudeCode], [.codex], [.claudeCode]])
        #expect(stop.kind == .bound)
        #expect(stop.taken == 3)
    }

    @Test func theSameItemsLandingFailingTwiceStopsTheRun() async throws {
        let bench = try await Bench.make()
        let loop = try await bench.loop(.items(3), adapters: bench.adapters(claude: "claude-landed-unpushed.jsonl"))
        let stop = try await loop.run()
        #expect(await loop.items.map(\.item) == ["S-901", "S-901"])
        #expect(await loop.items.map(\.step) == ["failed landing", "failed landing"])
        #expect(stop.kind == .failedLanding)
        #expect(stop.reason.hasPrefix("S-901's landing failed twice: "))
        #expect(stop.taken == 2)
    }

    @Test func aHardAskOutcomeStopsTheRunAtOnceNamingTheItem() async throws {
        let bench = try await Bench.make()
        let loop = try await bench.loop(.items(3), adapters: bench.adapters(claude: "claude-hard-ask.jsonl"))
        let stop = try await loop.run()
        #expect(await loop.items.map(\.item) == ["S-901"])
        #expect(stop.kind == .hardAsk)
        #expect(stop.reason
            == "S-901 needs a hard ask, as its receipt says: Hard ask: publish v1.0.0 to the public download page")
        #expect(stop.taken == 1)
        // The item's own outcome was still acted on before the run stopped.
        #expect(try await bench.store.latestOutcome(item: "S-901")?.outcome == .blocked)
    }

    @Test func theStopRulesCountOnlyWhatTheyShould() {
        func action(_ outcome: Outcome?, _ step: OutcomeAction.Step, _ item: String = "S-1") -> OutcomeAction {
            OutcomeAction(item: item, outcome: outcome, step: step, reason: "why", at: noon)
        }
        var conditions = StopConditions()
        #expect(conditions.after(item: "S-1", action: action(.escalated, .marked), hardAsk: nil) == nil)
        #expect(conditions.after(item: "S-2", action: nil, hardAsk: nil) == nil, "a runaway park breaks the run of escalations")
        #expect(conditions.after(item: "S-3", action: action(.escalated, .marked, "S-3"), hardAsk: nil) == nil)
        #expect(conditions.after(item: "S-4", action: action(.landed, .failedLanding, "S-4"), hardAsk: nil) == nil)
        #expect(conditions.after(item: "S-5", action: action(.landed, .failedLanding, "S-5"), hardAsk: nil) == nil)
        let twice = conditions.after(item: "S-4", action: action(.landed, .failedLanding, "S-4"), hardAsk: nil)
        #expect(twice?.0 == .failedLanding && twice?.1 == "S-4's landing failed twice: why")
        let asked = conditions.after(item: "S-6", action: action(.landed, .closed, "S-6"), hardAsk: "Hard ask: pay")
        #expect(asked?.0 == .hardAsk)
    }

    // MARK: - Settings

    @Test func theRecheckIntervalStaysWithinSpecsRangeAndTheSettingsRoundTrip() async throws {
        #expect(RunStopSettings().recheck == 30 * 60)
        #expect(RunStopSettings(recheckMinutes: 5).recheck == 30 * 60)
        #expect(RunStopSettings(recheckMinutes: 45).recheck == 45 * 60)
        #expect(RunStopSettings(recheckMinutes: 90).recheck == 60 * 60)
        let settings = RunStopSettings(hardAsk: "Hard ask:\n\n  Needs Greg:  ")
        #expect(settings.hardAskPatterns == ["Hard ask:", "Needs Greg:"])
        #expect(settings.hardAsk(in: "Done.\nneeds greg: delete the old bucket\n") == "needs greg: delete the old bucket")
        #expect(settings.hardAsk(in: "Done.\nOutcome: landed") == nil)
        #expect(settings.hardAsk(in: nil) == nil)
        let decoded = try JSONDecoder().decode(RunStopSettings.self, from: Data(#"{"recheckMinutes":40}"#.utf8))
        #expect(decoded == RunStopSettings(recheckMinutes: 40))
        let bench = try await Bench.make()
        #expect(try await bench.store.runStopSettings() == RunStopSettings())
        try await bench.store.setRunStopSettings(settings)
        #expect(try await bench.store.runStopSettings() == settings)
    }

    // MARK: - Scenarios

    @Test(arguments: [
        ("stop-nothing-eligible", "nothing eligible after 12 hours of rechecks: S-904: waits on decision D-90"),
        ("stop-escalations", "two consecutive escalations: S-901, S-902"),
        ("stop-landing-twice", "S-901's landing failed twice: "),
        ("stop-hard-ask", "S-901 needs a hard ask, as its receipt says: Hard ask: publish v1.0.0 to the public download page"),
    ])
    func eachStopScenarioEndsWithItsStopReason(scenario: String, reason: String) async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/\(scenario).json"))
        let run = try #require(export.unattended?.first)
        #expect(run.stop.reason.hasPrefix(reason))
        #expect(run.ledger.last?.step == "stopped")
        #expect(run.ledger.last?.reason == run.stop.reason)
        #expect(export.decisions?.last?.kind == .stop)
    }
}
