import CroisquesseinTestSupport
import Darwin
import Foundation
import Testing
@testable import CroisquesseinKit

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@Suite(.timeLimit(.minutes(5))) struct RecoveryTests {
    @Test("staged-direct restart")
    func restartedServiceFinishesTheOriginalCandidateExactlyOnce() async throws {
        let bench = try await RunLoopBench.make()
        let fixture = StagedDirect(bench: bench, variant: .pending)
        let run = try await fixture.loop()
        guard case .took = try await run.next() else { Issue.record("missing pending stage"); return }
        await run.requestStop(now: true)
        _ = try await run.run()
        let item = try #require(await run.items.first)
        let ticket = try #require(item.pendingTicket)
        let prior = try #require(try await bench.store.attempts().first)
        let ref = Snapshotter.ref(for: item.item)
        let snapshot = try #require(try await bench.repo.git.commit(ref, in: bench.repo.clone))
        #expect(prior.snapshot == snapshot)
        let folder = bench.store.fileURL.deletingLastPathComponent()
        await bench.store.close()

        let store = try Store(folder: folder)
        let reopened = RunLoopBench(repo: bench.repo, clock: bench.clock, store: store,
                                    runFolder: bench.runFolder, queueFile: bench.queueFile)
        let row = try #require(await run.dispatcher.workSource?.state.items.first)
        let original = await run.dispatcher
        let plan = try #require(original.stagePlan?(row))
        let dispatcher = try await reopened.loop(.items(1), adapters: [fixture], plan: plan).dispatcher
        func restart() async throws {
            let runner = SystemProcessRunner()
            let engine = Engine(store: store, support: folder, home: bench.home, runner: runner, clock: bench.clock,
                                git: bench.repo.git, identity: EngineIdentity(processID: 0, startedAt: bench.clock.now),
                                live: LiveState(runner: runner, clock: bench.clock, home: bench.home))
            try await engine.recover()
            await engine.resumePrepared(using: dispatcher)
            await engine.finish()
        }
        try await restart()
        #expect(try await store.interruptedLeases().first?.running?.ticket == ticket)
        #expect(try await store.attempts() == [prior])
        try FileManager.default.removeItem(at: ticket.status)
        try await restart()
        #expect(try await store.attempts() == [prior])
        #expect(try await store.interruptedLeases().first?.running?.ticket == ticket)
        try fixture.fixture.publish(ticket)
        let worktree = URL(fileURLWithPath: try #require(item.sessions.first?.worktree))
        try bench.repo.write("other.txt", "Keep me", in: worktree)
        try await restart()
        let extra = worktree.appendingPathComponent("other.txt")
        #expect(try String(contentsOf: extra, encoding: .utf8) == "Keep me")
        #expect(try await store.attempts() == [prior])
        try FileManager.default.removeItem(at: extra)
        try await restart()
        try await restart()
        let history = try await store.attempts()
        #expect(history.map(\.identity.stage) == ["implement", "finish"])
        #expect(history.map(\.identity.attempt) == [1, 1])
        #expect(history.last?.identity.previous == prior.identity.execution)
        #expect(try await store.interruptedLeases().isEmpty)
        #expect(try await store.leaseCount(item: item.item, repository: item.repository) == 1)
        #expect(try await store.runItems(run: prior.identity.run).count == 1)
        #expect(try await store.latestOutcome(item: item.item)?.step == .closed)
        #expect(try await store.gateAttempts().map(\.ticket) == [ticket])
        #expect(await fixture.fixture.starts == [ticket.id])
        #expect(try await bench.repo.git.commit(ref, in: bench.repo.clone) == snapshot)
        let commit = try #require(prior.preparedCommit)
        #expect(try await bench.repo.git.run(["rev-list", "--count", "origin/master..\(commit)"], in: bench.repo.clone) == ["0"])
        let next = bench.runFolder.url.appendingPathComponent("\(item.item)/brief-2.md")
        let brief = try String(contentsOf: next, encoding: .utf8)
        #expect(brief.contains(snapshot) && brief.contains(ticket.id.uuidString) && brief.contains(prior.evidence))
        print("Restarted \(ref) \(snapshot), stages \(history.map(\.identity.stage)), gate \(ticket.id), launches \(await fixture.fixture.starts.count)\n\(brief)")
        await store.close()
    }

    @Test func serviceRestartObservesTheOriginalTicketThroughCompletion() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let clock = ManualClock()
        let store = try Store(folder: folder.url)
        let original = RunService(folder: folder.url, clock: clock, home: home.url)
        let fixture = GateFixture()
        let gate = fixture.gate(in: folder.url)
        let (live, initial) = try await original.verify(gate)
        #expect(initial == .pending)
        await original.stop()
        let service = RunService(folder: folder.url, clock: clock, home: home.url)
        await service.start()
        let (resumed, current) = try await service.verify(gate)
        #expect(current == .pending)
        #expect(resumed.ticket == live.ticket)
        try fixture.publish(live.ticket)
        let (finished, final) = try await service.verify(gate)
        let starts = await fixture.starts
        let rows = try await store.gateAttempts()
        #expect(final == .passed)
        #expect(starts == [live.ticket.id])
        #expect(rows == [finished])
        print("Restart \(initial) → \(current) → \(final), ticket \(live.ticket.id), starts \(starts.count), keys \(rows.count)")
        await service.stop()
    }

    @Test func recoveryReadsTerminalStatusWithoutANewRequest() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let clock = ManualClock()
        let store = try Store(folder: folder.url)
        let original = RunService(folder: folder.url, clock: clock, home: home.url)
        let fixture = GateFixture()
        let gate = fixture.gate(in: folder.url)
        let ticket = try await original.verify(gate).0.ticket
        await original.stop()
        try fixture.publish(ticket)
        let restarted = RunService(folder: folder.url, clock: clock, home: home.url)
        await restarted.start()
        await restarted.stop()
        let rows = try await store.gateAttempts()
        #expect(rows.first?.verdict(permitsPass: true) == .passed)
        #expect(await fixture.starts == [ticket.id])
    }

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
        try await pollUntil(every: .milliseconds(10)) { initial.refreshedWhileOwned() != nil }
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
        try await bench.run { try await anIntentionalStopReleasesItsLease(on: bench) }
    }
    private func anIntentionalStopReleasesItsLease(on bench: EngineBench) async throws {
        let item = "S-901"
        let answer = try await bench.client.work(.drop(item: item, repository: EngineBench.repository, account: .codex))
        guard case .started = answer else { Issue.record("Fixture dispatch refused: \(answer)"); return }

        let running = try #require(try await bench.store.interruptedLeases().first?.running)
        #expect(running.process != nil)
        await bench.service.stop()

        let record = try #require(try await bench.store.sessions(item: item).first)
        #expect(record.exit == .killed)
        let attempts = try await bench.store.attempts()
        let reserved = try #require(running.attempt)
        #expect(attempts.map(\.identity) == [reserved])
        #expect(attempts.first?.exit == "killed")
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

extension RecoveryTests {
    @Test func aPreSpawnCrashAndAnInterruptedCaptureSurviveReopeningAndReplay() async throws {
        let bench = try await EngineBench.make(start: false)
        let item = "S-900"
        let run = "same-run"
        let root = bench.runs.appendingPathComponent(run)
        let original = "Outcome: landed\nprivate fixture text"
        for repository in ["alpha", "beta"] {
            let lease = ItemLease(item: item, repository: repository, account: .codex, run: run, takenAt: bench.clock.now)
            try #require(try await bench.store.takeLease(lease))
            let identity = try await bench.store.attemptIdentity(
                repository: repository, item: item, run: run, account: .codex)
            let running = RunningSession(
                account: .codex, startedAt: bench.clock.now, worktree: "", baseCommit: "base", runFolder: root.path,
                attempt: identity)
            _ = try await bench.store.recordRunningSession(running, lease: lease)
            if repository == "beta" {
                let partial = SessionRecord(
                    item: item, account: .codex, session: "worker", startedAt: bench.clock.now,
                    endedAt: bench.clock.now, exit: .completed, receipt: original,
                    worktree: "", tail: ["partial"], tokens: TokenCounts(input: 42))
                #expect(try await bench.store.checkpoint(partial, lease: lease, observedUsage: true) == identity)
            }
        }
        await bench.store.close()
        let store = try Store(folder: bench.store.fileURL.deletingLastPathComponent())
        let recovery = Recovery(store: store, git: bench.repo.git, clock: bench.clock,
                                support: bench.runs.deletingLastPathComponent(), home: bench.repo.folder)
        try await recovery.settle()
        let receipts = try await store.attempts()
        try #require(receipts.count == 2)
        let first = receipts[0], second = receipts[1]
        #expect(first.identity.lifecycle != second.identity.lifecycle)
        #expect(first.identity.previous == nil && second.identity.previous == nil)
        #expect(first.missing.contains("receipt") && first.missing.contains("usage"))
        #expect(first.usage == nil)
        #expect(second.usage?.input == 42)
        #expect(second.exit == "crashed" && second.reportedOutcome == nil)
        #expect(!second.summary.contains("private"))
        let sessions = try await store.sessions()
        #expect(sessions.map(\.receipt) == [nil, original])
        #expect(sessions.last?.tail == ["partial"])
        let path = root.appendingPathComponent(second.evidence).deletingLastPathComponent()
        #expect(try String(contentsOf: path.appendingPathComponent("receipt.md"), encoding: .utf8) == original)
        let next = try await store.attemptIdentity(
            repository: "beta", item: item, run: "other", account: .claudeCode, handoff: true)
        #expect(next.previous == second.identity.execution)
        #expect(next.lifecycle == second.identity.lifecycle && next.attempt == 2)
        #expect(next.stage == "handoff")
        let files = root.appendingPathComponent("attempts")
        let names = try FileManager.default.contentsOfDirectory(atPath: files.path).sorted()
        #expect(names.count == 4)
        try await recovery.settle()
        #expect(try await store.attempts() == receipts)
        #expect(try await store.sessions() == sessions)
        #expect(try FileManager.default.contentsOfDirectory(atPath: files.path).sorted() == names)
        await store.close()
        await bench.service.stop()
    }

    @Test func unattendedDispatchReservesOneAttemptForOneWorker() async throws {
        let bench = try await EngineBench.make()
        let request = RunRequest(mode: .unattended, bound: .items(1))
        let reply = try await bench.client.send(.runControl(.start(request), requestID: UUID()))
        let run = try #require(reply.hostedRun?.run)
        await bench.service.waitForRun()
        let attempts = try await bench.store.attempts()
        #expect(attempts.count == 1)
        let receipt = try #require(attempts.first)
        #expect(receipt.identity.run == run)
        #expect(receipt.identity.repository == EngineBench.repository)
        #expect(receipt.identity.skill == "do-slice")
        #expect(receipt.identity.item == "S-901")
        #expect(receipt.reportedOutcome == .built)
        await bench.service.stop()
    }
}
