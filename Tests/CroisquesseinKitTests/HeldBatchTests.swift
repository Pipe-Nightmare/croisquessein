import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite(.serialized) struct HeldBatchTests {
    @Test func combinesInHeldOrderFromTheCurrentRemoteAndQueuesOneLandingItem() async throws {
        let setup = try await Setup.make()
        defer { try? FileManager.default.removeItem(at: setup.repo.folder) }
        for (item, file) in [("S-3", "ISSUES.md"), ("S-1", "DECISIONS.md"), ("S-2", "ROADMAP.md")] {
            _ = try await setup.hold(item, files: [file])
        }
        let remote = try await setup.repo.advanceRemote()
        try await setup.store.setHeldSettings(HeldSettings(landingPrompt: "Land {branch} for {items} at {tier}."))
        let queued = try await setup.batch.run(atMilestone: false)
        let combined = try #require(queued.first)
        let checkout = URL(fileURLWithPath: combined.worktree)
        #expect(queued.count == 1)
        #expect(combined.tier == 1 && combined.isCombined)
        #expect(combined.members.map(\.item) == ["S-3", "S-1", "S-2"])
        #expect(combined.brief == "Land \(combined.branch) for S-3, S-1, S-2 at tier 1.")
        #expect(try await setup.repo.git.run(["log", "--reverse", "--format=%s", "\(remote)..HEAD"], in: checkout)
            == ["S-3 ISSUES.md", "S-1 DECISIONS.md", "S-2 ROADMAP.md"])
        #expect(try await setup.repo.git.commit("HEAD~3", in: checkout) == remote)
        #expect(try await setup.repo.git.commit("master", in: setup.repo.origin) == remote)
        #expect(try await setup.store.heldLandingItems() == queued)
        #expect(try await setup.batch.run(atMilestone: true).isEmpty)
    }

    @Test func aConflictingResultLosesAllItsPicksAndKeepsItsOwnBranch() async throws {
        let setup = try await Setup.make()
        defer { try? FileManager.default.removeItem(at: setup.repo.folder) }
        _ = try await setup.hold("S-1", files: ["ISSUES.md"])
        let conflict = try await setup.hold("S-2", files: ["DECISIONS.md", "ISSUES.md"])
        _ = try await setup.hold("S-3", files: ["ROADMAP.md"])
        let items = try await setup.batch.run(atMilestone: false)
        #expect(items.count == 2)
        let combined = try #require(items.first)
        let separate = try #require(items.last)
        let checkout = URL(fileURLWithPath: combined.worktree)
        #expect(combined.members.map(\.item) == ["S-1", "S-3"])
        #expect(try await setup.repo.git.run(["log", "--reverse", "--format=%s", "origin/master..HEAD"], in: checkout)
            == ["S-1 ISSUES.md", "S-3 ROADMAP.md"])
        #expect(try await setup.repo.git.run(["status", "--porcelain"], in: checkout).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: checkout.appendingPathComponent("DECISIONS.md").path))
        #expect(separate.branch == conflict.branch && separate.worktree == conflict.path && !separate.isCombined)
        #expect(separate.members.map(\.item) == ["S-2"] && separate.tier == 1)
        #expect(separate.brief.contains(conflict.branch))
        #expect(try await setup.store.heldLandingItems() == items)
    }

    @Test func twoResultsWaitUntilAMilestone() async throws {
        let setup = try await Setup.make()
        defer { try? FileManager.default.removeItem(at: setup.repo.folder) }
        _ = try await setup.hold("S-1", files: ["ISSUES.md"])
        _ = try await setup.hold("S-2", files: ["DECISIONS.md"])
        #expect(try await setup.batch.run(atMilestone: false).isEmpty)
        #expect(try await setup.store.heldLandingItems().isEmpty)
        #expect(try await setup.store.worktrees().count == 2)
        #expect(try await setup.batch.run(atMilestone: true).count == 1)
    }

    @Test func aSettledWorkerQueuesTheThresholdBeforeAnyMilestone() async throws {
        let bench = try await RunLoopBench.make()
        defer { try? FileManager.default.removeItem(at: bench.repo.folder) }
        let setup = Setup(bench: bench)
        _ = try await setup.hold("S-1", files: ["ISSUES.md"])
        _ = try await setup.hold("S-2", files: ["DECISIONS.md"])
        _ = try await setup.hold("S-3", files: ["ROADMAP.md"])

        let loop = try await bench.loop(.items(1))
        guard case .took = try await loop.next() else {
            Issue.record("expected a settled worker")
            return
        }
        #expect(try RunFolder.digests(runFolder: bench.runFolder.url).isEmpty)
        let landing = try await bench.store.heldLandingItems()
        #expect(landing.count == 1)
        #expect(landing.first?.members.map(\.item) == ["S-1", "S-2", "S-3"])
    }

    @Test func aMilestoneQueuesResultsBelowTheThreshold() async throws {
        let bench = try await RunLoopBench.make()
        defer { try? FileManager.default.removeItem(at: bench.repo.folder) }
        let setup = Setup(bench: bench)
        _ = try await setup.hold("S-1", files: ["ISSUES.md"])
        _ = try await setup.hold("S-2", files: ["DECISIONS.md"])

        let loop = try await bench.loop(.items(1))
        guard case .took = try await loop.next() else {
            Issue.record("expected a settled worker")
            return
        }
        #expect(try await bench.store.heldLandingItems().isEmpty)
        let stop = try await loop.run()
        #expect(stop.kind == .bound)
        #expect(try RunFolder.digests(runFolder: bench.runFolder.url).last?.imminentStop == stop)
        let landing = try await bench.store.heldLandingItems()
        #expect(landing.count == 1)
        #expect(landing.first?.members.map(\.item) == ["S-1", "S-2"])
    }

    @Test func aHardAskWritesItsDigestWithoutPreparingABatch() async throws {
        let bench = try await RunLoopBench.make(order: AccountOrder(places: [.claudeCode: 1, .codex: 2]))
        defer { try? FileManager.default.removeItem(at: bench.repo.folder) }
        let setup = Setup(bench: bench)
        _ = try await setup.hold("S-1", files: ["ISSUES.md"])
        _ = try await setup.hold("S-2", files: ["DECISIONS.md"])
        _ = try await setup.hold("S-3", files: ["ROADMAP.md"])

        let loop = try await bench.loop(.items(1), adapters: bench.adapters(claude: "claude-hard-ask.jsonl"))
        let stop = try await loop.run()
        #expect(stop.kind == .hardAsk)
        #expect(try RunFolder.digests(runFolder: bench.runFolder.url).last?.imminentStop == stop)
        #expect(try await bench.store.heldLandingItems().isEmpty)
        #expect(try await bench.store.heldResults().count == 3)
    }

    @Test func onlyConfirmedLandingClearsHeldRecordsAndRemovesTheirWorktrees() async throws {
        let setup = try await Setup.make()
        defer { try? FileManager.default.removeItem(at: setup.repo.folder) }
        let one = try await setup.hold("S-1", files: ["ISSUES.md"], execution: "e1")
        let two = try await setup.hold("S-2", files: ["DECISIONS.md"])
        let combined = try #require(try await setup.batch.run(atMilestone: true).first)
        let checkout = URL(fileURLWithPath: combined.worktree)
        let pending = try await setup.outcomes.act(on: setup.landed(combined))
        #expect(pending.first?.step == .failedLanding)
        try await setup.batch.run(atMilestone: false)
        #expect(try await setup.store.heldResults().count == 2)
        #expect([one.path, two.path, checkout.path].allSatisfy { FileManager.default.fileExists(atPath: $0) })

        // The test's stand-in for a worker lands on the bare local origin.
        try await setup.repo.git.run(["push", "--quiet", "origin", "HEAD:master"], in: checkout)
        let confirmed = try await setup.outcomes.act(on: setup.landed(combined))
        #expect(confirmed.first?.step == .closed)
        try await setup.batch.run(atMilestone: false)
        #expect(try await setup.store.heldResults().isEmpty)
        #expect(try await setup.store.heldLandingItems().isEmpty)
        #expect([one.path, two.path, checkout.path].allSatisfy { !FileManager.default.fileExists(atPath: $0) })
        #expect(try await setup.store.latestOutcome(item: one.item)?.step == .closed)
        // S-127: the combined landing confirms the held execution's own result, and no other's.
        #expect(try await setup.store.latestOutcome(item: one.item, execution: "e1")?.step == .closed)
        #expect(try await setup.store.latestOutcome(item: two.item)?.execution == nil)
    }

    @Test func anOutcomeTagsOnlyTheItemsOwnActionWithItsExecution() async throws {
        let setup = try await Setup.make()
        defer { try? FileManager.default.removeItem(at: setup.repo.folder) }
        func row(_ id: String, waits: [String] = []) -> QueueItem {
            QueueItem(id: id, title: id, repository: "example/alpha", itemClass: .slice, version: "v1.0.0", lane: "L",
                      tier: .tier(1), waitsOnItems: waits, landing: "origin/master", brief: "SLICES.md", skill: "do-slice")
        }
        let session = SessionRecord(
            item: "S-1", account: .codex, startedAt: setup.clock.now, endedAt: setup.clock.now, exit: .completed,
            receipt: "Outcome: deferred to D-01", worktree: setup.repo.clone.path)
        let actions = try await setup.outcomes.act(on: session, queue: [row("S-1"), row("S-2", waits: ["S-1"])],
                                                   execution: "e1")
        // The deferral parks its dependent too, but only the item's own step came from that execution.
        #expect(actions.map(\.item) == ["S-1", "S-2"] && actions.map(\.execution) == ["e1", nil])
        #expect(try await setup.store.latestOutcome(item: "S-2", execution: "e1") == nil)
    }

    @Test func theFixtureExportsCombinedCommitsConflictIsolationAndConfirmation() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/held-batch.json"))
        let batches = try #require(export.heldBatches)
        #expect(batches.map(\.kind) == [.clean, .conflict])
        for batch in batches {
            #expect(batch.originMasterBefore == batch.originMasterAfterPreparing)
            #expect(batch.originMasterBefore == batch.batchBase)
            #expect(batch.confirmed)
        }
        #expect(batches.first?.combinedCommits.count == 3)
        #expect(batches.first?.landingItems.map(\.tier) == [1])
        #expect(batches.first?.remainingHeld == [])
        #expect(batches.first?.removedWorktrees == ["S-1", "S-2", "S-3"])
        #expect(batches.last?.combinedCommits.count == 2)
        #expect(batches.last?.landingItems.map(\.tier) == [1, 1])
        #expect(batches.last?.remainingHeld == ["S-2"])
        #expect(batches.last?.removedWorktrees == ["S-1", "S-3"])
    }

    @Test func settingsDefaultToThreeAndCanLowerTheThreshold() async throws {
        let setup = try await Setup.make()
        defer { try? FileManager.default.removeItem(at: setup.repo.folder) }
        let older = try JSONDecoder().decode(HeldSettings.self, from: Data(#"{"instruction":""}"#.utf8))
        #expect(older.batchSize == 3 && older.landingPrompt == HeldSettings.defaultLandingPrompt)
        let changed = HeldSettings(batchSize: 1, landingPrompt: "Use the repository's landing process.")
        try await setup.store.setHeldSettings(changed)
        #expect(try await setup.store.heldSettings() == changed)
        _ = try await setup.hold("S-1", files: ["ISSUES.md"])
        let queued = try #require(try await setup.batch.run(atMilestone: false).first)
        #expect(queued.brief == "Use the repository's landing process.\n\nBranch: \(queued.branch)")
    }

    @Test func aVanishedBranchIsLoggedAndDoesNotBlockTheOthers() async throws {
        let setup = try await Setup.make()
        defer { try? FileManager.default.removeItem(at: setup.repo.folder) }
        _ = try await setup.hold("S-1", files: ["ISSUES.md"])
        let vanished = try await setup.hold("S-2", files: ["DECISIONS.md"])
        _ = try await setup.hold("S-3", files: ["ROADMAP.md"])
        try await setup.repo.git.run(["worktree", "remove", vanished.path], in: setup.repo.clone)
        try await setup.repo.git.run(["branch", "-D", vanished.branch], in: setup.repo.clone)

        let queued = try await setup.batch.run(atMilestone: false)
        #expect(queued.count == 1)
        #expect(queued.first?.members.map(\.item) == ["S-1", "S-3"])
        #expect(try await setup.batch.run(atMilestone: true).isEmpty)
        let decisions = try DecisionLog.read(runFolder: setup.batch.log.runFolder.url)
        #expect(decisions.map(\.item) == ["S-2"])
        #expect(decisions.first?.reason.contains("held branch \(vanished.branch) vanished") == true)
    }
}

private struct Setup {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let batch: HeldBatch

    init(bench: RunLoopBench) {
        repo = bench.repo
        clock = bench.clock
        store = bench.store
        let manager = WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
        batch = HeldBatch(manager: manager, log: DecisionLog(store: store, runFolder: bench.runFolder))
    }

    private init(repo: TempRepo, clock: ManualClock, store: Store, batch: HeldBatch) {
        self.repo = repo
        self.clock = clock
        self.store = store
        self.batch = batch
    }

    static func make() async throws -> Setup {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let store = try Store(folder: repo.folder.appendingPathComponent("store"))
        let manager = WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
        let runFolder = RunFolder(root: repo.folder, startedAt: clock.now)
        let batch = HeldBatch(manager: manager, log: DecisionLog(store: store, runFolder: runFolder))
        return Setup(repo: repo, clock: clock, store: store, batch: batch)
    }

    var outcomes: Outcomes {
        Outcomes(store: store, git: repo.git, clock: clock, settings: OutcomeSettings())
    }

    func hold(_ item: String, files: [String], execution: String? = nil) async throws -> WorktreeRecord {
        let worktree = try await batch.manager.worktree(for: item, in: repo.clone)
        let folder = URL(fileURLWithPath: worktree.path)
        for file in files {
            _ = try await repo.commit(file, "\(item)\n", message: "\(item) \(file)", in: folder)
        }
        let session = SessionRecord(
            item: item, account: .codex, startedAt: clock.now, endedAt: clock.now, exit: .completed,
            receipt: "Outcome: held", worktree: folder.path)
        #expect(try await outcomes.act(on: session, execution: execution).first?.step == .held)
        return worktree
    }

    func landed(_ item: HeldLandingItem) -> SessionRecord {
        SessionRecord(
            item: item.id, account: .codex, startedAt: clock.now, endedAt: clock.now, exit: .completed,
            receipt: "Outcome: landed", worktree: item.worktree)
    }
}
