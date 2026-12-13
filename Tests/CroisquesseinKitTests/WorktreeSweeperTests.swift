import CroisquesseinTestSupport
import Foundation
import os
import Testing
@testable import CroisquesseinKit

@Suite struct WorktreeSweeperTests {
    @Test func cleanLandingRemovesOnlyTheRegisteredWorktreeAndKeepsItsBranch() async throws {
        let fixture = try await Fixture.make()
        let owned = try await fixture.checkout("S-85")
        let other = fixture.repo.worktreeRoot.appendingPathComponent("not-recorded")
        try await fixture.repo.git.run(["worktree", "add", "-b", "kept", other.path, "HEAD"], in: fixture.repo.clone)
        try await fixture.record(.closed, for: owned)

        await fixture.sweeper.sweep(after: owned)
        #expect(!owned.exists)
        #expect(FileManager.default.fileExists(atPath: other.path))
        #expect(try await fixture.hasBranch(owned))
        #expect(try await fixture.store.worktrees().first?.removedAt == fixture.clock.now)
    }

    @Test func dirtyAndUnconfirmedLandingsStayEvenAfterTheAbandonTime() async throws {
        let fixture = try await Fixture.make()
        let dirty = try await fixture.checkout("dirty")
        let unconfirmed = try await fixture.checkout("unconfirmed")
        let receiptOnly = try await fixture.checkout("receipt-only")
        try fixture.repo.write("local.txt", "keep me\n", in: dirty.folder)
        try await fixture.record(.closed, for: dirty)
        try await fixture.record(.landingUnconfirmed, for: unconfirmed)
        try await fixture.session(in: receiptOnly, receipt: "Outcome: landed")
        fixture.clock.advance(by: .seconds(86_401))

        let reports = OSAllocatedUnfairLock(initialState: [String]())
        var sweeper = fixture.sweeper
        sweeper.report = { message in reports.withLock { $0.append(message) } }
        await sweeper.sweep()

        #expect(dirty.exists && unconfirmed.exists && receiptOnly.exists)
        #expect(reports.withLock { $0 } == ["Kept landed worktree \(dirty.path): uncommitted changes in local.txt"])
    }

    @Test func expiryUsesTheLastSessionAndSnapshotsItsWorkBeforeRemovingTheCheckout() async throws {
        let fixture = try await Fixture.make()
        let worktree = try await fixture.checkout("abandoned")
        let snapshot = Snapshotter(git: fixture.repo.git, clock: fixture.clock)
        try fixture.repo.write("draft.txt", "recover me\n", in: worktree.folder)
        fixture.clock.advance(by: .seconds(86_400))
        try await fixture.session(in: worktree)

        await fixture.sweeper.sweep()
        #expect(worktree.exists)
        #expect(try await snapshot.latest(worktree.item, in: fixture.repo.clone) == nil)

        fixture.clock.advance(by: .seconds(86_400))
        await fixture.sweeper.sweep()
        #expect(!worktree.exists)
        let ref = Snapshotter.ref(for: worktree.item)
        #expect(try await fixture.repo.git.run(["show", "\(ref):draft.txt"], in: fixture.repo.clone) == ["recover me"])
        #expect(try await fixture.hasBranch(worktree))
    }

    @Test func activeDispatchLeaseProtectsAnExpiredWorktreeAndCannotStartDuringItsSweep() async throws {
        let fixture = try await Fixture.make()
        let worktree = try await fixture.checkout("leased")
        let lease = ItemLease(
            item: worktree.item, repository: "fixture/repo", account: .codex, run: "fixture", takenAt: fixture.clock.now)
        #expect(try await fixture.store.takeLease(lease))
        fixture.clock.advance(by: .seconds(86_400))
        await fixture.sweeper.sweep()
        #expect(worktree.exists)

        #expect(try await fixture.store.releaseLease(item: lease.item, repository: lease.repository, at: fixture.clock.now))
        #expect(try await fixture.store.claimWorktreeSweep(worktree))
        #expect(try await fixture.store.takeLease(lease) == false)
        await fixture.store.finishWorktreeSweep(item: lease.item)
        await fixture.sweeper.sweep()
        #expect(!worktree.exists)
    }

    @Test func aStackedDependentProtectsTheParentUntilItCloses() async throws {
        let fixture = try await Fixture.make()
        let parent = try await fixture.checkout("parent")
        let dependent = try await fixture.checkout("dependent", base: .branch(parent.branch))
        try await fixture.record(.closed, for: parent)

        await fixture.sweeper.sweep(after: parent)
        #expect(parent.exists)

        try await fixture.record(.closed, for: dependent)
        await fixture.sweeper.sweep(after: dependent)
        #expect(!parent.exists && !dependent.exists)
        #expect(try await fixture.hasBranch(parent))
    }

    @Test(arguments: [
        LeaseStatus.read([Lease(kind: "build", state: .holding)]),
        .read([Lease(kind: "ui-gate", state: .waiting)]),
        .failed("no reply"),
    ])
    func anExternalLeaseOrAnUnavailableLeaseReadingProtectsAnExpiredWorktree(status: LeaseStatus) async throws {
        let fixture = try await Fixture.make()
        let worktree = try await fixture.checkout("leased")
        fixture.clock.advance(by: .seconds(86_400))

        var sweeper = fixture.sweeper
        sweeper.leaseStatus = LeaseFixture(reading: status)
        await sweeper.sweep()
        #expect(worktree.exists)
    }

    @Test func aRunningSessionProtectsItsCheckoutWithoutARecordedLease() async throws {
        let fixture = try await Fixture.make()
        let worktree = try await fixture.checkout("running")
        let events = AsyncStream.makeStream(of: SessionEvent.self)
        let session = AgentSession(item: worktree.item, processGroup: 0, events: events.stream)
        let monitorClock = ManualClock(now: fixture.clock.now)
        let capture = ExitCapture(
            git: fixture.repo.git, store: fixture.store, clock: monitorClock, settings: CaptureSettings(),
            runFolder: RunFolder(root: fixture.repo.folder.appendingPathComponent("runs"), startedAt: fixture.clock.now))
        let monitor = RunawayMonitor(capture: capture, settings: RunawaySettings())
        let adapter = CodexAdapter(
            executable: Repository.fixture("bin/codex"), runner: SystemProcessRunner(), clock: monitorClock,
            environment: fixture.repo.git.environment, policy: .fixture(.codex))
        let supervision = monitor.supervise(
            session, adapter: adapter, worktree: worktree.folder, baseCommit: worktree.baseCommit, startedAt: fixture.clock.now)
        let live = LiveSessions(git: fixture.repo.git)
        let id = UUID()
        await live.begin(
            id: id, session: session, supervision: supervision, provider: .codex, startedAt: fixture.clock.now,
            worktree: worktree.folder, tailLength: 1)
        var sweeper = fixture.sweeper
        sweeper.liveSessions = live
        fixture.clock.advance(by: .seconds(86_400))
        await sweeper.sweep()
        #expect(worktree.exists)
        events.continuation.finish()
        _ = try await supervision.outcome()
        await live.finish(id: id)
    }

    @Test func engineSweepsOnItsFirstTickAndOnceADayAfterward() async throws {
        let fixture = try await Fixture.make()
        let expired = try await fixture.checkout("first")
        fixture.clock.advance(by: .seconds(86_400))
        let recent = try await fixture.checkout("second")
        let runner = SystemProcessRunner()
        let home = fixture.repo.folder.appendingPathComponent("home")
        let engine = Engine(
            store: fixture.store, support: fixture.store.fileURL.deletingLastPathComponent(), home: home,
            runner: runner, clock: fixture.clock, git: fixture.repo.git,
            identity: EngineIdentity(processID: 0, startedAt: fixture.clock.now),
            live: LiveState(runner: runner, clock: fixture.clock, home: home))

        let first = try #require(await engine.sweepIfDue(at: fixture.clock.now))
        await first.value
        #expect(!expired.exists && recent.exists)
        fixture.clock.advance(by: .seconds(86_399))
        #expect(await engine.sweepIfDue(at: fixture.clock.now) == nil)
        #expect(recent.exists)
        fixture.clock.advance(by: .seconds(1))
        let daily = try #require(await engine.sweepIfDue(at: fixture.clock.now))
        await daily.value
        #expect(!recent.exists)
        await engine.finish()
    }

    @Test func aLockedCheckoutSurvivesItsAbandonTime() async throws {
        let fixture = try await Fixture.make()
        let worktree = try await fixture.checkout("locked")
        try await fixture.repo.git.run(["worktree", "lock", worktree.path], in: fixture.repo.clone)
        fixture.clock.advance(by: .seconds(86_400))
        await fixture.sweeper.sweep()
        #expect(worktree.exists)
    }
}

private struct LeaseFixture: LeaseStatusAdapter {
    let reading: LeaseStatus
    func status(worktree: URL) async -> LeaseStatus { reading }
}

private struct Fixture {
    let repo: TempRepo
    let store: Store
    let clock = ManualClock()

    static func make() async throws -> Fixture {
        let repo = try await TempRepo.make()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        try await store.setWorktreeSettings(WorktreeSettings(abandonDays: 1))
        return Fixture(repo: repo, store: store)
    }

    var sweeper: WorktreeSweeper { WorktreeSweeper(store: store, git: repo.git, clock: clock, report: { _ in }) }

    func checkout(_ item: String, base: WorktreeBase = .originMaster) async throws -> WorktreeRecord {
        try await WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
            .worktree(for: item, in: repo.clone, base: base)
    }

    func record(_ step: OutcomeAction.Step, for record: WorktreeRecord) async throws {
        _ = try await store.recordOutcomes([OutcomeAction(
            item: record.item, outcome: .landed, step: step, reason: "fixture", branch: record.branch, at: clock.now)])
    }

    func session(in record: WorktreeRecord, receipt: String? = nil) async throws {
        try await store.recordSession(SessionRecord(
            item: record.item, account: .codex, startedAt: clock.now, endedAt: clock.now,
            exit: .completed, receipt: receipt, worktree: record.path))
    }

    func hasBranch(_ record: WorktreeRecord) async throws -> Bool {
        try await repo.git.commit("refs/heads/\(record.branch)", in: repo.clone) != nil
    }
}

private extension WorktreeRecord {
    var folder: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
}
