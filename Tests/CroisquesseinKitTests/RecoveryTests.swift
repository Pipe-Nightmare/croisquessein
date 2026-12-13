import CroisquesseinTestSupport
import Darwin
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct RecoveryTests {
    @Test func aGoneWorkerLeavesOneCrashRecordWithItsUncommittedWork() async throws {
        let bench = try await EngineBench.make()
        let worker = try process("/bin/sleep", ["30"])
        defer { worker.signal(SIGKILL) }
        let identity = try #require(worker.sessionIdentity)
        worker.signal(SIGKILL)
        _ = await worker.exit()

        let lease = try await seed(bench, item: "recover", identity: identity, createWorktree: true)
        let recovery = recovery(bench)
        try await recovery.settle()
        let first = try #require(try await bench.store.sessions(item: lease.item).first)
        #expect(first.exit == .crashed(reason: "agent restarted"))
        let snapshot = try #require(first.snapshot)
        #expect(try await bench.repo.git.run(["show", "\(snapshot):uncommitted.txt"], in: bench.repo.clone) == ["save this"])
        #expect(try await bench.repo.git.run(
            ["status", "--porcelain"], in: URL(fileURLWithPath: first.worktree)) == ["?? uncommitted.txt"])
        let folder = try #require(first.folder)
        #expect(try RunFolder.read(sessionFolder: URL(fileURLWithPath: folder)) == first)
        #expect(try await bench.store.liveLease(item: lease.item, repository: lease.repository) == nil)

        bench.clock.advance(by: .seconds(1))
        try await recovery.settle()
        #expect(try await bench.store.sessions(item: lease.item) == [first])
        #expect(try await bench.store.takeLease(lease))
        _ = try await bench.store.releaseLease(item: lease.item, repository: lease.repository, at: bench.clock.now)
        await bench.service.stop()
    }

    @Test func recoveryStopsOnlyTheMatchingGroupAndItsChild() async throws {
        let bench = try await EngineBench.make()
        let worker = try process("/bin/bash", ["-c", "/bin/sleep 30 & echo $!; wait"])
        let sibling = try process("/bin/sleep", ["30"])
        defer {
            worker.signal(SIGKILL)
            sibling.signal(SIGKILL)
        }
        var lines = worker.lines.makeAsyncIterator()
        let line = try #require(await lines.next())
        let child = try #require(Int32(line))
        let identity = try #require(worker.sessionIdentity)
        let siblingIdentity = try #require(sibling.sessionIdentity)
        #expect(getpgid(child) == identity.group)
        #expect(SessionProcessIdentity.read(group: identity.group) == identity)
        let lease = try await seed(bench, item: "survivor", identity: identity)

        try await recovery(bench).settle()

        // exit() waits for the inherited output descriptors too, so a surviving child
        // holding them would leave this blocked until the sleep expired.
        #expect(SessionProcessIdentity.read(group: siblingIdentity.group) == siblingIdentity)
        guard SessionProcessIdentity.read(group: identity.group) == nil else {
            Issue.record("The matching fixture leader survived recovery")
            return
        }
        #expect(await worker.exit().reason == .signalled(SIGKILL))
        #expect(try await bench.store.liveLease(item: lease.item, repository: lease.repository) == nil)
        await bench.service.stop()
    }

    @Test func supervisionCanRefreshAChangedExecutableWhileItStillOwnsTheProcess() async throws {
        let bench = try await EngineBench.make()
        let marker = bench.repo.folder.appendingPathComponent("exec-now")
        let script = #"while [ ! -f "$1" ]; do /bin/sleep 0.02; done; exec /bin/sleep 30"#
        let process = try process("/bin/bash", ["-c", script, "fixture", marker.path])
        defer { process.signal(SIGKILL) }
        let initial = try #require(process.sessionIdentity)
        let lease = try await seed(bench, item: "exec", identity: initial)
        try Data().write(to: marker)
        for _ in 0..<100 {
            if initial.refreshedWhileOwned() != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let updated = try #require(initial.refreshedWhileOwned())
        #expect(updated.executable == "/bin/sleep")
        let clock = bench.clock
        let session = AgentSession(item: lease.item, process: process, parser: CodexEventParser(now: { clock.now }))
        var capture = ExitCapture(
            git: bench.repo.git, store: bench.store, clock: clock, settings: CaptureSettings(),
            runFolder: RunFolder(url: bench.runs.appendingPathComponent(lease.run)))
        capture.runningLease = lease

        await capture.refreshProcessIdentity(session)

        #expect(try await bench.store.interruptedLeases().first?.running?.process == updated)
        try await recovery(bench).settle()
        #expect(SessionProcessIdentity.read(group: process.processGroup) == nil)
        await bench.service.stop()
    }

    @Test(arguments: ["start", "executable"])
    func aMismatchedIdentityReleasesTheLeaseWithoutSignalling(field: String) async throws {
        let bench = try await EngineBench.make()
        let worker = try process("/bin/sleep", ["30"])
        defer { worker.signal(SIGKILL) }
        let identity = try #require(worker.sessionIdentity)
        let wrong = SessionProcessIdentity(
            group: identity.group, startedSeconds: identity.startedSeconds,
            startedMicroseconds: identity.startedMicroseconds + (field == "start" ? 1 : 0),
            executable: field == "executable" ? "/bin/sh" : identity.executable)
        let lease = try await seed(bench, item: "mismatch", identity: wrong)

        try await recovery(bench).settle()

        #expect(SessionProcessIdentity.read(group: identity.group) == identity)
        #expect(try await bench.store.liveLease(item: lease.item, repository: lease.repository) == nil)
        #expect(try await bench.store.sessions(item: lease.item).map(\.exit) == [.crashed(reason: "agent restarted")])
        await bench.service.stop()
    }

    @Test func theFirstDispatchSettlesALegacyLeaseAndLeavesAFutureSchedule() async throws {
        let bench = try await EngineBench.make(start: false)
        let item = "S-901"
        let lease = ItemLease(
            item: item, repository: EngineBench.repository, account: .codex, run: "interrupted", takenAt: bench.clock.now)
        try #require(try await bench.store.takeLease(lease))
        let bound = RunBound.items(1)
        try await bench.store.recordRunStart(run: lease.run, bound: bound, at: bench.clock.now)
        let previous = RunStop(kind: .bound, reason: "finished", at: bench.clock.now, taken: 0)
        try await bench.store.recordRunStart(run: "finished", bound: bound, at: bench.clock.now)
        try await bench.store.recordRunStop(previous, run: "finished")
        let scheduler = RunScheduler(store: bench.store, clock: bench.clock)
        let pending = try await scheduler.schedule(
            RunRequest(mode: .unattended, bound: bound), at: RunReset(provider: .codex, at: bench.clock.now + 600))

        let action = WorkAction.drop(item: item, repository: lease.repository, account: .codex)
        let firstAnswer = try await bench.client.work(action)
        #expect(try await bench.store.sessions(item: item).first?.exit == .crashed(reason: "agent restarted"))
        let answer: WorkAnswer
        if case .refused(let reasons) = firstAnswer {
            // The queue read is asynchronous; recovery must already be complete even if the
            // first request reaches dispatch before the queue has produced its first reading.
            #expect(reasons == ["S-901 is not in the queue"])
            await bench.service.liveState().settled()
            answer = try await bench.client.work(action)
        } else {
            answer = firstAnswer
        }
        guard case .started(let decision) = answer else {
            Issue.record("Dispatch should cross recovery before checking the old lease: \(answer)")
            await bench.service.stop()
            return
        }

        #expect(decision.run != lease.run)
        #expect(try await bench.store.leaseCount(item: item, repository: lease.repository) == 2)
        let runs = try await bench.store.runs()
        #expect(runs.first { $0.run == "finished" }?.stop == previous)
        #expect(runs.first { $0.run == lease.run }?.stop?.kind == .agentRestarted)
        #expect(runs.first { $0.run == lease.run }?.stop?.reason == "agent restarted: S-901")
        #expect(try await scheduler.pending() == pending)
        await bench.service.stop()
    }

    @Test func aFailedSnapshotKeepsItsLeaseAndBlocksDispatchAndDueSchedules() async throws {
        let bench = try await EngineBench.make(start: false)
        let lease = ItemLease(
            item: "S-901", repository: EngineBench.repository, account: .codex,
            run: "interrupted", takenAt: bench.clock.now)
        try #require(try await bench.store.takeLease(lease))
        let unavailableTree = bench.repo.folder.appendingPathComponent("not-a-checkout")
        try FileManager.default.createDirectory(at: unavailableTree, withIntermediateDirectories: false)
        let running = RunningSession(
            account: lease.account, startedAt: lease.takenAt, worktree: unavailableTree.path, baseCommit: "",
            runFolder: bench.runs.appendingPathComponent(lease.run).path)
        _ = try await bench.store.recordRunningSession(running, lease: lease)
        let scheduler = RunScheduler(store: bench.store, clock: bench.clock)
        let schedule = try await scheduler.schedule(
            RunRequest(mode: .unattended, bound: .items(1)),
            at: RunReset(provider: .codex, at: bench.clock.now + 1))
        bench.clock.advance(by: .seconds(1))

        let answer = try await bench.client.work(.drop(item: lease.item, repository: lease.repository, account: .codex))

        #expect(answer == .failed("the background service's store is unavailable"))
        #expect(try await scheduler.pending() == schedule)
        #expect(try await bench.store.liveLease(item: lease.item, repository: lease.repository) == lease)
        #expect(try await bench.store.sessions(item: lease.item).isEmpty)
        await bench.service.stop()
    }

    @Test func aSessionCapturedBeforeTheCrashIsNotCapturedTwice() async throws {
        let bench = try await EngineBench.make()
        let lease = try await seed(bench, item: "captured", identity: nil)
        let captured = SessionRecord(
            item: lease.item, account: lease.account, startedAt: bench.clock.now, endedAt: bench.clock.now,
            exit: .completed, worktree: "")
        try await bench.store.recordSession(captured, leaseUpdate: .captured(lease))

        try await recovery(bench).settle()

        #expect(try await bench.store.sessions(item: lease.item) == [captured])
        #expect(try await bench.store.interruptedLeases().isEmpty)
        await bench.service.stop()
    }

    @Test func anIntentionalStopUsesTheLiveWorkerAndReleasesItsLease() async throws {
        let bench = try await EngineBench.make(hold: true)
        defer { try? bench.releaseWorker() }
        let item = "S-901"
        let answer = try await bench.client.work(.drop(item: item, repository: EngineBench.repository, account: .codex))
        guard case .started = answer else { Issue.record("Fixture dispatch refused: \(answer)"); return }

        let running = try #require(try await bench.store.interruptedLeases().first?.running)
        #expect(running.process != nil)
        await bench.service.stop()

        let record = try #require(try await bench.store.sessions(item: item).first)
        #expect(record.exit == .killed)
        #expect(try await bench.store.interruptedLeases().isEmpty)
    }

    private func process(_ executable: String, _ arguments: [String]) throws -> RunningProcess {
        var request = ProcessRequest(executable: URL(fileURLWithPath: executable), arguments: arguments)
        request.tracksSessionIdentity = true
        return try SystemProcessRunner().start(request)
    }

    private func seed(
        _ bench: EngineBench, item: String, identity: SessionProcessIdentity?, createWorktree: Bool = false
    ) async throws -> ItemLease {
        let lease = ItemLease(
            item: item, repository: EngineBench.repository, account: .codex,
            run: "fixture", takenAt: bench.clock.now)
        try #require(try await bench.store.takeLease(lease))
        var path = ""
        var base = ""
        if createWorktree {
            let worktrees = WorktreeManager(
                git: bench.repo.git, store: bench.store, root: bench.repo.worktreeRoot, clock: bench.clock)
            let tree = try await worktrees.worktree(for: item, in: bench.repo.clone)
            try bench.repo.write("uncommitted.txt", "save this\n", in: URL(fileURLWithPath: tree.path))
            path = tree.path
            base = tree.baseCommit
        }
        let running = RunningSession(
            account: lease.account, startedAt: lease.takenAt, worktree: path, baseCommit: base,
            runFolder: bench.runs.appendingPathComponent(lease.run).path, process: identity)
        _ = try await bench.store.recordRunningSession(running, lease: lease)
        return lease
    }

    private func recovery(_ bench: EngineBench) -> Recovery {
        Recovery(store: bench.store, git: bench.repo.git, clock: bench.clock,
                 support: bench.runs.deletingLastPathComponent(), home: bench.repo.folder)
    }
}
