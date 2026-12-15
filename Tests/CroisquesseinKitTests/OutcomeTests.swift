import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A fixture receipt's text.
private func receipt(_ name: String) throws -> String {
    try String(contentsOf: Repository.fixture("receipts/\(name).md"), encoding: .utf8)
}

/// A queue row waiting on `waits`.
private func row(_ id: String, waitsOn waits: [String] = []) -> QueueItem {
    QueueItem(
        id: id, title: id, repository: "owner/name", itemClass: .slice, version: "v1.0.0", lane: "LOOP",
        waitsOnItems: waits, landing: "origin/master", skill: "do-slice")
}

/// A repository with a bare origin, a store and a worktree manager, on one `ManualClock`.
private struct Setup {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let manager: WorktreeManager

    static func make(now: Date = Date(timeIntervalSince1970: 1100)) async throws -> Setup {
        let repo = try await TempRepo.make()
        let clock = ManualClock(now: now)
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        return Setup(
            repo: repo, clock: clock, store: store,
            manager: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock))
    }

    func outcomes(followsLockkeeper: Bool = false, settings: OutcomeSettings = OutcomeSettings()) -> Outcomes {
        Outcomes(
            store: store, git: repo.git, clock: clock, settings: settings,
            queueLocations: followsLockkeeper ? ["owner/name": QueueStatusLocation(key: "example", home: repo.folder)] : [:])
    }

    func publish(_ name: String = "after-red", editing update: (inout [String: Any]) -> Void) throws {
        try lockkeeperFixture(name, editing: update)
            .write(to: repo.folder.appendingPathComponent(QueueObservation.filename), options: .atomic)
    }

    func act(on item: String, _ outcome: String, in folder: URL, using outcomes: Outcomes) async throws -> OutcomeAction {
        try #require(
            try await outcomes.act(on: record(item, receipt: receipt(outcome), in: folder), queue: [row(item)]).first)
    }

    /// The item's worktree from `base`, with one commit of its work, pushed to the origin's
    /// `master` when `push`.
    func work(_ item: String, base: WorktreeBase = .originMaster, push: Bool = false) async throws -> URL {
        let record = try await manager.worktree(for: item, in: repo.clone, base: base)
        let folder = URL(fileURLWithPath: record.path, isDirectory: true)
        try await repo.commit("\(item).md", "Work for \(item).\n", message: "Do \(item)", in: folder)
        if push { try await repo.git.run(["push", "--quiet", "origin", "HEAD:master"], in: folder) }
        return folder
    }

    /// The session record an item's worker left: its receipt, in its worktree.
    func record(_ item: String, receipt text: String?, in folder: URL) -> SessionRecord {
        SessionRecord(
            item: item, account: .claudeCode, startedAt: clock.now, endedAt: clock.now, exit: .completed,
            receipt: text, worktree: folder.path)
    }
}

@Suite struct OutcomeTests {
    // MARK: Reading the receipt

    @Test func eachFixtureReceiptReadsItsOutcome() throws {
        let settings = OutcomeSettings()
        for outcome in Outcome.allCases {
            let name = outcome.rawValue.replacingOccurrences(of: " ", with: "-")
            #expect(settings.read(try receipt(name)).outcome == outcome, "\(outcome)")
        }
        #expect(settings.read(try receipt("blocked")).detail == "S-13 has not landed")
        #expect(settings.read(try receipt("deferred")).decision == "D-90")
        #expect(settings.read(try receipt("failed")).detail == "the gate fails in OutcomeTests")
    }

    @Test func aReceiptMatchingNoPatternIsAnUnknownOutcomeWithItsReason() throws {
        let reading = OutcomeSettings().read(try receipt("unknown"))
        #expect(reading.outcome == nil)
        #expect(reading.unknownReason == "no line matches an outcome pattern")
        #expect(OutcomeSettings().read(nil).unknownReason == "the session left no receipt")
        #expect(OutcomeSettings().read("  \n").outcome == nil)
    }

    @Test func patternsAreSettingsAndALineMatchingTwoOutcomesIsNeverGuessed() {
        var settings = OutcomeSettings()
        settings.landed = "Result: merged\n\n  shipped  "
        #expect(settings.patterns(.landed) == ["Result: merged", "shipped"])
        #expect(settings.read("Everything SHIPPED to master.").outcome == .landed)
        #expect(settings.read("Outcome: landed").outcome == nil)
        settings.failed = "not merged"
        let both = settings.read("Result: merged? No: not merged")
        #expect(both.outcome == nil)
        #expect(both.unknownReason == "'Result: merged? No: not merged' matches the patterns of landed and failed")
        // The first line that matches decides; later ones are not read.
        #expect(OutcomeSettings().read("Outcome: built\nOutcome: landed").outcome == .built)
    }

    /// B-16: the reference setup's sessions end with their own close-out block, whose verdict words
    /// match no pattern, and wrote `Outcome: **queued**` in their receipt, which the bold breaks.
    @Test func aCloseOutBlockFollowedByTheOutcomeLineReadsAsThatLine() {
        let closeOut = """
            ```
            VERDICT   done — B-33 fixed, scoped tests green, queued to land
            LANDED    none — queued in the merge queue at 10d6aa5
            OPEN      none
            REPOS     moon-cola-ios: branch croisquessein/B-33 queued
            SESSION   close
            ```
            """
        #expect(OutcomeSettings().read(closeOut).outcome == nil)
        #expect(OutcomeSettings().read(closeOut + "\nOutcome: **queued**").outcome == nil)
        let reading = OutcomeSettings().read(closeOut + "\n\nOutcome: queued — croisquessein/B-33 at 10d6aa5")
        #expect(reading.outcome == .queued)
        #expect(reading.detail == "croisquessein/B-33 at 10d6aa5")
        let blocked = OutcomeSettings().read(closeOut + "\nOutcome: blocked — a privacy prompt at the Studio")
        #expect(blocked.outcome == .blocked && blocked.detail == "a privacy prompt at the Studio")
    }

    /// B-16: the brief's outcome section names each outcome's configured pattern, and the line a
    /// worker copies from it reads back as that outcome, so every name maps.
    @Test func everyLineTheBriefOffersReadsBackAsItsOwnOutcome() {
        var settings = OutcomeSettings()
        settings.landed = "Result: merged\nOutcome: landed"
        settings.escalated = "  \n"
        let section = settings.briefInstruction()
        #expect(section.hasPrefix("## Outcome\n\nEnd your final message with exactly one line"))
        let offered = section.split(separator: "\n").filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) }
        let expected: [Outcome] = [.landed, .queued, .pullRequest, .held, .built, .blocked, .deferred, .failed]
        #expect(offered.count == expected.count)
        for (line, outcome) in zip(offered, expected) {
            #expect(settings.read(line).outcome == outcome, "\(line)")
        }
        #expect(offered.first?.hasPrefix("Result: merged — ") == true)
        #expect(offered.contains { $0.hasPrefix("Outcome: pull request — ") })
        // Only the offered lines hold a pattern: the section's own prose reads as no outcome.
        let prose = section.split(separator: "\n").filter { !$0.hasPrefix("- ") }.joined(separator: "\n")
        #expect(settings.read(prose).outcome == nil)
        #expect(settings.briefInstruction(implementing: true)
            .contains("Unless you return exactly ready-for-verification, end your final message"))
        var silent = OutcomeSettings()
        for outcome in Outcome.allCases { silent[keyPath: OutcomeSettings.keyPath(outcome)] = "" }
        #expect(silent.briefInstruction() == "")
    }

    @Test func settingsStoredBeforeAFieldExistedReadItsDefault() throws {
        let decoded = try JSONDecoder().decode(OutcomeSettings.self, from: Data(#"{"landed":"merged"}"#.utf8))
        #expect(decoded == OutcomeSettings(landed: "merged"))
        #expect(OutcomeSettings().queued == "Outcome: queued")
    }

    @Test func theStoreKeepsTheOutcomeSettings() async throws {
        let setup = try await Setup.make()
        #expect(try await setup.store.outcomeSettings() == OutcomeSettings())
        try await setup.store.setSetting(
            """
            {"deferred":"Deferred:","mergeQueueCommand":"old queue",
             "pullRequest":"PR:","pullRequestStatusCommand":"fixture status",
             "pullRequestUpdateCommand":"fixture update","pullRequestUpdateLimit":4}
            """,
            for: OutcomeSettings.settingKey)
        let settings = try await setup.store.outcomeSettings()
        #expect(settings == OutcomeSettings(
            pullRequest: "PR:", pullRequestStatusCommand: "fixture status",
            pullRequestUpdateCommand: "fixture update", pullRequestUpdateLimit: 4, deferred: "Deferred:"))
        try await setup.store.setOutcomeSettings(settings)
        let saved = try #require(try await setup.store.setting(OutcomeSettings.settingKey))
        #expect(!saved.contains("mergeQueueCommand"))
        #expect(try await setup.store.outcomeSettings() == settings)
    }

    // MARK: Landed

    @Test func aLandedReceiptWithTheBranchPushedIsConfirmedAndClosed() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-901", push: true)
        let actions = try await setup.outcomes().act(on: setup.record("S-901", receipt: try receipt("landed"), in: folder))
        #expect(actions.count == 1)
        #expect(actions[0].outcome == .landed)
        #expect(actions[0].step == .closed)
        #expect(actions[0].reason == "origin/master..HEAD counts 0 after a fetch")
        #expect(actions[0].branch == "croisquessein/S-901")
        #expect(try await setup.store.latestOutcome(item: "S-901") == actions[0])
    }

    @Test func aLandedReceiptWithTheBranchNotPushedIsAFailedLandingNotALanding() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-902")
        let action = try #require(
            try await setup.outcomes().act(on: setup.record("S-902", receipt: try receipt("landed"), in: folder)).first)
        #expect(action.step == .failedLanding)
        #expect(action.reason == "origin/master..HEAD counts 1 after a fetch: a commit is not on the remote")
        #expect(try await setup.store.latestOutcome(item: "S-902")?.step == .failedLanding)
    }

    @Test func aLandingIsCheckedAfterAFetchSoAPushFromElsewhereCounts() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-915")
        // Another clone pushes the same commit; the worktree's own remote-tracking ref is stale until fetched.
        let commit = try await setup.repo.head(of: folder)
        try await setup.repo.git.run(["push", "--quiet", setup.repo.origin.path, "\(commit):refs/heads/master"], in: folder)
        let check = await LandingCheck(git: setup.repo.git).check(worktree: folder)
        #expect(check == .confirmed)
    }

    @Test func aRemoteThatCannotBeAskedLeavesTheLandingUnconfirmed() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-916")
        try await setup.repo.git.run(["remote", "set-url", "origin", "/nonexistent/origin.git"], in: folder)
        let action = try #require(
            try await setup.outcomes().act(on: setup.record("S-916", receipt: try receipt("landed"), in: folder)).first)
        #expect(action.step == .landingUnconfirmed)
        #expect(action.reason.hasPrefix("could not check the remote: git fetch --quiet origin failed"))
    }

    @Test func aLandedClaimUsesTheRepositoriesCurrentLockkeeperFile() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-917")
        let outcomes = setup.outcomes(followsLockkeeper: true)
        let waiting = try await setup.act(on: "S-917", "landed", in: folder, using: outcomes)
        #expect(waiting.step == .landingUnconfirmed)
        #expect(waiting.reason == QueueObservation.ReadError.missing.description)
        try setup.publish {
            $0["items"] = [["branch": "croisquessein/S-917", "state": "landed", "status_code": 2, "detail": ""]]
        }
        let unconfirmed = try await setup.act(on: "S-917", "landed", in: folder, using: outcomes)
        #expect(unconfirmed.step == .landingUnconfirmed)
        #expect(unconfirmed.reason == "Lockkeeper cannot confirm the recorded landing")
        #expect(unconfirmed.journey == nil)
        try setup.publish {
            $0["items"] = [["branch": "croisquessein/S-917", "state": "landed", "status_code": 0, "detail": ""]]
        }
        let closed = try await setup.act(on: "S-917", "landed", in: folder, using: outcomes)
        #expect(closed.step == .closed)
        #expect(closed.reason == "Lockkeeper says landed")
        #expect(closed.journey?.state == .landed)
    }

    // MARK: Queued

    @Test func aRejectedBranchProducesOnlyOneRepairWithItsTestsAndLog() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-903")
        let outcomes = setup.outcomes(followsLockkeeper: true)
        let queued = try await setup.act(on: "S-903", "queued", in: folder, using: outcomes)
        #expect(queued.step == .followingQueue)
        #expect(queued.repository == "owner/name")
        try setup.publish {
            $0["items"] = [["branch": "croisquessein/S-903", "state": "rejected", "status_code": 1, "detail": "gate failed"]]
            var red = $0["last_red"] as! [String: Any]
            red["rejected"] = "croisquessein/S-903"
            $0["last_red"] = red
        }
        async let first = outcomes.followQueue()
        async let second = outcomes.followQueue()
        let followed = try await first + second
        #expect(followed.map(\.step) == [.repair])
        let repair = try #require(followed.first?.repair)
        #expect(repair.id == "repair-S-903-1")
        #expect(repair.branch == "croisquessein/S-903")
        #expect(repair.failingTests == ["Tests/first", "Tests/second"])
        #expect(repair.log == "/example/logs/batch-1.log")
        #expect(try await setup.store.repairItems() == [repair])
        #expect(try await setup.store.latestOutcome(item: "S-903")?.step == .repair)
        #expect(try await outcomes.followQueue().isEmpty)
    }

    @Test(arguments: ["conflict", "needs-intervention", "withdrawn"])
    func aTerminalBranchUsesItsOwnDetails(_ state: String) async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-911")
        let outcomes = setup.outcomes(followsLockkeeper: true)
        _ = try await setup.act(on: "S-911", "queued", in: folder, using: outcomes)
        try setup.publish {
            $0["items"] = [["branch": "croisquessein/S-911", "state": state, "status_code": 1, "detail": "this branch needs attention"]]
        }
        let action = try #require(try await outcomes.followQueue().first)
        if state == "conflict" {
            #expect(action.step == .repair)
            #expect(action.repair?.blocker == "this branch needs attention")
            #expect(action.repair?.failingTests == nil)
            #expect(action.repair?.log == "")
        } else {
            #expect(action.step == .parked)
            #expect(action.reason == "this branch needs attention")
        }
    }

    @Test func queueProgressRecordsStateBatchAndStageChangesButKeepsTheJourneyWhenExpired() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-918")
        let outcomes = setup.outcomes(followsLockkeeper: true)
        _ = try await setup.act(on: "S-918", "queued", in: folder, using: outcomes)
        let missing = try #require(try await outcomes.followQueue().first)
        #expect(missing.reason == QueueObservation.ReadError.missing.description)
        #expect(try await outcomes.followQueue().isEmpty)

        let branch = "croisquessein/S-918"
        func publish(_ state: String, batch: String, stage: String, elapsed: Int) throws {
            try setup.publish("gating") {
                $0["items"] = [["branch": branch, "state": state, "status_code": 3, "detail": "", "position": 1]]
                $0["batch"] = ["id": batch, "tier": "full", "members": [branch],
                               "gate": ["stage": stage, "elapsed_seconds": elapsed]]
            }
        }
        try setup.publish("idle") { _ in }
        let unlisted = try #require(try await outcomes.followQueue().first)
        #expect(unlisted.reason == "Lockkeeper status does not list \(branch)")
        #expect(try await outcomes.followQueue().isEmpty)
        try publish("batched", batch: "batch-1", stage: "build", elapsed: 1)
        #expect(try await outcomes.followQueue().first?.journey?.state == .batched)
        try publish("gating", batch: "batch-1", stage: "build", elapsed: 2)
        #expect(try await outcomes.followQueue().first?.journey?.state == .gating)
        try publish("gating", batch: "batch-2", stage: "build", elapsed: 3)
        #expect(try await outcomes.followQueue().first?.journey?.batch == "batch-2")
        try publish("gating", batch: "batch-2", stage: "run", elapsed: 4)
        let gating = try #require(try await outcomes.followQueue().first)
        #expect(gating.journey?.stage == "run")
        try publish("gating", batch: "batch-2", stage: "run", elapsed: 5)
        #expect(try await outcomes.followQueue().isEmpty)

        try setup.publish {
            $0["items"] = [["branch": branch, "state": "landed", "status_code": 2, "detail": ""]]
        }
        let unconfirmed = try #require(try await outcomes.followQueue().first)
        #expect(unconfirmed.step == .followingQueue)
        #expect(unconfirmed.journey == gating.journey)
        #expect(unconfirmed.reason == "Lockkeeper cannot confirm the recorded landing")
        #expect(try await outcomes.followQueue().isEmpty)

        setup.clock.advance(by: .seconds(120))
        try setup.publish {
            $0["items"] = [["branch": branch, "state": "landed", "status_code": 0, "detail": ""]]
        }
        let expired = try #require(try await outcomes.followQueue().first)
        #expect(expired.step == .followingQueue)
        #expect(expired.reason == QueueObservation.ReadError.expired.description)
        #expect(expired.journey == gating.journey)
        #expect(try await outcomes.followQueue().isEmpty)
    }

    @Test func unconfiguredRepositoriesUseOnlyTheRemote() async throws {
        let setup = try await Setup.make()
        let pushed = try await setup.work("S-919", push: true)
        let waiting = try await setup.work("S-920")
        let outcomes = setup.outcomes()
        let first = try await setup.act(on: "S-919", "queued", in: pushed, using: outcomes)
        let second = try await setup.act(on: "S-920", "queued", in: waiting, using: outcomes)
        #expect(first.reason == "not followed: not on Lockkeeper")
        #expect(second.reason == first.reason)
        let actions = try await outcomes.followQueue()
        #expect(actions.map(\.item) == ["S-919"])
        #expect(actions.first?.step == .closed)
        #expect(try await setup.store.outcomes(item: "S-920") == [second])
        try await setup.repo.git.run(["switch", "--quiet", "--detach", "origin/master"], in: waiting)
        #expect(try await outcomes.followQueue().isEmpty)
        #expect(try await setup.store.outcomes(item: "S-920") == [second])
    }

    @Test func oldStoredOutcomeAndRepairDecodeWithoutTheNewFields() throws {
        let previous = try OutcomeAction.decoded(
            """
            {"item":"S-1","outcome":"queued","step":"repair","reason":"red","at":"2026-12-10T12:00:00Z",
             "repair":{"id":"repair-S-1-1","item":"S-1","branch":"croisquessein/S-1","blocker":"check failed",
                       "log":"","createdAt":"2026-12-10T12:00:00Z"}}
            """)
        #expect(previous.journey == nil)
        #expect(previous.repository == nil)
        #expect(previous.repair?.failingTests == nil)
    }

    // MARK: Built

    @Test func aBuiltItemsDependentMayStartFromItsBranchAndIsRefusedLandingBeforeIt() async throws {
        let setup = try await Setup.make()
        let built = try await setup.work("S-904")
        let outcomes = setup.outcomes()
        let held = try #require(
            try await outcomes.act(on: setup.record("S-904", receipt: try receipt("built"), in: built)).first)
        #expect(held.step == .heldForAcceptance)
        let dependent = row("S-913", waitsOn: ["S-904"])
        let base = try #require(try await outcomes.stackBase(for: dependent))
        #expect(base == .branch("croisquessein/S-904"))
        // It starts stacked on the built branch, and even pushed, its landing is refused.
        let folder = try await setup.work("S-913", base: base, push: true)
        let builtTip = try await setup.repo.head(of: built)
        #expect(try await setup.repo.git.run(["merge-base", "--is-ancestor", builtTip, "HEAD"], in: folder).isEmpty)
        let queue = [row("S-904"), dependent]
        let refused = try #require(
            try await outcomes.act(on: setup.record("S-913", receipt: try receipt("landed"), in: folder), queue: queue).first)
        #expect(refused.step == .landingRefused)
        #expect(refused.reason == "lands only after S-904, built and not landed")
        // Once the built item has closed, the dependent's landing is checked as any other.
        try await setup.store.recordOutcomes([OutcomeAction(
            item: "S-904", outcome: .landed, step: .closed, reason: "accepted", at: setup.clock.now)])
        let landed = try #require(
            try await outcomes.act(on: setup.record("S-913", receipt: try receipt("landed"), in: folder), queue: queue).first)
        #expect(landed.step == .closed)
    }

    @Test func onlyOneBuiltDependencyGivesAStackBase() async throws {
        let setup = try await Setup.make()
        let outcomes = setup.outcomes()
        #expect(try await outcomes.stackBase(for: row("S-920")) == nil)
        #expect(try await outcomes.stackBase(for: row("S-920", waitsOn: ["S-921"])) == nil)
        try await setup.store.recordOutcomes([
            OutcomeAction(item: "S-921", outcome: .built, step: .heldForAcceptance, reason: "", branch: "b1", at: setup.clock.now),
            OutcomeAction(item: "S-922", outcome: .built, step: .heldForAcceptance, reason: "", branch: "b2", at: setup.clock.now),
        ])
        #expect(try await outcomes.stackBase(for: row("S-920", waitsOn: ["S-921"])) == .branch("b1"))
        #expect(try await outcomes.stackBase(for: row("S-920", waitsOn: ["S-921", "S-922"])) == nil)
    }

    // MARK: Blocked, deferred, escalated, failed, unknown

    @Test func aBlockedItemWaitsOnTheBlockerItsReceiptNames() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-905")
        let action = try #require(
            try await setup.outcomes().act(on: setup.record("S-905", receipt: try receipt("blocked"), in: folder)).first)
        #expect(action.step == .waitingOnBlocker)
        #expect(action.reason == "S-13 has not landed")
    }

    @Test func aDeferredReceiptParksTheItemAndEveryDependent() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-906")
        let queue = [row("S-907", waitsOn: ["S-906"]), row("S-912", waitsOn: ["S-907"]), row("S-914"), row("S-906")]
        let actions = try await setup.outcomes().act(
            on: setup.record("S-906", receipt: try receipt("deferred"), in: folder), queue: queue)
        #expect(actions.map(\.item) == ["S-906", "S-907", "S-912"])
        #expect(actions.allSatisfy { $0.step == .parked && $0.decision == "D-90" })
        #expect(actions[0].reason == "deferred to D-90, with its dependents")
        #expect(actions[1].reason == "depends on S-906, deferred to D-90")
        #expect(actions[2].cause == "S-906")
        for item in ["S-906", "S-907", "S-912"] {
            #expect(try await setup.store.latestOutcome(item: item)?.step == .parked)
        }
        #expect(try await setup.store.latestOutcome(item: "S-914") == nil)
    }

    @Test func escalatedAndFailedMarkTheRowAndMoveOn() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-908")
        let outcomes = setup.outcomes()
        let escalated = try await outcomes.act(on: setup.record("S-908", receipt: try receipt("escalated"), in: folder))
        let failed = try await outcomes.act(on: setup.record("S-909", receipt: try receipt("failed"), in: folder))
        #expect(escalated.map(\.step) == [.marked])
        #expect(escalated.first?.reason == "the change crosses three lanes' files")
        #expect(failed.first?.reason == "the gate fails in OutcomeTests")
        #expect(failed.first?.description == "S-909: failed → marked (the gate fails in OutcomeTests)")
        let bare = try await outcomes.act(on: setup.record("S-923", receipt: "Outcome: escalated", in: folder))
        #expect(bare.first?.reason == "the receipt gives no reason")
    }

    @Test func aReceiptMatchingNoPatternIsParkedAsAnUnknownOutcomeNeverGuessed() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-910", push: true)
        let action = try #require(
            try await setup.outcomes().act(on: setup.record("S-910", receipt: try receipt("unknown"), in: folder)).first)
        #expect(action.outcome == nil)
        #expect(action.outcomeName == "unknown outcome")
        #expect(action.step == .parked)
        #expect(action.reason == "no line matches an outcome pattern; never guessed")
    }

    @Test func dependentsAreFoundThroughEveryWait() {
        let queue = [row("A"), row("B", waitsOn: ["A"]), row("C", waitsOn: ["B"]), row("D", waitsOn: ["C", "X"]), row("E")]
        #expect(Outcomes.dependents(of: "A", in: queue) == ["B", "C", "D"])
        #expect(Outcomes.dependents(of: "E", in: queue).isEmpty)
    }

    @Test func theStoreKeepsEveryActionAndEachItemsLatest() async throws {
        let setup = try await Setup.make()
        let at = setup.clock.now
        try await setup.store.recordOutcomes([
            OutcomeAction(item: "S-1", outcome: .queued, step: .followingQueue, reason: "q", at: at),
            OutcomeAction(item: "S-2", outcome: .built, step: .heldForAcceptance, reason: "b", at: at),
            OutcomeAction(item: "S-1", outcome: .queued, step: .closed, reason: "c", at: at.addingTimeInterval(60)),
        ])
        #expect(try await setup.store.outcomes(item: "S-1").map(\.step) == [.followingQueue, .closed])
        #expect(try await setup.store.latestOutcomes().map(\.item) == ["S-1", "S-2"])
        #expect(try await setup.store.latestOutcomes().map(\.step) == [.closed, .heldForAcceptance])
    }

    // MARK: Scenario

    @Test func theOutcomesScenarioShowsEachReceiptsOutcomeAndNextStep() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/outcomes.json"))
        let outcomes = try #require(export.outcomes)
        // The three queued items reach distinct stages through the files.
        let steps = Dictionary(outcomes.map { ($0.item, $0.next) }, uniquingKeysWith: { $1 })
        #expect(steps == [
            "S-901": "closed", "S-902": "failed landing", "S-903": "repair", "S-904": "held for acceptance",
            "S-905": "waiting on its blocker", "S-906": "parked", "S-907": "parked", "S-912": "parked",
            "S-908": "marked", "S-909": "marked", "S-910": "parked", "S-913": "landing refused",
            "S-921": "closed", "S-922": "following the merge queue",
        ])
        #expect(outcomes.first { $0.item == "S-910" }?.outcome == "unknown outcome")
        #expect(outcomes.filter { $0.item == "S-903" }.map(\.next) == ["following the merge queue", "repair"])
        #expect(outcomes.first { $0.item == "S-907" }?.receipt == nil)
        #expect(outcomes.first { $0.item == "S-901" }?.receipt == "landed.md")
        #expect(export.repairs?.map(\.id) == ["repair-S-903-1"])
        #expect(export.repairs?.first?.failingTests == ["Tests/first", "Tests/second"])
        #expect(export.repairs?.first?.log == "/example/logs/batch-1.log")
        #expect(outcomes.last { $0.item == "S-921" }?.journey?.state == .landed)
        let gating = outcomes.filter { $0.item == "S-922" }.compactMap(\.journey)
        #expect(gating.count == 2)
        #expect(gating.first?.batch == "batch-1")
        #expect(gating.first?.stage == "run")
        #expect(gating.first == gating.last)
        #expect(outcomes.last?.reason == QueueObservation.ReadError.expired.description)
    }
}
