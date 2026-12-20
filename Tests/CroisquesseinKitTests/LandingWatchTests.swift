import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// S-92: the agent follows pull requests and Lockkeeper merge queues between and during runs.
@Suite struct LandingWatchTests {
    private static let fixtures = Repository.fixture(".")
    private static let openPR = #"{"state":"open","autoMerge":true,"mergeState":"clean","checks":[{"name":"test","state":"running"}]}"#

    private static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    private static func prStatusCommand() -> String {
        quote(fixtures.appendingPathComponent("bin/pr-status").standardizedFileURL.path)
    }

    private static func forgeFixture(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent("forge/\(name).json"), encoding: .utf8)
    }

    private static func lockkeeperJSON(
        scenario: String, branch: String, observedAt: Double, expiresAt: Double, key: String = "example"
    ) throws -> Data {
        var text = try String(
            contentsOf: fixtures.appendingPathComponent("lockkeeper/scenarios/\(scenario)/queue-observation-v2.json"),
            encoding: .utf8)
        text = text.replacingOccurrences(of: #""key": "example""#, with: #""key": "\#(key)""#)
        text = text.replacingOccurrences(of: #""observed_at": 1100"#, with: #""observed_at": \#(Int(observedAt))"#)
        text = text.replacingOccurrences(of: #""expires_at": 1220"#, with: #""expires_at": \#(Int(expiresAt))"#)
        text = text.replacingOccurrences(of: "croisquessein/S-921", with: branch)
        text = text.replacingOccurrences(of: "croisquessein/S-922", with: branch)
        text = text.replacingOccurrences(of: "croisquessein/S-903", with: branch)
        return Data(text.utf8)
    }

    /// Counts invocations of `pr-status` while delegating execution to the real process runner.
    private final class CountingRunner: ProcessRunner, @unchecked Sendable {
        private let lock = NSLock()
        private var prCalls: [String] = []
        private let holdPattern: String?
        private var heldGate: URL?

        init(holdPattern: String? = nil, heldGate: URL? = nil) {
            self.holdPattern = holdPattern
            self.heldGate = heldGate
        }

        var prStatusCalls: [String] { lock.withLock { prCalls } }

        func start(_ request: ProcessRequest) throws -> RunningProcess {
            let cmd = request.arguments.last ?? ""
            if cmd.contains("pr-status") {
                lock.withLock { prCalls.append(cmd) }
                if let holdPattern, cmd.contains(holdPattern), let heldGate {
                    let wrapped = ProcessRequest(
                        executable: URL(fileURLWithPath: "/bin/sh"),
                        arguments: ["-c", FixtureWorker.hold(until: quote(heldGate.path)) + "\n" + cmd],
                        environment: request.environment, workingDirectory: request.workingDirectory)
                    return try SystemProcessRunner().start(wrapped)
                }
            }
            return try SystemProcessRunner().start(request)
        }
    }

    private struct WatchBench {
        static let prRepo = "example/alpha"
        static let queueRepo = "example/beta"

        let repo: TempRepo
        let folder: URL
        let home: URL
        let lockkeeperHome: URL
        let clock: ManualClock
        let runner: CountingRunner
        let service: RunService
        let client: ServiceClient
        let store: Store

        static func make(
            now: Date = Date(timeIntervalSince1970: 1_800_000_000),
            runner: CountingRunner? = nil,
            start: Bool = true
        ) async throws -> WatchBench {
            let repo = try await TempRepo.make()
            let folder = repo.folder.appendingPathComponent("store")
            let home = repo.folder.appendingPathComponent("home")
            let lockkeeperHome = repo.folder.appendingPathComponent("lockkeeper")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: lockkeeperHome, withIntermediateDirectories: true)
            let clock = ManualClock(now: now)
            let runner = runner ?? CountingRunner()
            let service = RunService(
                folder: folder, clock: clock, home: home, processRunner: runner, checkoutGit: repo.git)
            let client = ServiceClient(connector: InProcessServiceConnector(service: service))
            let store = try Store(folder: folder)
            try await store.setOutcomeSettings(OutcomeSettings(pullRequestStatusCommand: prStatusCommand()))
            try await store.setMergeQueueSettings(MergeQueueSettings(rows: [
                .init(repository: queueRepo, key: "example", home: lockkeeperHome.path),
            ]))
            try await store.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path))
            if start {
                await service.start()
            }
            return WatchBench(
                repo: repo, folder: folder, home: home, lockkeeperHome: lockkeeperHome,
                clock: clock, runner: runner, service: service, client: client, store: store)
        }

        func makeWorktree(item: String, commitFile: String) async throws -> (record: WorktreeRecord, url: URL) {
            let manager = WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
            let record = try await manager.worktree(for: item, in: repo.clone)
            let url = URL(fileURLWithPath: record.path, isDirectory: true)
            try repo.write(commitFile, "work for \(item)\n", in: url)
            try await repo.git.run(["add", commitFile], in: url)
            try await repo.git.run(["commit", "-m", "work \(item)"], in: url)
            return (record, url)
        }

        func publishSquash(for item: String) async throws -> String {
            let commit = try await repo.advanceRemote("merged-\(item).md")
            return commit
        }

        func writeLockkeeper(scenario: String, branch: String, expired: Bool = false) throws {
            let now = clock.now.timeIntervalSince1970
            let observed = expired ? now - 300 : now - 10
            let expires = expired ? now - 60 : now + 600
            let data = try lockkeeperJSON(scenario: scenario, branch: branch, observedAt: observed, expiresAt: expires)
            try data.write(to: lockkeeperHome.appendingPathComponent("queue-observation-v2.json"), options: .atomic)
        }

        func seedPullRequest(item: String, number: Int, worktree: WorktreeRecord) async throws {
            let follow = PullRequestFollow(number: number, worktree: worktree.path, nextPollAt: clock.now)
            let action = OutcomeAction(
                item: item, outcome: .pullRequest, step: .awaitingMerge,
                reason: "waiting for pull request #\(number)", branch: worktree.branch, repository: Self.prRepo,
                pullRequest: follow, at: clock.now)
            _ = try await store.recordOutcomes([action])
        }

        func seedQueued(item: String, worktree: WorktreeRecord) async throws {
            let action = OutcomeAction(
                item: item, outcome: .queued, step: .followingQueue,
                reason: "waiting for Lockkeeper status", branch: worktree.branch, repository: Self.queueRepo,
                at: clock.now)
            _ = try await store.recordOutcomes([action])
        }

        func writePRResponses(number: Int, worktree: URL, responses: [String]) throws {
            let exclude = repo.clone.appendingPathComponent(".git/info/exclude")
            let existing = (try? String(contentsOf: exclude, encoding: .utf8)) ?? ""
            if !existing.contains(".pr-status/") {
                try (existing + "\n.pr-status/\n").write(to: exclude, atomically: true, encoding: .utf8)
            }
            for (index, body) in responses.enumerated() {
                try repo.write(".pr-status/\(number)/\(index + 1).json", body, in: worktree)
            }
        }

        func waitUntil(_ condition: () async throws -> Bool) async throws {
            for _ in 0..<250 {
                if try await condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    // MARK: - S-127: a remote dispatch's execution followed through its own landing

    /// Records a remote start of `execution` of `item`, as S-125 settles one.
    private static func dispatched(_ item: String, repository: String, execution: String, bench: WatchBench) async throws {
        let client = UUID()
        let request = RemoteActionRequest(action: .dispatch(target: String(repeating: "c", count: RemoteDispatchTarget.length)))
        _ = try await bench.store.claimRemoteAction(client: client, request: request, at: bench.clock.now)
        try await bench.store.bindRemoteDispatch(client: client, request: request.id, item: item, repository: repository)
        try await bench.store.settleRemoteAction(client: client, request: request.id, result: .applied,
                                                 dispatch: .init(account: .codex, execution: execution))
    }

    /// What every enrolled reader's Board says of each followed execution, by item.
    private static func followed(_ bench: WatchBench) async throws -> [String: RemoteBoardState.Execution.State] {
        let board = RemoteBoardState(snapshot: try await bench.client.snapshot(), host: .init(version: 1, name: "S"),
                                     followed: await bench.service.followedExecutions())
        return Dictionary(uniqueKeysWithValues: board.executions.map { ($0.item, $0.state) })
    }

    @Test func aFollowedExecutionStaysShortOfConfirmedUntilTheStudiosOwnCheckFindsItOnMaster() async throws {
        let bench = try await WatchBench.make(start: false)
        let pr = try await bench.makeWorktree(item: "S-901", commitFile: "pr.txt")
        let mq = try await bench.makeWorktree(item: "S-902", commitFile: "mq.txt")
        let unlisted = try await bench.makeWorktree(item: "S-903", commitFile: "un.txt")
        // The forge first says merged with a commit not on origin/master, then names the real one.
        let mergeCommit = try await bench.publishSquash(for: "S-901")
        let merged = try Self.forgeFixture("merged")
        try bench.writePRResponses(number: 12, worktree: pr.url, responses: [
            merged.replacingOccurrences(of: "__MERGE_COMMIT__", with: String(repeating: "d", count: 40)),
            merged.replacingOccurrences(of: "__MERGE_COMMIT__", with: mergeCommit),
        ])
        // Lockkeeper lists S-902 gating and does not list S-903 at all.
        try bench.writeLockkeeper(scenario: "gating", branch: mq.record.branch)
        var follow = OutcomeAction(
            item: "S-901", outcome: .pullRequest, step: .awaitingMerge, reason: "waiting for pull request #12",
            branch: pr.record.branch, repository: WatchBench.prRepo,
            pullRequest: PullRequestFollow(number: 12, worktree: pr.record.path, nextPollAt: bench.clock.now),
            at: bench.clock.now)
        follow.execution = "e901"
        var queued = [mq, unlisted].map { worktree in
            OutcomeAction(item: worktree.record.item, outcome: .queued, step: .followingQueue,
                          reason: "waiting for Lockkeeper status", branch: worktree.record.branch,
                          repository: WatchBench.queueRepo, at: bench.clock.now)
        }
        queued[0].execution = "e902"
        queued[1].execution = "e903"
        _ = try await bench.store.recordOutcomes([follow] + queued)
        for (item, repository) in [("S-901", WatchBench.prRepo), ("S-902", WatchBench.queueRepo), ("S-903", WatchBench.queueRepo)] {
            try await Self.dispatched(item, repository: repository, execution: "e" + item.dropFirst(2), bench: bench)
        }
        await bench.service.start()
        await bench.service.landingWatch()?.settled()

        // Merged on the forge but not yet found on master, gating, and an unreadable source: none confirmed.
        #expect(try await Self.followed(bench) == ["S-901": .landing, "S-902": .gating, "S-903": .unavailable])

        // The queue rejects S-902: a repair item holds it, and it reads rejected.
        try bench.writeLockkeeper(scenario: "rejected", branch: mq.record.branch)
        await bench.clock.waitForSleepers(2)
        bench.clock.advance(by: LandingWatch.queuePollInterval)
        try await bench.waitUntil { try await bench.store.latestOutcome(item: "S-902")?.step == .repair }
        await bench.service.landingWatch()?.settled()
        #expect(try await Self.followed(bench)["S-902"] == .rejected)

        // The forge's next answer names a commit the Studio finds on master: confirmed, and the
        // confirmation is that execution's own.
        await bench.clock.waitForSleepers(2)
        bench.clock.advance(by: PullRequestFollower.pollInterval - LandingWatch.queuePollInterval)
        try await bench.waitUntil { try await bench.store.latestOutcome(item: "S-901")?.step == .closed }
        await bench.service.landingWatch()?.settled()
        #expect(try await Self.followed(bench)["S-901"] == .confirmed)
        #expect(try await bench.store.latestOutcome(item: "S-901", execution: "e901")?.step == .closed)
        #expect(try await bench.store.latestOutcome(item: "S-902", execution: "e902")?.repair != nil)

        await bench.service.stop()
        await bench.store.close()
    }

    @Test func aQueueObservationNeverStartsADirectGate() async throws {
        let bench = try await WatchBench.make(start: false)
        let mq = try await bench.makeWorktree(item: "S-902", commitFile: "mq.txt")
        try bench.writeLockkeeper(scenario: "gating", branch: mq.record.branch)
        try await bench.seedQueued(item: "S-902", worktree: mq.record)
        await bench.service.start()
        await bench.service.landingWatch()?.settled()
        let snapshot = try await bench.client.snapshot()
        guard case .followed(let journey, _, _) = snapshot.journeys?["S-902"] else {
            await bench.service.stop()
            Issue.record("Missing queue journey")
            return
        }
        #expect(journey.state == .gating)
        // Every direct invocation must first create a persistent reservation.
        #expect(try await bench.store.gateAttempts().isEmpty)
        await bench.service.stop()
    }

    // MARK: - 1. No run: PR merges and queue entry lands, both closed and worktrees swept

    @Test func noRunClosesMergedPullRequestAndLandedQueueEntryAndSweepsWorktrees() async throws {
        let bench = try await WatchBench.make(start: false)
        let prWT = try await bench.makeWorktree(item: "S-901", commitFile: "pr.txt")
        let mqWT = try await bench.makeWorktree(item: "S-902", commitFile: "mq.txt")
        let mergeCommit = try await bench.publishSquash(for: "S-901")
        let mergedJSON = try Self.forgeFixture("merged").replacingOccurrences(of: "__MERGE_COMMIT__", with: mergeCommit)
        try bench.writePRResponses(number: 12, worktree: prWT.url, responses: [Self.openPR, mergedJSON])
        try bench.writeLockkeeper(scenario: "gating", branch: mqWT.record.branch)

        try await bench.seedPullRequest(item: "S-901", number: 12, worktree: prWT.record)
        try await bench.seedQueued(item: "S-902", worktree: mqWT.record)

        for item in ["S-901", "S-902"] {
            try await bench.store.recordSession(SessionRecord(
                item: item, account: .codex, startedAt: bench.clock.now - 60, endedAt: bench.clock.now,
                exit: .completed, worktree: "", tokens: TokenCounts(input: 500)))
        }
        await bench.service.start()
        await bench.service.landingWatch()?.settled()

        // First poll: PR is open, merge queue entry is gating.
        #expect(try await bench.store.latestOutcome(item: "S-901")?.step == .awaitingMerge)
        #expect(try await bench.store.latestOutcome(item: "S-902")?.step == .followingQueue)
        let midSnapshot = try await bench.client.snapshot()
        if case .followed(let journey, _, _) = midSnapshot.journeys?["S-902"] {
            #expect(journey.state == .gating)
        } else {
            Issue.record("expected gating journey in snapshot, got \(String(describing: midSnapshot.journeys))")
        }

        // Move Lockkeeper to landed and advance past queuePollInterval.
        try bench.writeLockkeeper(scenario: "landed", branch: mqWT.record.branch)
        await bench.clock.waitForSleepers(2)
        bench.clock.advance(by: LandingWatch.queuePollInterval)
        try await bench.waitUntil { try await bench.store.latestOutcome(item: "S-902")?.step == .closed }
        await bench.service.landingWatch()?.settled()
        #expect(try await bench.store.latestOutcome(item: "S-902")?.step == .closed)
        #expect(try await bench.store.liveWorktree(item: "S-902", repository: bench.repo.clone.path) == nil)
        #expect(!FileManager.default.fileExists(atPath: mqWT.url.path))

        // Advance remaining time to PullRequestFollower.pollInterval so PR closes too.
        await bench.clock.waitForSleepers(2)
        bench.clock.advance(by: PullRequestFollower.pollInterval - LandingWatch.queuePollInterval)
        try await bench.waitUntil { try await bench.store.latestOutcome(item: "S-901")?.step == .closed }
        await bench.service.landingWatch()?.settled()
        #expect(try await bench.store.latestOutcome(item: "S-901")?.step == .closed)
        #expect(try await bench.store.liveWorktree(item: "S-901", repository: bench.repo.clone.path) == nil)
        #expect(!FileManager.default.fileExists(atPath: prWT.url.path))

        // No run was ever started; snapshot carries both confirmed landings.
        #expect(try await bench.store.runs().isEmpty)
        let finalSnapshot = try await bench.client.snapshot()
        #expect(finalSnapshot.queue.landing("S-901") == ItemLanding(item: "S-901", state: .confirmed))
        #expect(finalSnapshot.queue.landing("S-902") == ItemLanding(item: "S-902", state: .confirmed))
        #expect(finalSnapshot.metrics.account(.codex)?.period(days: 7)?.figures.completedItems == 2)

        await bench.service.stop()
        await bench.store.close()
    }

    // MARK: - 2. Failed PR check and rejected queue entry each make one repair item

    @Test func failedPullRequestCheckAndRejectedQueueEntryEachMakeOneRepairItem() async throws {
        let bench = try await WatchBench.make(start: false)
        let prWT = try await bench.makeWorktree(item: "S-901", commitFile: "pr.txt")
        let mqWT = try await bench.makeWorktree(item: "S-902", commitFile: "mq.txt")
        try bench.writePRResponses(number: 12, worktree: prWT.url, responses: [try Self.forgeFixture("check-failed")])
        try bench.writeLockkeeper(scenario: "rejected", branch: mqWT.record.branch)

        try await bench.seedPullRequest(item: "S-901", number: 12, worktree: prWT.record)
        try await bench.seedQueued(item: "S-902", worktree: mqWT.record)

        await bench.service.start()
        await bench.service.landingWatch()?.settled()

        #expect(try await bench.store.latestOutcome(item: "S-901")?.step == .repair)
        #expect(try await bench.store.latestOutcome(item: "S-902")?.step == .repair)

        let prRepairs = try await bench.store.repairItems(item: "S-901")
        #expect(prRepairs.count == 1)
        #expect(prRepairs.first?.failingTests == ["test"])

        let mqRepairs = try await bench.store.repairItems(item: "S-902")
        #expect(mqRepairs.count == 1)
        #expect(mqRepairs.first?.failingTests == ["Tests/first", "Tests/second"])
        #expect(mqRepairs.first?.log == "/example/logs/batch-1.log")

        let snapshot = try await bench.client.snapshot()
        if case .followed(let journey, _, let failingTests) = snapshot.journeys?["S-902"] {
            #expect(journey.state == .rejected)
            #expect(failingTests == ["Tests/first", "Tests/second"])
        } else {
            Issue.record("expected rejected journey in snapshot, got \(String(describing: snapshot.journeys))")
        }

        // Nothing is waiting anymore: advancing the clock runs no extra PR checks or duplicate repairs.
        let callsAfterFirst = bench.runner.prStatusCalls.count
        #expect(callsAfterFirst == 1)
        bench.clock.advance(by: PullRequestFollower.pollInterval)
        await bench.service.landingWatch()?.settled()
        #expect(bench.runner.prStatusCalls.count == callsAfterFirst)
        #expect(try await bench.store.repairItems().count == 2)

        await bench.service.stop()
        await bench.store.close()
    }

    // MARK: - 3. During a run each landing is acted on once

    @Test func duringARunEachLandingIsActedOnOnce() async throws {
        let runner = CountingRunner()
        let bench = try await EngineBench.make(runner: runner)
        // Swap both provider fixture streams to output `Outcome: pull request #12`.
        let codexPR = try String(contentsOf: Repository.fixture("streams/codex-pull-request.jsonl"), encoding: .utf8)
        let claudePR = try String(contentsOf: Repository.fixture("streams/claude-landed.jsonl"), encoding: .utf8)
            .replacingOccurrences(of: "Outcome: landed", with: "Outcome: pull request #12")
        try Data(codexPR.utf8).write(to: bench.repo.folder.appendingPathComponent("codex.jsonl"))
        try Data(claudePR.utf8).write(to: bench.repo.folder.appendingPathComponent("claude.jsonl"))

        // Configure single-item queue and PR status command.
        let singleQueue = bench.repo.folder.appendingPathComponent("single-queue.json")
        let queueJSON = #"{"format":1,"currentVersion":"v1.0.0","items":[{"id":"S-901","title":"PR item","repository":"example/alpha","class":2,"version":"v1.0.0","lane":"LOOP","tier":1,"landing":"origin/master","brief":"SLICES.md","skill":"do-slice"}]}"#
        try Data(queueJSON.utf8).write(to: singleQueue)
        let qCmd = Self.quote(Repository.fixture("bin/queue").standardizedFileURL.path) + " " + Self.quote(singleQueue.path)
        _ = try await bench.client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: qCmd)))
        await bench.service.liveState().settled()
        _ = try await bench.client.send(.setOutcomeSettings(OutcomeSettings(pullRequestStatusCommand: Self.prStatusCommand())))

        // Pre-create S-901 worktree so we can stage `.pr-status/12/{1,2}.json` inside it.
        let manager = WorktreeManager(git: bench.repo.git, store: bench.store, root: bench.repo.worktreeRoot, clock: bench.clock)
        let wtRecord = try await manager.worktree(for: "S-901", in: bench.repo.clone)
        let wtURL = URL(fileURLWithPath: wtRecord.path, isDirectory: true)
        try bench.repo.write(".pr-status/12/1.json", Self.openPR, in: wtURL)

        // Start an unattended run via RunHost (using Engine.makeRun with LandingWatch).
        let request = RunRequest(mode: .unattended, bound: .items(2))
        _ = try await bench.client.send(.runControl(.start(request), requestID: UUID()))

        // Wait until the worker finishes S-901 and LandingWatch completes the first poll (open).
        for _ in 0..<300 {
            if runner.prStatusCalls.count >= 1,
               try await bench.store.latestOutcome(item: "S-901")?.pullRequest?.status?.state == .open {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        await bench.service.landingWatch()?.settled()
        #expect(runner.prStatusCalls.count == 1)

        // The remote merges only after the worker has launched from its verified base.
        let mergeCommit = try await bench.repo.advanceRemote("merged-run-s901.md")
        let mergedJSON = try Self.forgeFixture("merged").replacingOccurrences(of: "__MERGE_COMMIT__", with: mergeCommit)
        // pr-status repeats the current file when it found no successor at the first poll.
        try bench.repo.write(".pr-status/12/1.json", mergedJSON, in: wtURL)

        // Advance the clock to the next poll: LandingWatch (sole caller) polls #12 and closes S-901.
        bench.clock.advance(by: PullRequestFollower.pollInterval)
        for _ in 0..<300 {
            let state = await bench.service.state()
            if state.hostedRun?.running == false,
               try await bench.store.latestOutcome(item: "S-901")?.step == .closed {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        await bench.service.landingWatch()?.settled()

        #expect(try await bench.store.latestOutcome(item: "S-901")?.step == .closed)
        #expect(runner.prStatusCalls.count == 2) // 1 open + 1 merged; never duplicated by RunLoop
        let closedOutcomes = try await bench.store.outcomes(item: "S-901").filter { $0.step == .closed }
        #expect(closedOutcomes.count == 1)
        let closedDecisions = try await bench.store.decisions(item: "S-901").filter { $0.reason.contains("→ closed") }
        #expect(closedDecisions.count == 1)

        await bench.service.stop()
        await bench.store.close()
    }

    // MARK: - 4. Unreachable forge / expired Lockkeeper / slow command do not stop other checks

    @Test func unreachableForgeAndExpiredLockkeeperLeaveItemWaitingWhileOtherChecksProceed() async throws {
        let bench = try await WatchBench.make(start: false)
        let unreachableWT = try await bench.makeWorktree(item: "S-901", commitFile: "u.txt")
        let healthyPRWT = try await bench.makeWorktree(item: "S-902", commitFile: "h.txt")
        let expiredMQWT = try await bench.makeWorktree(item: "S-903", commitFile: "e.txt")

        // S-901: forge exits 7 (unreachable).
        try bench.repo.write(".pr-status/12/1.json", Self.openPR, in: unreachableWT.url)
        try bench.repo.write(".pr-status/12/1.error", "forge unreachable\n", in: unreachableWT.url)

        // S-902: forge returns merged and merge commit is on origin/master.
        let mergeCommit = try await bench.publishSquash(for: "S-902")
        let mergedJSON = try Self.forgeFixture("merged").replacingOccurrences(of: "__MERGE_COMMIT__", with: mergeCommit)
        try bench.writePRResponses(number: 13, worktree: healthyPRWT.url, responses: [mergedJSON])

        // S-903: Lockkeeper status file is expired.
        try bench.writeLockkeeper(scenario: "landed", branch: expiredMQWT.record.branch, expired: true)

        try await bench.seedPullRequest(item: "S-901", number: 12, worktree: unreachableWT.record)
        try await bench.seedPullRequest(item: "S-902", number: 13, worktree: healthyPRWT.record)
        try await bench.seedQueued(item: "S-903", worktree: expiredMQWT.record)

        await bench.service.start()
        await bench.service.landingWatch()?.settled()

        // S-901 stays waiting (never failed landing, D-43).
        let unreachableOutcome = try #require(try await bench.store.latestOutcome(item: "S-901"))
        #expect(unreachableOutcome.step == .awaitingMerge)
        #expect(unreachableOutcome.reason.contains("exited 7"))

        // S-902 closed despite S-901 failing.
        #expect(try await bench.store.latestOutcome(item: "S-902")?.step == .closed)

        // S-903 stays waiting with expired reason and unavailable journey.
        let expiredOutcome = try #require(try await bench.store.latestOutcome(item: "S-903"))
        #expect(expiredOutcome.step == .followingQueue)
        #expect(expiredOutcome.reason == QueueStatusIssue.expired.description)
        let snapshot = try await bench.client.snapshot()
        #expect(snapshot.journeys?["S-903"] == .unavailable(reason: QueueStatusIssue.expired.description))

        await bench.service.stop()
        await bench.store.close()
    }

    @Test func aSlowPullRequestCommandDoesNotBlockAnotherItemsCheck() async throws {
        let gateDir = try TemporaryFolder()
        let gate = gateDir.url.appendingPathComponent("release-slow-pr")
        let runner = CountingRunner(holdPattern: " 12", heldGate: gate)
        let bench = try await WatchBench.make(runner: runner, start: false)
        let service = bench.service
        try await FixtureWorker.run(release: { FixtureWorker.release(gate) }, finally: { await service.stop() }) {
            try await aSlowPullRequestCommandDoesNotBlock(on: bench, gate: gate)
        }
    }
    private func aSlowPullRequestCommandDoesNotBlock(on bench: WatchBench, gate: URL) async throws {

        let slowWT = try await bench.makeWorktree(item: "S-901", commitFile: "slow.txt")
        let fastWT = try await bench.makeWorktree(item: "S-902", commitFile: "fast.txt")
        let mqWT = try await bench.makeWorktree(item: "S-903", commitFile: "mq.txt")

        try bench.writePRResponses(number: 12, worktree: slowWT.url, responses: [Self.openPR])
        let mergeCommit = try await bench.publishSquash(for: "S-902")
        let mergedJSON = try Self.forgeFixture("merged").replacingOccurrences(of: "__MERGE_COMMIT__", with: mergeCommit)
        try bench.writePRResponses(number: 13, worktree: fastWT.url, responses: [mergedJSON])
        try bench.writeLockkeeper(scenario: "landed", branch: mqWT.record.branch)

        try await bench.seedPullRequest(item: "S-901", number: 12, worktree: slowWT.record)
        try await bench.seedPullRequest(item: "S-902", number: 13, worktree: fastWT.record)
        try await bench.seedQueued(item: "S-903", worktree: mqWT.record)

        await bench.service.start()

        // While PR #12 is still held, PR #13 and Lockkeeper S-903 both finish and close.
        for _ in 0..<250 {
            let s902 = try await bench.store.latestOutcome(item: "S-902")?.step
            let s903 = try await bench.store.latestOutcome(item: "S-903")?.step
            if s902 == .closed, s903 == .closed { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await bench.store.latestOutcome(item: "S-902")?.step == .closed)
        #expect(try await bench.store.latestOutcome(item: "S-903")?.step == .closed)
        // S-901 is still awaiting merge while its slow command is blocked.
        #expect(try await bench.store.latestOutcome(item: "S-901")?.pullRequest?.status == nil)

        try Data().write(to: gate)
        await bench.service.landingWatch()?.settled()
        #expect(try await bench.store.latestOutcome(item: "S-901")?.pullRequest?.status?.state == .open)

        await bench.service.stop()
        await bench.store.close()
    }

    // MARK: - 5. Nothing waiting runs no command, and the first waiting item starts the checks

    @Test func nothingWaitingRunsNoCommandAndFirstWaitingItemStartsChecks() async throws {
        let runner = CountingRunner()
        let bench = try await WatchBench.make(runner: runner, start: true)
        await bench.service.landingWatch()?.settled()

        // Only the service heartbeat sleeps on the clock; no PR command ran.
        await bench.clock.waitForSleepers(1)
        #expect(bench.clock.sleeperCount == 1)
        #expect(runner.prStatusCalls.isEmpty)

        // Advance several intervals while nothing is waiting: still zero commands.
        bench.clock.advance(by: PullRequestFollower.pollInterval)
        await bench.clock.waitForSleepers(1)
        #expect(runner.prStatusCalls.isEmpty)

        // Now the first waiting item arrives and wakes the watch.
        let prWT = try await bench.makeWorktree(item: "S-901", commitFile: "first.txt")
        let mergeCommit = try await bench.publishSquash(for: "S-901")
        let mergedJSON = try Self.forgeFixture("merged").replacingOccurrences(of: "__MERGE_COMMIT__", with: mergeCommit)
        try bench.writePRResponses(number: 12, worktree: prWT.url, responses: [mergedJSON])
        try await bench.seedPullRequest(item: "S-901", number: 12, worktree: prWT.record)
        await bench.service.landingWatch()?.wake()
        await bench.service.landingWatch()?.settled()

        #expect(runner.prStatusCalls.count == 1)
        #expect(try await bench.store.latestOutcome(item: "S-901")?.step == .closed)
        // Back to idle: only the heartbeat sleeps on the clock again.
        #expect(bench.clock.sleeperCount == 1)

        await bench.service.stop()
        await bench.store.close()
    }

    // MARK: - 6. Waiting items survive a relaunch of the service

    @Test func waitingItemsSurviveServiceRelaunch() async throws {
        let bench = try await WatchBench.make(start: false)
        let prWT = try await bench.makeWorktree(item: "S-901", commitFile: "relaunch-pr.txt")
        let mqWT = try await bench.makeWorktree(item: "S-902", commitFile: "relaunch-mq.txt")
        let mergeCommit = try await bench.publishSquash(for: "S-901")
        let mergedJSON = try Self.forgeFixture("merged").replacingOccurrences(of: "__MERGE_COMMIT__", with: mergeCommit)
        try bench.writePRResponses(number: 12, worktree: prWT.url, responses: [Self.openPR, mergedJSON])
        try bench.writeLockkeeper(scenario: "gating", branch: mqWT.record.branch)

        try await bench.seedPullRequest(item: "S-901", number: 12, worktree: prWT.record)
        try await bench.seedQueued(item: "S-902", worktree: mqWT.record)

        // First launch: both items observed as still in progress.
        await bench.service.start()
        await bench.service.landingWatch()?.settled()
        #expect(try await bench.store.latestOutcome(item: "S-901")?.step == .awaitingMerge)
        #expect(try await bench.store.latestOutcome(item: "S-902")?.step == .followingQueue)

        // Stop the first service completely.
        await bench.service.stop()

        // While the service is down, Lockkeeper moves to landed (and PR's next response is merged).
        try bench.writeLockkeeper(scenario: "landed", branch: mqWT.record.branch)

        // Relaunch a fresh RunService on the same store folder and clock.
        let relaunched = RunService(
            folder: bench.folder, clock: bench.clock, home: bench.home,
            processRunner: bench.runner, checkoutGit: bench.repo.git)
        await relaunched.start()
        await relaunched.landingWatch()?.settled()

        // Queue entry closes immediately on relaunch (its Lockkeeper status is now landed).
        #expect(try await bench.store.latestOutcome(item: "S-902")?.step == .closed)

        // Advance clock to PR's persisted nextPollAt: relaunched watch closes the PR too.
        await bench.clock.waitForSleepers(2)
        bench.clock.advance(by: PullRequestFollower.pollInterval)
        try await bench.waitUntil { try await bench.store.latestOutcome(item: "S-901")?.step == .closed }
        await relaunched.landingWatch()?.settled()
        #expect(try await bench.store.latestOutcome(item: "S-901")?.step == .closed)

        await relaunched.stop()
        await bench.store.close()
    }
}
