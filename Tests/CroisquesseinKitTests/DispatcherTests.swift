import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL
private let noon = try! Date("2026-12-10T12:00:00Z", strategy: .iso8601)
private let template = "Run /do-slice {id} ({title}). The brief is {brief}."

private func slice(_ id: String = "S-34", waitsOn: [String] = []) -> QueueItem {
    QueueItem(
        id: id, title: "An item dropped on an account starts there", repository: "example/alpha", itemClass: .slice,
        version: "v1.0.0", lane: "DISPATCH", tier: .tier(1), waitsOnItems: waitsOn, landing: "origin/master",
        brief: "SLICES.md#\(id.lowercased())", skill: "do-slice")
}

/// `text` quoted for `/bin/sh`.
private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// A repository, a store whose accounts have both passed their canary, a ledger over it, the fake
/// CLIs and a run folder, on one `ManualClock` at noon.
private struct Bench {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let ledger: Ledger
    let runFolder: RunFolder
    var home: URL { repo.folder.appendingPathComponent("home", isDirectory: true) }
    var promptFile: URL { home.appendingPathComponent("codex-prompt.txt") }

    static func make(prompts: PromptSettings = PromptSettings(templates: [.slice: template])) async throws -> Bench {
        let repo = try await TempRepo.make()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let value = CanaryValue("cq-current")
        for provider in Provider.allCases {
            try await store.recordCanaryRender(value, for: provider, at: noon - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: noon - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        try await store.setPromptSettings(prompts)
        let clock = ManualClock(now: noon)
        let ledger = try await Ledger(store: store, sources: [], probes: [], clock: clock)
        return Bench(
            repo: repo, clock: clock, store: store, ledger: ledger,
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: noon))
    }

    func environment(_ stream: String) -> [String: String] {
        [
            "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
            "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/\(stream)").path,
        ]
    }

    var codex: CodexAdapter {
        CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
            environment: environment("codex-resume.jsonl"), policy: .fixture(.codex))
    }

    var claude: ClaudeAdapter {
        ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
            environment: environment("claude-complete.jsonl"), policy: .fixture(.claudeCode))
    }

    func dispatcher(
        adapters: [any AgentAdapter]? = nil, workSource: WorkSource? = nil, checkout: URL?? = nil
    ) -> Dispatcher {
        let clone: URL? = checkout ?? repo.clone
        return Dispatcher(
            store: store, ledger: ledger, workSource: workSource,
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: adapters ?? [codex, claude], checkout: { _ in clone }, runFolder: runFolder, clock: clock)
    }

    /// A work source over the fixture `queue` command printing `queues/<name>`.
    func workSource(_ name: String) async -> WorkSource {
        let command = quoted(fixtureBin.appendingPathComponent("queue").path) + " "
            + quoted(Repository.fixture("queues/\(name)").path)
        let source = WorkSource(settings: WorkSourceSettings(queueCommand: command), clock: clock, home: home)
        await source.refresh()
        return source
    }

    /// Nothing was started: no worktree, lease, decision, brief or CLI run.
    func expectNothingStarted(_ item: QueueItem = slice()) async throws {
        #expect(try await store.worktrees().isEmpty)
        #expect(try await store.liveLease(item: item.id, repository: item.repository) == nil)
        #expect(try await store.decisions().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: runFolder.url.path))
        #expect(!FileManager.default.fileExists(atPath: promptFile.path))
    }
}

@Suite struct DispatcherTests {
    @Test func unverifiedCLIRefusesConfiguredModelEvenWithPreviewEstimates() async throws {
        let bench = try await Bench.make()
        var settings = WorkerSettings()
        settings[.codex].policy.capable = "Atlas"
        settings[.codex].preview["Atlas"] = .init(efforts: ["high"], units: 1)
        try await bench.store.setWorkerSettings(settings)
        let item = slice()
        let result = try await bench.dispatcher().dispatch(item: item, account: .codex, reason: .byHand)
        #expect(result.refusals.first?.description.contains("refused (unavailable)") == true)
        #expect(try await bench.store.decisions().last?.inputs?.worker?.choice.reason == .unavailable)
        #expect(try await bench.store.liveLease(item: item.id, repository: item.repository) == nil)
        #expect(try await bench.store.attempts().isEmpty)
    }

    @Test func missingTemplateTakesNoLeaseOrCheckout() async throws {
        let bench = try await Bench.make(prompts: PromptSettings())
        let result = try await bench.dispatcher().dispatch(item: slice(), account: .codex, reason: .byHand)
        #expect(result.refusals == [.brief(.noTemplate(.slice))])
        #expect(try await bench.store.leaseCount(item: slice().id, repository: slice().repository) == 0)
        try await bench.expectNothingStarted()
    }

    @Test func automaticLaunchFilesExactlyOneLiteralPromptWithOwnersAndRevision() async throws {
        let bench = try await Bench.make(prompts: PromptSettings(templates: [.slice: "{title} / {tier}"]))
        var item = slice()
        item.title = "Keep {id} and {tier}"
        item.ownedPaths = ["Sources/**"]
        let owner = ItemLease(item: "S-9", repository: item.repository, account: .claudeCode, run: "other", takenAt: noon)
        #expect(try await bench.store.takeLease(owner))
        let started = try #require(try await bench.dispatcher().dispatch(item: item).dispatched)
        _ = await started.session.allEvents()
        #expect(try Data(contentsOf: started.briefFile) == Data(started.request.prompt.utf8))
        #expect(started.request.prompt.hasPrefix("Keep {id} and {tier} / tier 1\n\n## Prepared work"))
        #expect(started.brief.contains("- Allowed paths: Sources/**"))
        #expect(started.brief.contains("- Other live owners: S-9"))
        #expect(started.brief.contains("- Checkout: \(started.request.worktree.path)"))
        #expect(started.brief.contains("- Branch: \(started.worktree.branch) at \(started.worktree.baseCommit)"))
        // The receipt the brief names sits in the evidence folder, outside the worktree, and the
        // session is given that folder, or it cannot write its receipt (B-13).
        let evidence = try #require(started.request.evidence)
        #expect(started.brief.contains("- Receipt: \(evidence.appendingPathComponent(RunFolder.receiptFile).path)"))
        #expect(!evidence.path.hasPrefix(started.request.worktree.path))
    }

    @Test func aMovedBaseRefreshesTheQueueAndReleasesOnlyTheReservedLease() async throws {
        let bench = try await Bench.make()
        let source = await bench.workSource("manual-drop.json")
        let row = try #require(await source.state.items.first { $0.id == "S-14" })
        let revision = try await bench.repo.head(of: bench.repo.clone)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
        json["sourceRevision"] = revision
        let item = try JSONDecoder().decode(QueueItem.self, from: JSONSerialization.data(withJSONObject: json))
        let owner = ItemLease(item: item.id, repository: "example/beta", account: .codex, run: "other", takenAt: noon)
        #expect(try await bench.store.takeLease(owner))
        let moved = try await bench.repo.advanceRemote()
        bench.clock.advance(by: .seconds(1))
        let result = try await bench.dispatcher(workSource: source).dispatch(item: item, account: .codex, reason: .byHand)
        #expect(result.refusals == [.brief(.changedBase)])
        #expect(await source.state.queueRead.readAt == bench.clock.now)
        #expect(try await bench.store.liveLease(item: item.id, repository: item.repository) == nil)
        #expect(try await bench.store.liveLease(item: item.id, repository: owner.repository) == owner)
        #expect(try await bench.store.decisions().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: bench.promptFile.path))
        var changed = item
        changed.ownedPaths = ["Old/**"]
        let refused = try await bench.dispatcher(workSource: source).dispatch(item: changed, account: .codex, reason: .byHand)
        #expect(refused.refusals == [.brief(.changedScope)])
        #expect(try await bench.store.liveLease(item: item.id, repository: item.repository) == nil)
        print("Moved source \(revision) → \(moved): \(result.refusals), no fake CLI launch")
    }

    @Test func traversalAndReplacedBranchesRefuseLaunch() async throws {
        let bench = try await Bench.make()
        let dispatcher = bench.dispatcher()
        var item = slice()
        item.ownedPaths = ["../outside"]
        let unsafe = try await dispatcher.dispatch(item: item, account: .codex, reason: .byHand)
        #expect(unsafe.refusals == [.brief(.unsafePath("../outside"))])
        try await bench.expectNothingStarted()
        let tree = try await dispatcher.worktrees.worktree(for: item.id, in: bench.repo.clone)
        let folder = URL(fileURLWithPath: tree.path)
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("escape"), withDestinationURL: bench.repo.clone)
        item.ownedPaths = ["escape/new/**"]
        let escaped = try await dispatcher.dispatch(item: item, account: .codex, reason: .byHand)
        #expect(escaped.refusals == [.brief(.unsafePath("escape/new/**"))])
        try await bench.repo.git.run(["switch", "-c", "someone-else"], in: folder)
        let wrong = try await dispatcher.dispatch(item: slice(), account: .codex, reason: .byHand)
        #expect(wrong.refusals == [.brief(.changedCheckout)])
        #expect(try await bench.store.liveLease(item: item.id, repository: item.repository) == nil)
        #expect(!FileManager.default.fileExists(atPath: bench.promptFile.path))
    }

    @Test func droppingAnItemOnCodexCreatesItsWorktreeLaunchesTheFakeCodexThereAndLogsChosenByHand() async throws {
        let bench = try await Bench.make()
        let result = try await bench.dispatcher().dispatch(item: slice(), account: .codex, reason: .byHand)
        let started = try #require(result.dispatched, "\(result.refusals)")
        #expect(started.account == .codex)
        // The worktree, on its own branch from origin/master.
        let folder = URL(fileURLWithPath: started.worktree.path, isDirectory: true)
        #expect(started.worktree.branch == "croisquessein/S-34")
        #expect(started.worktree.baseCommit == (try await bench.repo.head(of: bench.repo.clone)))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("README.md").path))
        #expect(try await bench.store.liveWorktree(item: "S-34", repository: bench.repo.clone.path) == started.worktree)
        // The brief, given as the prompt and filed in the run folder, ending with the improvement instruction.
        let brief = started.brief
        #expect(brief.hasPrefix("Run /do-slice S-34 (An item dropped on an account starts there). The brief is SLICES.md#s-34.\n\n"))
        #expect(brief.contains("- Checkout: \(folder.path)"))
        #expect(brief.contains("- Source: SLICES.md#s-34 at \(started.worktree.baseCommit)"))
        #expect(brief.hasSuffix(HeldSettings.defaultInstruction + "\n\n" + ImprovementNoteSettings().briefInstruction
            + "\n\n" + OutcomeSettings().briefInstruction()))
        #expect(try Data(contentsOf: started.briefFile) == Data(started.request.prompt.utf8))
        #expect(started.request.prompt == brief)
        #expect(started.briefFile.path == bench.runFolder.url.path + "/S-34/brief-1.md")
        #expect(try String(contentsOf: started.briefFile, encoding: .utf8) == brief)
        // The fake Codex ran in the worktree with the brief.
        let events = await started.session.allEvents()
        #expect(bench.codex.classifyExit(events, stopRequested: false) == .completed)
        let recorded = try String(contentsOf: bench.promptFile, encoding: .utf8)
        let cwd = URL(fileURLWithPath: String(try #require(recorded.split(separator: "\n").first).dropFirst("cwd: ".count)))
        #expect(cwd.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path, "\(recorded)")
        #expect(recorded.contains(brief))
        // The lease, and the decision in the store and the run folder.
        let lease = try #require(try await bench.store.liveLease(item: "S-34", repository: "example/alpha"))
        #expect(lease.account == .codex && lease.run == "run-20261210T120000Z" && lease.takenAt == noon)
        #expect(started.decision.line == "S-34 → Codex, chosen by hand")
        #expect(started.decision.line.hasSuffix("→ Codex, chosen by hand"))
        #expect(started.decision == Decision(
            at: noon, run: "run-20261210T120000Z", item: "S-34", repository: "example/alpha", account: .codex,
            reason: "chosen by hand", inputs: started.decision.inputs))
        #expect(started.decision.inputs?.mode == .byHand)
        #expect(try await bench.store.decisions() == [started.decision])
        #expect(try DecisionLog.read(runFolder: bench.runFolder.url) == [started.decision])
        let line = try String(contentsOf: bench.runFolder.url.appendingPathComponent("decisions.jsonl"), encoding: .utf8)
        #expect(line.contains(#""line":"S-34 → Codex, chosen by hand""#), "\(line)")
        #expect(line.hasSuffix("}\n"))
    }

    @Test func aDropCannotStartAnItemStillFollowingTheMergeQueue() async throws {
        let bench = try await Bench.make()
        let item = slice()
        try await bench.store.recordOutcomes([OutcomeAction(
            item: item.id, outcome: .queued, step: .followingQueue, reason: "Lockkeeper reports gating",
            repository: item.repository, at: noon)])
        let result = try await bench.dispatcher().dispatch(item: item, account: .codex, reason: .byHand)
        #expect(result.refusals == [.followingQueue])
        try await bench.expectNothingStarted(item)
    }

    @Test func aDropOnAPausedAccountStartsNothingAndNamesWhy() async throws {
        let bench = try await Bench.make()
        try await bench.store.setPaused(true, for: .codex)
        let result = try await bench.dispatcher().dispatch(item: slice(), account: .codex, reason: .byHand)
        #expect(result.dispatched == nil)
        #expect(result.refusals == [.account(.paused)])
        #expect(result.refusals.map(\.description) == ["paused"])
        try await bench.expectNothingStarted()
    }

    @Test func aDropOnAnUnconfiguredAccountStartsNothingAndNamesWhy() async throws {
        let bench = try await Bench.make()
        try await bench.store.recordCanaryResult(
            CanaryResult(ranAt: noon, asked: "cq-current", answer: "cq-old", passed: false, reason: "answered cq-old"),
            for: .codex)
        let result = try await bench.dispatcher().dispatch(item: slice(), account: .codex, reason: .byHand)
        #expect(result.refusals.map(\.description) == ["unconfigured: answered cq-old"])
        try await bench.expectNothingStarted()
    }

    @Test func aDropOnACoolingAccountStartsNothingAndNamesWhy() async throws {
        let bench = try await Bench.make()
        let reset = noon + 3 * 3600
        await bench.ledger.recordLimit(LimitError(provider: .codex, at: noon, resetsAt: reset, window: .fiveHour))
        let result = try await bench.dispatcher().dispatch(item: slice(), account: .codex, reason: .byHand)
        #expect(result.refusals == [.account(.cooling(until: reset))])
        #expect(result.refusals.map(\.description) == ["cooling until 2026-12-10T15:00:00Z"])
        try await bench.expectNothingStarted()
        // Claude Code is not cooling, so the same item starts there.
        #expect(try await bench.dispatcher().dispatch(item: slice(), account: .claudeCode, reason: .byHand).dispatched != nil)
    }

    @Test func everyReasonIsReturnedTogether() async throws {
        let bench = try await Bench.make(prompts: PromptSettings())
        try await bench.store.setPaused(true, for: .codex)
        let result = try await bench.dispatcher(adapters: [], checkout: .some(nil))
            .dispatch(item: slice(), account: .codex, reason: .byHand)
        #expect(result.refusals.map(\.description) == [
            "paused", "no checkout of example/alpha is known", "no Codex CLI is set up",
            "no prompt template for class slice",
        ])
        try await bench.expectNothingStarted()
    }

    @Test func theSameItemCannotBeDispatchedTwiceWhileItsLeaseIsHeld() async throws {
        let bench = try await Bench.make()
        let dispatcher = bench.dispatcher()
        let first = try #require(try await dispatcher.dispatch(item: slice(), account: .codex, reason: .byHand).dispatched)
        _ = await first.session.allEvents()
        bench.clock.advance(by: .seconds(60))
        // Not on the same account, and not on the other one either.
        for account in Provider.allCases {
            let again = try await dispatcher.dispatch(item: slice(), account: account, reason: .byHand)
            #expect(again.dispatched == nil)
            #expect(again.refusals == [.leaseHeld(first.lease)])
            #expect(again.refusals.map(\.description)
                == ["already dispatched to Codex at 2026-12-10T12:00:00Z; its lease is held"])
        }
        #expect(try await bench.store.decisions().count == 1)
        // The database itself refuses a second live lease.
        #expect(try await !bench.store.takeLease(ItemLease(
            item: "S-34", repository: "example/alpha", account: .claudeCode, run: "other", takenAt: noon)))
        // Released, it may go again; its second brief is filed beside the first.
        #expect(try await dispatcher.release(slice()))
        #expect(try await !dispatcher.release(slice()), "nothing left to release")
        let second = try #require(try await dispatcher.dispatch(item: slice(), account: .claudeCode, reason: .byHand)
            .dispatched)
        _ = await second.session.allEvents()
        #expect(second.briefFile.lastPathComponent == "brief-2.md")
        let receipt = try #require(first.brief.components(separatedBy: "\n").first { $0.hasPrefix("- Receipt: ") })
        #expect(!second.brief.contains(receipt))
        #expect(try Data(contentsOf: first.briefFile) == Data(first.request.prompt.utf8))
        #expect(second.worktree.path == first.worktree.path, "the item keeps its worktree")
        #expect(try await bench.store.leaseCount(item: "S-34", repository: "example/alpha") == 2)
        #expect(try await bench.store.decisions().map(\.line)
            == ["S-34 → Codex, chosen by hand", "S-34 → Claude Code, chosen by hand"])
        // Another repository's item of the same id holds its own lease.
        var other = slice()
        other.repository = "example/beta"
        #expect(try await dispatcher.dispatch(item: other, account: .codex, reason: .byHand).refusals.isEmpty)
    }

    @Test func aLaunchThatFailsReleasesTheLeaseAndLogsNothing() async throws {
        let bench = try await Bench.make()
        let missing = CodexAdapter(
            executable: bench.repo.folder.appendingPathComponent("no-such-codex"), runner: SystemProcessRunner(),
            clock: bench.clock, environment: bench.environment("codex-resume.jsonl"), policy: .fixture(.codex))
        await #expect(throws: (any Error).self) {
            _ = try await bench.dispatcher(adapters: [missing]).dispatch(item: slice(), account: .codex, reason: .byHand)
        }
        #expect(try await bench.store.liveLease(item: "S-34", repository: "example/alpha") == nil)
        #expect(try await bench.store.decisions().isEmpty)
    }

    @Test func theOrderRefusesADecisionOwedAndLogsADepartureFromIt() async throws {
        let bench = try await Bench.make()
        let source = await bench.workSource("manual-drop.json")
        let queue = await source.state.items
        let dispatcher = bench.dispatcher(workSource: source)
        // A decision owed goes to the gate, never to a worker.
        let owed = try #require(queue.first { $0.id == "D-90" })
        let refused = try await dispatcher.dispatch(item: owed, account: .codex, reason: .byHand)
        #expect(refused.refusals.first == .order(.decisionOwed("D-90")))
        #expect(refused.refusals.contains(.brief(.noTemplate(.decisionOwed))))
        try await bench.expectNothingStarted(owed)
        // S-15 waits on S-14, so dropping it departs from the order, overriding the wait.
        let waiting = try #require(queue.first { $0.id == "S-15" })
        let started = try #require(try await dispatcher.dispatch(item: waiting, account: .codex, reason: .byHand)
            .dispatched)
        _ = await started.session.allEvents()
        let departure = try #require(started.departure)
        #expect(departure.chosen == "S-15" && departure.orderNext == "S-14" && departure.reason == "chosen by hand")
        #expect(await source.state.departures == [departure])
        // The order's own next row is no departure.
        let next = try #require(queue.first { $0.id == "S-14" })
        let ordered = try #require(try await dispatcher.dispatch(item: next, account: .claudeCode, reason: .byHand)
            .dispatched)
        _ = await ordered.session.allEvents()
        #expect(ordered.departure == nil)
    }

    @Test func theManualDropScenarioShowsTheWorktreeTheBriefTheLaunchAndTheLogLine() async throws {
        let runs = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-drop-runs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: runs) }
        let export = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/manual-drop.json"), runsFolder: runs)
        let drops = try #require(export.drops)
        #expect(drops.map(\.outcome) == ["started", "refused", "refused", "refused"])
        let started = drops[0]
        #expect(started.worktree == "worktrees/repository-S-14")
        #expect(started.branch == "croisquessein/S-14")
        #expect(started.briefFile == "run-20261210T120000Z/S-14/brief-1.md")
        let text = try #require(started.brief)
        let base = try #require(started.baseCommit)
        #expect(text.hasPrefix("Run /do-slice S-14 (The watcher snapshots every few minutes) in example/alpha. The brief is SLICES.md#s-14. Tier: tier 1."))
        #expect(text.contains("- Branch: croisquessein/S-14 at \(base)"))
        #expect(text.contains("- Source: SLICES.md#s-14 at \(base)"))
        #expect(text.hasSuffix(HeldSettings.defaultInstruction + "\n\n" + ImprovementNoteSettings().briefInstruction
            + "\n\n" + OutcomeSettings().briefInstruction()))
        let file = runs.appendingPathComponent(try #require(started.briefFile))
        #expect(try Data(contentsOf: file) == Data(text.utf8))
        #expect(started.prompt?.contains("/worktrees/repository-S-14\n") == true, "\(started.prompt ?? "")")
        #expect(started.prompt?.contains(started.brief ?? "-") == true)
        #expect(started.decision == "S-14 → Codex, chosen by hand")
        #expect(started.departure == nil)
        #expect(started.lease?.account == .codex)
        #expect(export.sessions.count == 1)
        #expect(export.sessions.first?.exit == .completed)
        #expect(export.sessions.first?.workingDirectory.hasSuffix("/worktrees/repository-S-14") == true)
        #expect(drops[1].refusals == ["already dispatched to Codex at 2026-12-10T12:00:00Z; its lease is held"])
        #expect(drops[2].refusals == ["paused"])
        #expect(drops[3].refusals == [
            "D-90 is a decision owed; it goes to the gate, never to a worker", "no prompt template for class decisionOwed",
        ])
        #expect(export.decisions?.map(\.line) == ["S-14 → Codex, chosen by hand"])
    }
}
