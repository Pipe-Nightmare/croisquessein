@testable import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

@Suite(.serialized) struct PullRequestTests {
    private struct Setup {
        let repo: TempRepo
        let checkout: URL
        let branchCommit: String
        let store: Store
        let clock: ManualClock
        let follower: PullRequestFollower

        static func make(update: Bool = false, updateLimit: Int = 2) async throws -> Setup {
            let repo = try await TempRepo.make()
            let clock = ManualClock()
            let store = try Store(folder: repo.folder.appendingPathComponent("store"))
            // The quote and space exercise shell argument quoting for the worktree path.
            let checkout = repo.folder.appendingPathComponent("worker's worktree")
            try await repo.git.run(["worktree", "add", "--quiet", "-b", "work/S-67", checkout.path], in: repo.clone)
            let branchCommit = try await repo.commit("CHANGES.md", "fixture change\n", message: "Work", in: checkout)
            return Setup(
                repo: repo, checkout: checkout, branchCommit: branchCommit, store: store, clock: clock,
                follower: Self.follower(store: store, repo: repo, clock: clock, update: update, updateLimit: updateLimit))
        }

        func follower(update: Bool, updateLimit: Int = 2) -> PullRequestFollower {
            Self.follower(store: store, repo: repo, clock: clock, update: update, updateLimit: updateLimit)
        }

        private static func follower(
            store: Store, repo: TempRepo, clock: ManualClock, update: Bool, updateLimit: Int
        ) -> PullRequestFollower {
            let runner = SystemProcessRunner()
            let adapter = PullRequestCommandAdapter(
                commandLine: PullRequestTests.command("pr-status"), runner: runner, clock: clock, home: repo.folder)
            let updater = update ? BranchUpdateCommandAdapter(
                commandLine: PullRequestTests.command("pr-update"), runner: runner, clock: clock, home: repo.folder) : nil
            return PullRequestFollower(
                store: store, git: repo.git, clock: clock, adapter: adapter, updater: updater, updateLimit: updateLimit)
        }

        func calls() throws -> [String] {
            let file = checkout.appendingPathComponent(".pr-status/12/update-calls")
            guard FileManager.default.fileExists(atPath: file.path) else { return [] }
            return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        }

        func start(receipt: String = "Outcome: pull request #12") async throws -> OutcomeAction {
            let session = SessionRecord(
                item: "S-67", account: .claudeCode, startedAt: clock.now, endedAt: clock.now, exit: .completed,
                receipt: receipt, worktree: checkout.path)
            return try #require(await Outcomes(store: store, git: repo.git, clock: clock, settings: .init())
                .act(on: session, repository: "fixture").first)
        }

        func script(_ sequence: [String]) throws {
            for (index, response) in sequence.enumerated() {
                try repo.write(".pr-status/12/\(index + 1).json", response, in: checkout)
            }
        }

        func squash() async throws -> String {
            try await repo.git.run(["merge", "--quiet", "--squash", "work/S-67"], in: repo.clone)
            // Local forge writes a different commit, with the same proposed content.
            return try await repo.commit("CHANGES.md", "fixture change\n", message: "Squash pull request #12", in: repo.clone)
        }

        func publishMerge() async throws {
            try await repo.git.run(["push", "--quiet", "origin", "HEAD:master"], in: repo.clone)
        }

        func inbox() async throws -> [InboxItem] {
            try await Inbox(store: store, git: repo.git).state(queue: .init()).entries
        }
    }

    private static var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    private static func command(_ name: String) -> String {
        let script = fixtures.appendingPathComponent("bin/\(name)").path
        return "'" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func fixture(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent("forge/\(name).json"), encoding: .utf8)
    }

    private static let open = #"{"state":"open","autoMerge":true,"mergeState":"clean","checks":[]}"#

    @Test func squashedPullRequestStaysWaitingUntilItsCommitReachesOrigin() async throws {
        let setup = try await Setup.make()
        let merge = try await setup.squash()
        #expect(merge != setup.branchCommit)
        try setup.script([Self.open, try Self.fixture("merged").replacingOccurrences(of: "__MERGE_COMMIT__", with: merge)])
        #expect(try await setup.start().step == .awaitingMerge)
        #expect(try await setup.follower.pollDue().first?.pullRequest?.status?.state == .open)

        setup.clock.advance(by: .seconds(179))
        #expect(try await setup.follower.pollDue().isEmpty)
        setup.clock.advance(by: .seconds(1))
        let early = try #require(await setup.follower.pollDue().first)
        #expect(early.step == .awaitingMerge)
        #expect(early.reason.contains("not yet on origin/master"))
        #expect(early.pullRequest?.status?.checks.first?.queuedAt != nil)
        #expect(early.pullRequest?.status?.checks.first?.startedAt != nil)
        #expect(try await setup.store.runnerWait(item: "S-67", repository: "fixture") == nil)
        #expect(try await setup.inbox().isEmpty)

        try await setup.publishMerge()
        setup.clock.advance(by: PullRequestFollower.pollInterval)
        let confirmed = try #require(await setup.follower.pollDue().first)
        #expect(confirmed.step == .closed)
        #expect(confirmed.runnerWaitSeconds == 60)
        #expect(try await setup.store.runnerWait(item: "S-67", repository: "fixture") == 60)
        #expect(try await setup.store.runnerWait(item: "S-67", repository: "another-repository") == nil)
        #expect(await LandingCheck(git: setup.repo.git).check(worktree: setup.checkout) == .notOnRemote(ahead: 1))
        #expect(try await setup.follower.nextPoll() == nil)
    }

    @Test func closedWithoutMergingCountsAsOneFailedLanding() async throws {
        let setup = try await Setup.make()
        try setup.script([try Self.fixture("closed")])
        _ = try await setup.start()
        let closed = try #require(await setup.follower.pollDue().first)
        #expect(closed.step == .failedLanding)
        #expect(closed.reason.contains("closed without merging"))
        var stops = StopConditions()
        #expect(stops.after(item: "S-67", action: closed, hardAsk: nil) == nil)
        setup.clock.advance(by: PullRequestFollower.pollInterval)
        #expect(try await setup.follower.pollDue().isEmpty)
        #expect(try await setup.store.outcomes(item: "S-67").filter { $0.step == .failedLanding }.count == 1)
        #expect(stops.after(item: "S-67", action: closed, hardAsk: nil)?.0 == .failedLanding)
    }

    @Test func aFailedCheckUsesTheExistingRepairItem() async throws {
        let setup = try await Setup.make()
        try setup.script([try Self.fixture("check-failed")])
        _ = try await setup.start()
        let action = try #require(await setup.follower.pollDue().first)
        #expect(action.step == .repair)
        let repair = try #require(await setup.store.repairItems(item: "S-67").first)
        #expect(repair.branch == "work/S-67")
        #expect(repair.blocker == "test")
        #expect(repair.log == "https://forge.example.invalid/checks/42")
        #expect(repair.failingTests == ["test"])
        #expect(try await setup.follower.pollDue().isEmpty)
    }

    @Test func inboxShowsNoAutoMergeOnceAndClearsItAfterSuccessfulRead() async throws {
        let setup = try await Setup.make()
        try setup.script([try Self.fixture("no-auto-merge"), Self.open, Self.open])
        try setup.repo.write(".pr-status/12/2.error", "forge offline", in: setup.checkout)
        _ = try await setup.start()
        _ = try await setup.follower.pollDue()
        let first = try await setup.inbox()
        #expect(first.map(\.kind) == [.awaitingMerge])
        #expect(first.first?.repository == "fixture")
        setup.clock.advance(by: PullRequestFollower.pollInterval)
        let errored = try #require(await setup.follower.pollDue().first)
        #expect(errored.reason.contains("exited 7: forge offline"))
        #expect(try await setup.inbox().map(\.id) == first.map(\.id))
        setup.clock.advance(by: PullRequestFollower.pollInterval)
        _ = try await setup.follower.pollDue()
        #expect(try await setup.inbox().isEmpty)
    }

    @Test func nonzeroExitCannotConfirmAMergeEvenWithAReachableCommit() async throws {
        let setup = try await Setup.make()
        let merge = try await setup.squash()
        try await setup.publishMerge()
        try setup.script([try Self.fixture("merged").replacingOccurrences(of: "__MERGE_COMMIT__", with: merge)])
        try setup.repo.write(".pr-status/12/1.error", "forge offline", in: setup.checkout)
        _ = try await setup.start()
        let errored = try #require(await setup.follower.pollDue().first)
        #expect(errored.step == .awaitingMerge)
        #expect(errored.reason.contains("exited 7: forge offline"))
        #expect(errored.pullRequest?.status == nil)
    }

    @Test func malformedStatusAndCancelledCheckLeaveTheItemWaiting() async throws {
        let setup = try await Setup.make()
        let cancelled = #"{"state":"open","autoMerge":true,"mergeState":"behind","checks":[{"name":"test","state":"cancelled"}]}"#
        try setup.script([#"{"state":"merged"}"#, cancelled])
        _ = try await setup.start()
        let malformed = try #require(await setup.follower.pollDue().first)
        #expect(malformed.reason.contains("unreadable output"))
        setup.clock.advance(by: PullRequestFollower.pollInterval)
        let behind = try #require(await setup.follower.pollDue().first)
        #expect(behind.step == .awaitingMerge)
        #expect(behind.reason.contains("behind"))
        #expect(try await setup.store.repairItems().isEmpty)
    }

    @Test func aWorkerReleasesItsLeaseBeforeThePullRequestIsPolled() async throws {
        let bench = try await RunLoopBench.make()
        try bench.writeQueue(["S-901"])
        let script = Self.fixtures.appendingPathComponent("bin/pr-status").path
        let command = "'" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
        try await bench.store.setOutcomeSettings(.init(pullRequestStatusCommand: command))
        let adapters = bench.adapters(codex: "codex-pull-request.jsonl").filter { $0.provider == .codex }
        let run = try await bench.loop(.items(2), adapters: adapters)
        let checkout = try await run.dispatcher.worktrees.worktree(for: "S-901", in: bench.repo.clone)
        let folder = URL(fileURLWithPath: checkout.path)
        try bench.repo.write(".pr-status/12/1.json", try Self.fixture("no-auto-merge"), in: folder)

        guard case .took(let worker) = try await run.next() else {
            Issue.record("expected the fixture worker to return before the pull request was polled")
            return
        }
        #expect(worker.step == "awaiting merge")
        #expect(await run.activeSessions.isEmpty)
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
        let stop = try await run.run()
        #expect(stop.kind == .nothingEligible)
        #expect(stop.taken == 1)
        let inbox = try await Inbox(store: bench.store, git: bench.repo.git).state(queue: .init())
        #expect(inbox.entries.map(\.kind) == [.awaitingMerge])
        #expect(await run.activeSessions.isEmpty)
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
    }

    @Test func theActiveRunPollsAgainWithoutAWorkerAndStopsAfterTwoFailedLandings() async throws {
        let bench = try await RunLoopBench.make()
        try bench.writeQueue(["S-901"])
        let script = Self.fixtures.appendingPathComponent("bin/pr-status").path
        let command = "'" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
        try await bench.store.setOutcomeSettings(.init(pullRequestStatusCommand: command))
        let adapters = bench.adapters(codex: "codex-pull-request.jsonl").filter { $0.provider == .codex }
        let run = try await bench.loop(.items(3), adapters: adapters)
        let checkout = try await run.dispatcher.worktrees.worktree(for: "S-901", in: bench.repo.clone)
        let folder = URL(fileURLWithPath: checkout.path)
        try bench.repo.write(".pr-status/12/1.json", Self.open, in: folder)
        try bench.repo.write(".pr-status/12/2.json", try Self.fixture("closed"), in: folder)

        guard case .took = try await run.next(),
              case .rechecked(let until, _) = try await run.next() else {
            Issue.record("expected the active run to wait for its next forge poll")
            return
        }
        #expect(until == (await run.items.first?.at)?.addingTimeInterval(180))
        #expect(await run.activeSessions.isEmpty)
        let stop = try await run.run()
        #expect(stop.kind == .failedLanding)
        #expect(stop.taken == 2)
        #expect(try await bench.store.outcomes(item: "S-901").filter { $0.step == .failedLanding }.count == 2)
    }

    @Test func scenarioExportsTheForgeStateAndStepForEachRequest() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Self.fixtures.appendingPathComponent("scenarios/pr-landing.json"))
        let outcomes = try #require(export.outcomes)
        #expect(outcomes.filter { $0.item == "S-901" }.map(\.next) == ["awaiting merge", "awaiting merge", "closed"])
        #expect(outcomes.first { $0.item == "S-902" && $0.next == "failed landing" }?.pullRequestStatus?.state == .closed)
        #expect(outcomes.first { $0.item == "S-903" && $0.next == "repair" }?.pullRequestStatus?.checks.first?.name == "test")
        #expect(outcomes.last { $0.item == "S-904" }?.pullRequestStatus?.autoMerge == false)
        #expect(export.repairs?.count == 1)
    }

    @Test(arguments: ["cancelled-then-merged", "behind-then-merged"])
    func aStallUpdatesOnceAndWaitsForConfirmedSquash(_ fixture: String) async throws {
        let setup = try await Setup.make(update: true)
        let merge = try await setup.squash()
        try setup.script([
            try Self.fixture(fixture),
            try Self.fixture("merged").replacingOccurrences(of: "__MERGE_COMMIT__", with: merge),
        ])
        try setup.repo.write(".pr-status/12/next-after-update", "2\n", in: setup.checkout)
        _ = try await setup.start()
        let requested = try #require(await setup.follower.pollDue().first)
        #expect(requested.step == .awaitingMerge)
        #expect(requested.reason.contains(fixture.hasPrefix("cancelled") ? "check cancelled" : "branch behind"))
        #expect(try setup.calls() == ["12"])

        setup.clock.advance(by: PullRequestFollower.pollInterval)
        let early = try #require(await setup.follower.pollDue().first)
        #expect(early.step == .awaitingMerge)
        #expect(early.reason.contains("not yet on origin/master"))
        try await setup.publishMerge()

        setup.clock.advance(by: PullRequestFollower.pollInterval)
        let confirmed = try #require(await setup.follower.pollDue().first)
        #expect(confirmed.step == .closed)
        #expect(confirmed.pullRequest?.updatesAttempted == 1)
        #expect(try setup.calls() == ["12"])
    }

    @Test func cleanButOlderBranchWithHistoricalFailuresAndCancellationsIsLeftAlone() async throws {
        let setup = try await Setup.make(update: true)
        _ = try await setup.repo.advanceRemote("UPSTREAM.md")
        try await setup.repo.git.run(["fetch", "--quiet", "origin"], in: setup.checkout)
        let behind = try await setup.repo.git.run(["rev-list", "--count", "HEAD..origin/master"], in: setup.checkout)
        #expect(behind == ["1"])
        try setup.script([try Self.fixture("historical-cancelled")])
        _ = try await setup.start()

        let waiting = try #require(await setup.follower.pollDue().first)
        #expect(waiting.step == .awaitingMerge)
        #expect(waiting.reason.contains("open (clean)"))
        #expect(try setup.calls().isEmpty)
        #expect(try await setup.store.repairItems().isEmpty)
    }

    @Test func aRefusedUpdateMakesOneRepairWithTheForgeMessage() async throws {
        let setup = try await Setup.make(update: true)
        try setup.script([try Self.fixture("refused")])
        try setup.repo.write(".pr-status/12/update", "#refuse\n", in: setup.checkout)
        _ = try await setup.start()

        let refused = try #require(await setup.follower.pollDue().first)
        #expect(refused.step == .repair)
        let repair = try #require(await setup.store.repairItems().first)
        #expect(repair.branch == "work/S-67")
        #expect(repair.blocker == "exited 1: Conflict: the forge could not rebase this branch")
        #expect(repair.failingTests == nil)
        #expect(refused.reason.contains("branch behind"))
        #expect(refused.pullRequest?.updatesAttempted == 1)

        setup.clock.advance(by: PullRequestFollower.pollInterval)
        #expect(try await setup.follower.pollDue().isEmpty)
        #expect(try setup.calls() == ["12"])
    }

    @Test func aThirdStallRepairsAfterTwoPersistedAttemptsAndAReplayedReceipt() async throws {
        let setup = try await Setup.make(update: true)
        try setup.script([try Self.fixture("behind-then-merged")])
        _ = try await setup.start()
        let first = try #require(await setup.follower.pollDue().first)
        #expect(first.pullRequest?.updatesAttempted == 1)
        #expect(try await setup.start() == first)

        let resumed = setup.follower(update: true)
        setup.clock.advance(by: PullRequestFollower.pollInterval)
        let second = try #require(await resumed.pollDue().first)
        #expect(second.pullRequest?.updatesAttempted == 2)
        #expect(try await setup.start() == second)

        setup.clock.advance(by: PullRequestFollower.pollInterval)
        let third = try #require(await resumed.pollDue().first)
        #expect(third.step == .repair)
        #expect(third.repair?.blocker == "update limit (2) reached: branch behind")
        #expect(try setup.calls() == ["12", "12"])
        #expect(try await setup.store.repairItems().count == 1)
    }

    @Test func zeroLimitFilesARepairWithoutInvokingTheUpdateCommand() async throws {
        let setup = try await Setup.make(update: true, updateLimit: 0)
        try setup.script([try Self.fixture("refused")])
        _ = try await setup.start()
        let repair = try #require(await setup.follower.pollDue().first)
        #expect(repair.step == .repair)
        #expect(repair.repair?.blocker == "update limit (0) reached: branch behind")
        #expect(try setup.calls().isEmpty)
    }

    @Test func settingsSavedBeforeBranchUpdatesKeepReadOnlyDefaults() throws {
        let legacy = try JSONDecoder().decode(OutcomeSettings.self, from: Data(#"{"pullRequestStatusCommand":"pr-status"}"#.utf8))
        #expect(legacy.pullRequestStatusCommand == "pr-status")
        #expect(legacy.pullRequestUpdateCommand.isEmpty)
        #expect(legacy.pullRequestUpdateLimit == 2)
        let saved = OutcomeSettings(pullRequestUpdateCommand: "fixture update", pullRequestUpdateLimit: 1)
        #expect(try JSONDecoder().decode(OutcomeSettings.self, from: JSONEncoder().encode(saved)) == saved)
    }

    private actor SimultaneousReads: PullRequestAdapter {
        private var first: CheckedContinuation<Void, Never>?

        func read(number: Int, worktree: URL) async -> Result<PullRequestStatus, CommandFailure.Problem> {
            if let first {
                self.first = nil
                first.resume()
            } else {
                await withCheckedContinuation { first = $0 }
            }
            return .success(.init(state: .open, autoMerge: true, mergeState: .behind))
        }
    }

    @Test func simultaneousPollsReserveOnlyOneForgeCall() async throws {
        let setup = try await Setup.make(update: true)
        try setup.script([try Self.fixture("behind-then-merged")])
        _ = try await setup.start()
        let updater = BranchUpdateCommandAdapter(
            commandLine: Self.command("pr-update"), runner: SystemProcessRunner(), clock: setup.clock,
            home: setup.repo.folder)
        let follower = PullRequestFollower(
            store: setup.store, git: setup.repo.git, clock: setup.clock, adapter: SimultaneousReads(), updater: updater)
        async let first = follower.pollDue()
        async let second = follower.pollDue()
        let results = try await [first, second]
        #expect(results.flatMap { $0 }.count == 1)
        #expect(try setup.calls() == ["12"])
    }

    @Test(arguments: [
        ["cancelled-then-merged", "check cancelled"],
        ["behind-then-merged", "branch behind"],
    ])
    func eachForgeUpdateAppearsInTheRunDecisionLog(_ example: [String]) async throws {
        let bench = try await RunLoopBench.make()
        try bench.writeQueue(["S-901"])
        try await bench.store.setOutcomeSettings(.init(
            pullRequestStatusCommand: Self.command("pr-status"), pullRequestUpdateCommand: Self.command("pr-update")))
        let adapters = bench.adapters(codex: "codex-pull-request.jsonl").filter { $0.provider == .codex }
        let run = try await bench.loop(.items(2), adapters: adapters)
        let checkout = try await run.dispatcher.worktrees.worktree(for: "S-901", in: bench.repo.clone)
        let folder = URL(fileURLWithPath: checkout.path)
        try bench.repo.write(".pr-status/12/1.json", try Self.fixture(example[0]), in: folder)

        guard case .took = try await run.next(), case .rechecked = try await run.next() else {
            Issue.record("expected the active run to update and wait for another forge poll")
            return
        }
        let stored = try await bench.store.decisions(item: "S-901").filter { $0.reason.contains("requesting update") }
        let filed = try DecisionLog.read(runFolder: bench.runFolder.url).filter { $0.reason.contains("requesting update") }
        #expect(stored == filed)
        #expect(stored.count == 1)
        #expect(stored.first?.reason.contains(example[1]) == true)
        #expect(try String(contentsOf: folder.appendingPathComponent(".pr-status/12/update-calls"), encoding: .utf8) == "12\n")
    }

    @Test func updateScenarioExportsActualFixtureCommandsAndOutcomes() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Self.fixtures.appendingPathComponent("scenarios/pr-update.json"))
        let outcomes = try #require(export.outcomes)
        let expected: [(String, String, [Int])] = [
            ("S-901", "closed", [12]), ("S-902", "closed", [12]), ("S-903", "repair", [12]),
            ("S-904", "repair", [12, 12]), ("S-905", "awaiting merge", []),
        ]
        for (item, step, calls) in expected {
            let result = try #require(outcomes.last { $0.item == item })
            #expect(result.next == step)
            #expect(result.pullRequestUpdateCalls == calls)
        }
        let recovered = outcomes.filter { $0.item == "S-901" }.compactMap(\.pullRequestStatus)
        #expect(recovered.map(\.state) == [.open, .open, .merged])
        #expect(recovered.map { $0.checks.first?.state } == [.cancelled, .passed, .passed])
        let restarted = recovered.first { $0.checks.first?.state == .passed && $0.state == .open }
        let cancelled = recovered.first?.checks.first
        #expect(restarted?.checks.contains { $0 == cancelled } == true)
        #expect(export.repairs?.count == 2)
    }

    @Test func receiptRequiresANumberBeforeTheFollowerCanPoll() async throws {
        let setup = try await Setup.make()
        let missing = try await setup.start(receipt: "Outcome: pull request; expecting it soon")
        #expect(missing.step == .parked)
        #expect(try await setup.follower.nextPoll() == nil)
        #expect(PullRequestFollow.number(in: "PR #12") == 12)
        #expect(PullRequestFollow.number(in: "https://forge.example.invalid/owner/repo/pull/12") == 12)
        #expect(PullRequestFollow.number(in: "#0") == nil)
        #expect(PullRequestFollow.number(in: "next in 12 days") == nil)
    }
}
