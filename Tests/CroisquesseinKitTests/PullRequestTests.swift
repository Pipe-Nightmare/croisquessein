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

        static func make() async throws -> Setup {
            let repo = try await TempRepo.make()
            let clock = ManualClock()
            let store = try Store(folder: repo.folder.appendingPathComponent("store"))
            // The quote and space exercise shell argument quoting for the worktree path.
            let checkout = repo.folder.appendingPathComponent("worker's worktree")
            try await repo.git.run(["worktree", "add", "--quiet", "-b", "work/S-67", checkout.path], in: repo.clone)
            let branchCommit = try await repo.commit("CHANGES.md", "fixture change\n", message: "Work", in: checkout)
            let script = PullRequestTests.fixtures.appendingPathComponent("bin/pr-status").path
            let command = "'" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
            let adapter = PullRequestCommandAdapter(
                commandLine: command, runner: SystemProcessRunner(), clock: clock, home: repo.folder)
            return Setup(
                repo: repo, checkout: checkout, branchCommit: branchCommit, store: store, clock: clock,
                follower: PullRequestFollower(store: store, git: repo.git, clock: clock, adapter: adapter))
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
