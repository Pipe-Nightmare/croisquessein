import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-138.json")
private let fixtures = Repository.fixture(".")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The fixture's attempt `number`'s execution.
private func execution(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", 100 + number) }

private func landing(_ item: String, in state: CroisquesseinSnapshot) throws -> LandingDetailModel {
    try #require(LandingDetailModel(snapshot: state, item: "alpha/\(item)", repository: "example/alpha"))
}

/// A store, a service and a repository with a bare origin, for following one reported landing.
private struct LandingBench {
    static let queueRepo = "example/beta"

    let repo: TempRepo
    let clock: ManualClock
    let service: RunService
    let client: ServiceClient
    let store: Store
    let lockkeeper: URL

    static func make() async throws -> LandingBench {
        let repo = try await TempRepo.make()
        let folder = repo.folder.appendingPathComponent("store")
        let home = repo.folder.appendingPathComponent("home")
        let lockkeeper = repo.folder.appendingPathComponent("lockkeeper")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: lockkeeper, withIntermediateDirectories: true)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let service = RunService(folder: folder, clock: clock, home: home, checkoutGit: repo.git)
        let store = try Store(folder: folder)
        try await store.setMergeQueueSettings(MergeQueueSettings(rows: [
            .init(repository: queueRepo, key: "example", home: lockkeeper.path),
        ]))
        try await store.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path))
        return LandingBench(repo: repo, clock: clock, service: service,
                            client: ServiceClient(connector: InProcessServiceConnector(service: service)),
                            store: store, lockkeeper: lockkeeper)
    }

    /// The item's worktree with one commit `origin/master` lacks.
    func worktree(_ item: String) async throws -> (record: WorktreeRecord, url: URL) {
        let manager = WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
        let record = try await manager.worktree(for: item, in: repo.clone)
        let url = URL(fileURLWithPath: record.path, isDirectory: true)
        try repo.write("\(item).md", "work for \(item)\n", in: url)
        try await repo.git.run(["add", "\(item).md"], in: url)
        try await repo.git.run(["commit", "-m", "work \(item)"], in: url)
        return (record, url)
    }

    /// The worker said landed and the remote could not confirm it: the step a failed fetch leaves.
    func reportLanded(_ item: String, branch: String, repository: String? = nil, execution: String) async throws {
        var action = OutcomeAction(
            item: item, outcome: .landed, step: .landingUnconfirmed,
            reason: "could not check the remote: the fetch failed", branch: branch, repository: repository,
            at: clock.now)
        action.execution = execution
        _ = try await store.recordOutcomes([action])
    }

    /// Runs every due check now and waits for it.
    func check() async {
        await service.landingWatch()?.wake(refreshQueue: true)
        await service.landingWatch()?.settled()
    }

    func follow(_ item: String) async throws -> LandingFollow? {
        try await client.snapshot().landing?.follow(item: item)
    }

    /// Writes a Lockkeeper status naming `branch` from one of the shared scenarios.
    func writeLockkeeper(_ scenario: String, branch: String, expired: Bool = false) throws {
        var text = try String(
            contentsOf: fixtures.appendingPathComponent("lockkeeper/scenarios/\(scenario)/queue-observation-v2.json"),
            encoding: .utf8)
        let now = Int(clock.now.timeIntervalSince1970)
        let observed = expired ? now - 300 : now - 10
        let expires = expired ? now - 60 : now + 600
        text = text.replacingOccurrences(of: #""observed_at": 1100"#, with: #""observed_at": \#(observed)"#)
        text = text.replacingOccurrences(of: #""expires_at": 1220"#, with: #""expires_at": \#(expires)"#)
        for listed in ["croisquessein/S-921", "croisquessein/S-922", "croisquessein/S-903"] {
            text = text.replacingOccurrences(of: listed, with: branch)
        }
        try Data(text.utf8).write(to: lockkeeper.appendingPathComponent("queue-observation-v2.json"), options: .atomic)
    }

    func close() async {
        await service.stop()
        await store.close()
    }
}

/// S-138: follow the submitted change. An item's landing page shows the way its worker's report
/// takes to master and what the evidence says: the queue's place, batch, stage, elapsed time,
/// failure and log; a pull request's checks, updates and merge action; a held change's combined
/// landing. A report, a failed fetch or an unrelated merge stays pending until matching evidence
/// appears, and a refusal reads apart from a failed verification.
@Suite @MainActor struct Workspace138Tests {
    // MARK: Done when — live evidence

    @Test func anUnverifiedReportStaysPendingUntilMatchingLandingEvidenceAppears() async throws {
        let bench = try await LandingBench.make()
        let work = try await bench.worktree("S-938")
        try await bench.reportLanded("S-938", branch: work.record.branch, execution: "e938")
        await bench.service.start()
        await bench.service.landingWatch()?.settled()

        // The worker's report alone: pending, never a landing.
        var follow = try #require(try await bench.follow("S-938"))
        #expect(follow.evidence == .unconfirmed)
        #expect(follow.route == .direct && follow.execution == "e938")

        // The fetch fails: still pending, with why.
        let away = bench.repo.folder.appendingPathComponent("away.git")
        try FileManager.default.moveItem(at: bench.repo.origin, to: away)
        await bench.check()
        #expect(try await bench.store.latestOutcome(item: "S-938")?.step == .landingUnconfirmed)
        follow = try #require(try await bench.follow("S-938"))
        #expect(follow.evidence == .unconfirmed)
        #expect(follow.reason.hasPrefix("could not check the remote"))
        #expect(follow.ahead == nil)
        try FileManager.default.moveItem(at: away, to: bench.repo.origin)

        // Someone else's change lands: the remote moved on without this branch. Still pending.
        try await bench.repo.advanceRemote("UNRELATED.md")
        await bench.check()
        follow = try #require(try await bench.follow("S-938"))
        #expect(follow.evidence == .unconfirmed)
        #expect(follow.ahead == 1)
        #expect(follow.reason == LandingCheckResult.notOnRemote(ahead: 1).description)
        #expect(try await bench.client.snapshot().queue.landing("S-938")?.isConfirmed != true)

        // The branch itself reaches master: the evidence matches, and only now it is confirmed.
        try await bench.repo.git.run(["pull", "--quiet", "--rebase", "origin", "master"], in: work.url)
        try await bench.repo.git.run(["push", "--quiet", "origin", "HEAD:master"], in: work.url)
        await bench.check()
        let closed = try #require(try await bench.store.latestOutcome(item: "S-938"))
        #expect(closed.step == .closed)
        #expect(closed.execution == "e938")
        follow = try #require(try await bench.follow("S-938"))
        #expect(follow.evidence == .confirmed)
        #expect(follow.ahead == 0)
        #expect(try await bench.client.snapshot().queue.landing("S-938")?.isConfirmed == true)
        await bench.close()
    }

    @Test func aMergeQueueLandingIsConfirmedOnlyByItsOwnBranchLanded() async throws {
        let bench = try await LandingBench.make()
        let work = try await bench.worktree("S-939")
        let branch = WorktreeManager.branch(for: "S-939")
        try await bench.reportLanded("S-939", branch: work.record.branch, repository: LandingBench.queueRepo,
                                     execution: "e939")
        // An expired status, then another branch's landing, then this branch still gating.
        try bench.writeLockkeeper("expired", branch: "croisquessein/S-other", expired: true)
        await bench.service.start()
        await bench.check()
        #expect(try await bench.store.latestOutcome(item: "S-939")?.reason == QueueStatusIssue.expired.description)
        #expect(try await bench.follow("S-939")?.evidence == .unconfirmed)

        try bench.writeLockkeeper("landed", branch: "croisquessein/S-other")
        await bench.check()
        #expect(try await bench.store.latestOutcome(item: "S-939")?.reason == "Lockkeeper status does not list \(branch)")
        #expect(try await bench.follow("S-939")?.evidence == .unconfirmed)

        try bench.writeLockkeeper("gating", branch: branch)
        await bench.check()
        #expect(try await bench.store.latestOutcome(item: "S-939")?.reason == "Lockkeeper says gating")
        #expect(try await bench.follow("S-939")?.evidence == .unconfirmed)

        try bench.writeLockkeeper("landed", branch: branch)
        await bench.check()
        let closed = try #require(try await bench.store.latestOutcome(item: "S-939"))
        #expect(closed.step == .closed && closed.reason == "Lockkeeper says landed" && closed.execution == "e939")
        #expect(try await bench.follow("S-939")?.evidence == .confirmed)
        await bench.close()
    }

    @Test func nothingRechecksWhenNoLandingIsPending() async throws {
        let bench = try await LandingBench.make()
        await bench.service.start()
        await bench.check()
        #expect(await bench.service.landingWatch()?.branchDistances() == [:])
        #expect(try await bench.client.snapshot().landing == LandingState())
        await bench.close()
    }

    // MARK: Projection from the store

    @Test func eachLatestOutcomeBecomesOneFollowWithItsEvidence() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func action(_ item: String, _ outcome: Outcome?, _ step: OutcomeAction.Step, _ reason: String,
                    repository: String? = "example/beta") -> OutcomeAction {
            var action = OutcomeAction(item: item, outcome: outcome, step: step, reason: reason,
                                       branch: "croisquessein/\(item)", repository: repository, at: now)
            action.execution = "e-\(item)"
            return action
        }
        var rejected = action("S-1", .queued, .repair, "Lockkeeper reports rejected (A, B); repair item repair-S-1-1")
        rejected.journey = QueueJourney(state: .rejected, batch: "b-4")
        rejected.repair = RepairItem(id: "repair-S-1-1", item: "S-1", branch: "croisquessein/S-1", blocker: "A, B",
                                     log: "queue/b-4.log", failingTests: ["A", "B"], createdAt: now)
        var pullRequest = action("S-2", .pullRequest, .awaitingMerge, "pull request #9 open; auto-merge is not set")
        var follow = PullRequestFollow(number: 9, worktree: "/tmp/S-2", nextPollAt: now)
        follow.status = PullRequestStatus(state: .open, autoMerge: false, mergeState: .behind, checks: [
            .init(name: "test", state: .failed, logURL: "https://ci.invalid/9", required: true),
        ])
        follow.needsAutoMerge = true
        follow.updateAttempts = 2
        pullRequest.pullRequest = follow
        var merged = action("S-3", .pullRequest, .awaitingMerge, "pull request #10 merged on the forge; merge commit is not yet on origin/master")
        var mergedFollow = PullRequestFollow(number: 10, worktree: "/tmp/S-3", nextPollAt: now)
        mergedFollow.status = PullRequestStatus(state: .merged, mergeCommit: "abc", autoMerge: true, mergeState: .clean)
        merged.pullRequest = mergedFollow
        let held = action("S-4", .held, .held, "only tracker files change (ISSUES.md)")
        let combined = action("S-5", .landed, .closed, HeldResults.combinedReasonPrefix + "held-batch-1")
        let latest = [
            rejected, pullRequest, merged, held, combined,
            action("S-6", .landed, .landingRefused, "lands only after S-1, built and not landed"),
            action("S-7", .landed, .failedLanding, LandingCheckResult.notOnRemote(ahead: 2).description),
            action("S-8", .queued, .followingQueue, "waiting for Lockkeeper status"),
            action("S-9", .queued, .followingQueue, QueueStatusIssue.expired.description),
            action("S-10", .queued, .followingQueue, LandingWatch.notFollowedReason, repository: "example/gamma"),
            action("S-11", .failed, .marked, "the build broke"),
            action("S-12", .deferred, .parked, "deferred to D-3, with its dependents"),
        ]
        let member = HeldResult(item: "S-4", repository: "/repo", branch: "croisquessein/S-4", commits: ["c"],
                                paths: ["ISSUES.md"], worktree: "/tmp/S-4", heldAt: now)
        let batch = HeldLandingItem(id: "held-batch-2", repository: "/repo", branch: "croisquessein/held-batch-2",
                                    worktree: "/tmp/batch", brief: "Land it", members: [member], isCombined: true,
                                    createdAt: now, tier: 1)
        let settings = MergeQueueSettings(rows: [.init(repository: "example/beta", key: "example", home: "/tmp/lk")])
        let state = LandingWatch.follows(from: latest, mergeQueues: settings, heldItems: [batch], updateLimit: 3,
                                         distances: ["S-7": 2])
        let byItem = Dictionary(uniqueKeysWithValues: state.follows.map { ($0.item, $0) })
        #expect(Set(byItem.keys) == ["S-1", "S-2", "S-3", "S-4", "S-5", "S-6", "S-7", "S-8", "S-9", "S-10"])

        let one = try #require(byItem["S-1"])
        #expect(one.route == .mergeQueue && one.evidence == .failed && one.execution == "e-S-1")
        #expect(one.repair == "repair-S-1-1" && one.repairedAt == now && one.log == "queue/b-4.log")
        #expect(one.journey == .followed(journey: QueueJourney(state: .rejected, batch: "b-4"), failingTests: ["A", "B"]))

        let two = try #require(byItem["S-2"]?.pullRequest)
        #expect(byItem["S-2"]?.evidence == .awaiting && byItem["S-2"]?.route == .pullRequest)
        #expect(two.number == 9 && two.needsMerge && two.updates == 2 && two.updateLimit == 3 && two.state == .open)
        #expect(two.checks == [LandingFollow.Check(name: "test", state: .failed, required: true, log: "https://ci.invalid/9")])
        // Merged on the forge but not found on master: a check that ran and could not confirm.
        #expect(byItem["S-3"]?.evidence == .unconfirmed)

        #expect(byItem["S-4"]?.route == .held && byItem["S-4"]?.evidence == .awaiting && byItem["S-4"]?.combined == "held-batch-2")
        #expect(byItem["S-5"]?.route == .held && byItem["S-5"]?.evidence == .confirmed && byItem["S-5"]?.combined == "held-batch-1")
        #expect(byItem["S-6"]?.evidence == .refused && byItem["S-6"]?.route == .direct)
        #expect(byItem["S-7"]?.evidence == .failed && byItem["S-7"]?.ahead == 2)
        // Waiting for the first read is a report awaiting evidence, with no journey yet.
        #expect(byItem["S-8"]?.evidence == .awaiting && byItem["S-8"]?.journey == nil)
        #expect(byItem["S-9"]?.evidence == .unconfirmed
                && byItem["S-9"]?.journey == .unavailable(reason: QueueStatusIssue.expired.description))
        #expect(byItem["S-10"]?.evidence == .awaiting && byItem["S-10"]?.journey == .notFollowed)
        #expect(HeldResults.combined(in: "landed") == nil && HeldResults.combined(in: HeldResults.combinedReasonPrefix) == nil)
        #expect(LandingCheckResult.couldNotCheck("x").ahead == nil && !LandingCheckResult.couldNotCheck("x").matches)
    }

    // MARK: The landing page

    @Test func aQueuedChangeShowsPlaceDistanceBatchStageElapsedFailureAndLog() throws {
        let state = try workspace()
        let queued = try landing("S-160", in: state)
        #expect(queued.evidence == .awaiting)
        #expect(queued.facts == [.queueState(.gating), .place(2), .batch("b-12"), .stage("integration"), .elapsed(12), .ahead(2)])
        #expect(LandingCallout.actions(for: queued).isEmpty)

        // Rejected: its failing tests and log, linked to the attempt that took up its repair.
        let rejected = try landing("S-161", in: state)
        #expect(rejected.evidence == .failed)
        #expect(rejected.failingTests == ["RemoteTests/testLostReply", "StoreTests/testMigration"])
        #expect(rejected.facts.contains(.failing(2)) && rejected.facts.contains(.repair("repair-alpha/S-161-1")))
        #expect(rejected.facts.contains(.log("queue/b-11/gate.log")))
        #expect(rejected.repairAttempt?.execution == execution(3))
        #expect(LandingCallout.actions(for: rejected) == [.repair])

        // Repaired and landed: it names and opens the rejection it repairs.
        let repaired = try landing("S-162", in: state)
        #expect(repaired.evidence == .confirmed)
        #expect(repaired.repairs?.execution == execution(4))
        #expect(repaired.facts.first == .repairs(attempt: 1))
        #expect(LandingCallout.actions(for: repaired) == [.rejected])

        // The inspector carries the page; an item nothing follows carries none.
        #expect(ItemTraceModel(snapshot: state, item: "alpha/S-160")?.landing == queued)
        var bare = state
        bare.landing = nil
        #expect(ItemTraceModel(snapshot: bare, item: "alpha/S-160")?.landing == nil)
    }

    @Test func aPullRequestOpensChecksUpdatesAndTheRequiredMergeAction() throws {
        let state = try workspace()
        let open = try landing("S-163", in: state)
        #expect(open.evidence == .awaiting && open.needsMaintainer)
        #expect(open.facts == [
            .pullRequest(212), .check(name: "build", state: .passed), .check(name: "test", state: .running),
            .check(name: "lint", state: .skipped), .updates(1), .updateLimit(3), .needsMerge,
        ])
        #expect(LandingCallout.actions(for: open) == [.inbox])

        // A verified merge: confirmed, nothing left for a person.
        let merged = try landing("S-164", in: state)
        #expect(merged.evidence == .confirmed && !merged.needsMaintainer)
        #expect(!merged.facts.contains(.needsMerge) && !merged.facts.contains(.mergedNotOnRemote))
        #expect(LandingCallout.actions(for: merged).isEmpty)
        #expect(LandingCallout.role(.failed) != LandingCallout.role(.passed))
    }

    @Test func heldResultsLinkToTheCombinedSubmissionByProjectAndMilestone() throws {
        let state = try workspace()
        let groups = HeldLandingGroups(snapshot: state, project: "example/alpha").groups
        #expect(groups.map(\.milestone) == ["v1.4.0", "v1.5.0"])
        #expect(groups[0].members.map(\.number) == ["S-165", "S-166"])
        #expect(groups[0].combined == "held-batch-7f3a" && groups[0].combinedAttempt?.execution == execution(11))
        #expect(groups[1].members.map(\.number) == ["S-167"] && groups[1].combined == nil)
        #expect(HeldLandingGroups(snapshot: state, project: "example/beta").groups.isEmpty)

        let carried = try landing("S-165", in: state)
        #expect(carried.facts == [.combined("held-batch-7f3a")])
        #expect(LandingCallout.actions(for: carried) == [.combined])
        let waiting = try landing("S-167", in: state)
        #expect(waiting.facts == [.awaitingCombined] && waiting.milestone == "v1.5.0")
        #expect(LandingCallout.actions(for: waiting) == [.heldResults])
    }

    @Test func aReportFailedFetchOrUnrelatedMergeStaysUnconfirmedAndRefusalReadsApart() throws {
        let state = try workspace()
        let reported = try landing("S-174", in: state)
        #expect(reported.evidence == .awaiting && reported.facts.isEmpty && reported.follow.reported == .queued)
        let fetch = try landing("S-168", in: state)
        #expect(fetch.evidence == .unconfirmed && fetch.facts.isEmpty)
        let unrelated = try landing("S-169", in: state)
        #expect(unrelated.evidence == .unconfirmed && unrelated.facts == [.ahead(1)])
        let refused = try landing("S-170", in: state)
        let failed = try landing("S-171", in: state)
        #expect(refused.evidence == .refused && failed.evidence == .failed && failed.facts == [.ahead(3)])
        #expect(LandingStyle.status(.refused) != LandingStyle.status(.failed))
        #expect(LandingStyle.symbol(.refused) != LandingStyle.symbol(.failed))
        #expect(WorkspaceStrings.landingEvidence(.refused) != WorkspaceStrings.landingEvidence(.failed))
        // None of the pending ones reads as landed anywhere.
        let board = BoardViewModel(queue: state.queue, now: state.now, journeys: state.journeys)
        for item in ["S-168", "S-169", "S-170", "S-172", "S-173", "S-174"] {
            #expect(board.card("alpha/\(item)")?.status != .landed, "\(item)")
        }
        #expect(try landing("S-172", in: state).facts == [.notFollowed, .ahead(1)])
        #expect(try landing("S-173", in: state).facts == [.unavailable("Lockkeeper status file has expired")])
        #expect(try landing("S-173", in: state).evidence == .unconfirmed)
    }

    @Test func landingStateDecodesSuppliedMissingAndMalformedFields() throws {
        let minimal = #"{"follows":[{"item":"S-1","route":"direct","evidence":"awaiting","checkedAt":"2026-12-17T09:00:00Z","ahead":-4,"log":""}]}"#
        let state = try JSONDecoder().decode(LandingState.self, from: Data(minimal.utf8))
        let follow = try #require(state.follows.first)
        #expect(follow.reason.isEmpty && follow.ahead == 0 && follow.log == nil && follow.pullRequest == nil)
        #expect(try JSONDecoder().decode(LandingState.self, from: Data("{}".utf8)) == LandingState())
        let pullRequest = #"{"number":4}"#
        let decoded = try JSONDecoder().decode(LandingFollow.PullRequest.self, from: Data(pullRequest.utf8))
        #expect(decoded == LandingFollow.PullRequest(number: 4))
        let badDate = minimal.replacingOccurrences(of: "2026-12-17T09:00:00Z", with: "yesterday")
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LandingState.self, from: Data(badDate.utf8)) }
        let badRoute = minimal.replacingOccurrences(of: "direct", with: "teleport")
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LandingState.self, from: Data(badRoute.utf8)) }

        // A fixture round-trips, and a state file without the field has none.
        let fixture = try workspace()
        let encoded = try JSONEncoder().encode(fixture)
        #expect(try CroisquesseinSnapshot.decode(from: encoded).landing == fixture.landing)
        #expect(try CroisquesseinSnapshot.decode(from: Data(#"{"version":1}"#.utf8)).landing == nil)
        #expect(fixture.landing?.follow(item: "alpha/S-160", repository: "example/beta") == nil)
    }

    // MARK: Locales

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndAccessibleLabelsCarryEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let language = Locale(identifier: locale)
        let english = try localisation("en")
        for key in WorkspaceStrings.landingKeys {
            let text = WorkspaceStrings.text(key, bundle: bundle)
            #expect(text != key, "\(locale) \(key)")
            if locale != "en", !WorkspaceStrings.landingCountKeys.contains(key) {
                #expect(text != WorkspaceStrings.text(key, bundle: english), "\(locale) \(key) is translated")
            }
        }

        // Zero, singular and plural counts.
        let counts: [(Int) -> String] = [
            { WorkspaceStrings.landingFact(.elapsed($0), bundle: bundle, locale: language) },
            { WorkspaceStrings.landingFact(.ahead($0), bundle: bundle, locale: language) },
            { WorkspaceStrings.landingFact(.failing($0), bundle: bundle, locale: language) },
            { WorkspaceStrings.landingFact(.updates($0), bundle: bundle, locale: language) },
            { WorkspaceStrings.heldCount($0, bundle: bundle, locale: language) },
        ]
        #expect(counts.count == WorkspaceStrings.landingCountKeys.count)
        for (index, count) in counts.enumerated() {
            let zero = count(0)
            let one = count(1)
            let many = count(3)
            #expect(!zero.isEmpty && !zero.contains("0") && !zero.contains("%"), "\(locale) \(index) zero: \(zero)")
            #expect(one.contains("1") && many.contains("3") && !one.contains("%") && !many.contains("%"), "\(locale) \(index)")
            if locale != "ja" {
                #expect(one.replacingOccurrences(of: "1", with: "") != many.replacingOccurrences(of: "3", with: ""),
                        "\(locale) has a plural form: \(one) / \(many)")
            }
        }

        // Every visible and spoken sentence the fixture draws, its values filled.
        let state = try workspace()
        var sentences: [String] = []
        for follow in state.landing?.follows ?? [] {
            let model = try #require(LandingDetailModel(snapshot: state, item: follow.item, repository: follow.repository))
            sentences += model.facts.map { WorkspaceStrings.landingFact($0, bundle: bundle, locale: language) }
            sentences += [
                WorkspaceStrings.landingLabel(model.number, evidence: model.evidence, bundle: bundle, locale: language),
                WorkspaceStrings.landingRoute(follow.route, bundle: bundle),
                WorkspaceStrings.landingEvidenceDetail(model.evidence, bundle: bundle),
                WorkspaceStrings.landingChecked(follow.checkedAt, bundle: bundle, locale: language),
            ]
            if let reported = follow.reported {
                sentences.append(WorkspaceStrings.landingReported(reported, bundle: bundle, locale: language))
            }
        }
        sentences += LandingCallout.Action.allCases.map { WorkspaceStrings.landingAction($0, bundle: bundle) }
        sentences += LandingFact.queueStates.map { WorkspaceStrings.landingFact(.queueState($0), bundle: bundle, locale: language) }
        sentences += LandingFact.checkStates.map {
            WorkspaceStrings.landingFact(.check(name: "test", state: $0), bundle: bundle, locale: language)
        }
        for sentence in sentences {
            #expect(!sentence.contains("%") && !sentence.isEmpty, "\(locale): \(sentence)")
        }
        let label = WorkspaceStrings.landingLabel("S-160", evidence: .awaiting, bundle: bundle, locale: language)
        #expect(label.contains("S-160") && label.contains(WorkspaceStrings.landingEvidence(.awaiting, bundle: bundle)))
        #expect(WorkspaceStrings.landingFact(.pullRequest(212), bundle: bundle, locale: language).contains("212"))
        #expect(WorkspaceStrings.landingFact(.combined("held-batch-7f3a"), bundle: bundle, locale: language).contains("held-batch-7f3a"))
        #expect(WorkspaceStrings.landingFact(.check(name: "build", state: .passed), bundle: bundle, locale: language).contains("build"))
    }

    // MARK: Captures

    static let views = [
        "workspace-138", "workspace-138-rejected", "workspace-138-repaired", "workspace-138-pull-request",
        "workspace-138-merged", "workspace-138-held", "workspace-138-held-results", "workspace-138-unconfirmed",
        "workspace-138-unrelated", "workspace-138-refused", "workspace-138-failed", "workspace-138-not-followed",
        "workspace-138-unavailable", "workspace-138-reported",
    ]

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        for view in Self.views {
            #expect(ViewCatalog.names.contains(view))
            #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
        }
        var frames: [CaptureBitmap] = []
        for view in Self.views {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 900))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    @Test func theCaptureCommandWritesAWorkspacePairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-138-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-138-rejected", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "1180x900",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-138-rejected-\(appearance).png").path))
        }
    }
}
