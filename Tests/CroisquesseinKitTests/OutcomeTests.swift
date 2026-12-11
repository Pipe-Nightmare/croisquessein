import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder; `queue` there prints any fixture file, so it stands in for the merge
/// queue command too.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

/// A fixture receipt's text.
private func receipt(_ name: String) throws -> String {
    try String(contentsOf: Repository.fixture("receipts/\(name).md"), encoding: .utf8)
}

/// `'<bin>/queue' '<file>'`: a merge queue command printing `file`.
private func mergeQueueCommand(_ file: URL) -> String {
    [fixtureBin.appendingPathComponent("queue"), file]
        .map { "'" + $0.standardizedFileURL.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
        .joined(separator: " ")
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

    static func make() async throws -> Setup {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        return Setup(
            repo: repo, clock: clock, store: store,
            manager: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock))
    }

    func outcomes(_ settings: OutcomeSettings = OutcomeSettings()) -> Outcomes {
        Outcomes(
            store: store, git: repo.git, clock: clock, settings: settings, runner: SystemProcessRunner(),
            home: repo.folder.appendingPathComponent("home", isDirectory: true))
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
            #expect(settings.read(try receipt(outcome.rawValue)).outcome == outcome, "\(outcome)")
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

    @Test func settingsStoredBeforeAFieldExistedReadItsDefault() throws {
        let decoded = try JSONDecoder().decode(OutcomeSettings.self, from: Data(#"{"landed":"merged"}"#.utf8))
        #expect(decoded == OutcomeSettings(landed: "merged"))
        #expect(OutcomeSettings().queued == "Outcome: queued")
        #expect(OutcomeSettings().hasMergeQueue == false)
    }

    @Test func theStoreKeepsTheOutcomeSettings() async throws {
        let setup = try await Setup.make()
        #expect(try await setup.store.outcomeSettings() == OutcomeSettings())
        let settings = OutcomeSettings(deferred: "Deferred:", mergeQueueCommand: "merge-queue.sh owner/name")
        try await setup.store.setOutcomeSettings(settings)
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

    @Test func aLandedClaimTheMergeQueueSaysLandedIsClosed() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-917")
        let file = setup.repo.folder.appendingPathComponent("merge-queue.json")
        try Data(#"{"format": 1, "entries": [{"id": "S-917", "state": "landed"}]}"#.utf8).write(to: file)
        let outcomes = setup.outcomes(OutcomeSettings(mergeQueueCommand: mergeQueueCommand(file)))
        let action = try #require(
            try await outcomes.act(on: setup.record("S-917", receipt: try receipt("landed"), in: folder)).first)
        #expect(action.step == .closed)
        #expect(action.reason == "the merge queue says landed")
    }

    // MARK: Queued

    @Test func aQueuedItemTheQueueLaterRejectsBecomesARepairItemWithBranchBlockerAndLog() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-903")
        let outcomes = setup.outcomes(
            OutcomeSettings(mergeQueueCommand: mergeQueueCommand(Repository.fixture("receipts/merge-queue.json"))))
        let queued = try #require(
            try await outcomes.act(on: setup.record("S-903", receipt: try receipt("queued"), in: folder)).first)
        #expect(queued.step == .followingQueue)
        #expect(queued.reason == "waits for the merge queue to land or reject it")
        setup.clock.advance(by: .seconds(300))
        let followed = try await outcomes.followQueue()
        #expect(followed.count == 1)
        let repair = try #require(followed.first?.repair)
        #expect(followed.first?.step == .repair)
        #expect(repair.id == "repair-S-903-1")
        #expect(repair.item == "S-903")
        #expect(repair.branch == "croisquessein/S-903")
        #expect(repair.blocker == "check failed: test")
        #expect(repair.log.hasPrefix("OutcomeTests.swift:41: expectation failed"))
        #expect(repair.createdAt == setup.clock.now)
        #expect(try await setup.store.repairItems() == [repair])
        #expect(try await setup.store.latestOutcome(item: "S-903")?.step == .repair)
        // Followed once more, nothing is following the queue, so nothing repeats.
        #expect(try await outcomes.followQueue().isEmpty)
    }

    @Test func aQueuedItemStillWaitingKeepsBeingFollowedAndOneLandedCloses() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-911")
        let file = setup.repo.folder.appendingPathComponent("merge-queue.json")
        try Data(#"{"format": 1, "entries": [{"id": "S-911", "state": "waiting"}]}"#.utf8).write(to: file)
        let outcomes = setup.outcomes(OutcomeSettings(mergeQueueCommand: mergeQueueCommand(file)))
        try await outcomes.act(on: setup.record("S-911", receipt: try receipt("queued"), in: folder))
        #expect(try await outcomes.followQueue().isEmpty)
        #expect(try await setup.store.latestOutcome(item: "S-911")?.step == .followingQueue)
        try Data(#"{"format": 1, "entries": [{"id": "S-911", "state": "landed"}]}"#.utf8).write(to: file)
        let closed = try await outcomes.followQueue()
        #expect(closed.map(\.step) == [.closed])
        #expect(closed.first?.reason == "the merge queue says landed")
    }

    @Test func aMergeQueueCommandThatFailsThrowsAndChangesNothing() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-918")
        let outcomes = setup.outcomes(OutcomeSettings(mergeQueueCommand: "exit 3"))
        try await outcomes.act(on: setup.record("S-918", receipt: try receipt("queued"), in: folder))
        await #expect(throws: OutcomeError.mergeQueue(.exited(3, stderr: ""))) { try await outcomes.followQueue() }
        #expect(try await setup.store.latestOutcome(item: "S-918")?.step == .followingQueue)
        let unset = try await setup.outcomes().act(on: setup.record("S-919", receipt: try receipt("queued"), in: folder))
        #expect(unset.first?.reason == "no merge queue command is set to follow it")
    }

    @Test func theMergeQueueReaderRefusesABadRowAndKeepsTheRest() {
        let output = #"{"format": 1, "entries": [{"id": "S-1", "state": "landed"}, {"id": "S-2", "state": "lost"}]}"#
        guard case .success(let reading) = MergeQueueAdapter.parse(output) else {
            Issue.record("the merge queue was not read")
            return
        }
        #expect(reading.entries == [MergeQueueEntry(id: "S-1", state: .landed)])
        #expect(reading.refused.map(\.id) == ["S-2"])
        #expect(MergeQueueAdapter.parse(#"{"format": 2, "entries": []}"#) == .failure(
            .unreadable("format 2 is newer than the 1 this build reads")))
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
        // Each item's latest step: S-903 is followed through the merge queue, then repaired.
        let steps = Dictionary(outcomes.map { ($0.item, $0.next) }, uniquingKeysWith: { $1 })
        #expect(steps == [
            "S-901": "closed", "S-902": "failed landing", "S-903": "repair", "S-904": "held for acceptance",
            "S-905": "waiting on its blocker", "S-906": "parked", "S-907": "parked", "S-912": "parked",
            "S-908": "marked", "S-909": "marked", "S-910": "parked", "S-913": "landing refused",
        ])
        #expect(outcomes.first { $0.item == "S-910" }?.outcome == "unknown outcome")
        #expect(outcomes.filter { $0.item == "S-903" }.map(\.next) == ["following the merge queue", "repair"])
        #expect(outcomes.first { $0.item == "S-907" }?.receipt == nil)
        #expect(outcomes.first { $0.item == "S-901" }?.receipt == "landed.md")
        #expect(export.repairs?.map(\.id) == ["repair-S-903-1"])
        #expect(export.repairs?.first?.blocker == "check failed: test")
    }
}
