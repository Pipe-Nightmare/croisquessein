import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The held receipt fixture's text.
private func heldReceipt() throws -> String {
    try String(contentsOf: Repository.fixture("receipts/held.md"), encoding: .utf8)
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

    func outcomes(_ held: HeldSettings = HeldSettings()) -> Outcomes {
        Outcomes(
            store: store, git: repo.git, clock: clock, settings: OutcomeSettings(), held: held,
            runner: SystemProcessRunner(), home: repo.folder.appendingPathComponent("home", isDirectory: true))
    }

    /// The item's worktree, with one commit per path in `files` (none for an empty list).
    func work(_ item: String, files: [String]) async throws -> URL {
        let record = try await manager.worktree(for: item, in: repo.clone)
        let folder = URL(fileURLWithPath: record.path, isDirectory: true)
        for file in files {
            try repo.write(file, "Recorded by \(item).\n", in: folder)
            try await repo.git.run(["add", file], in: folder)
            try await repo.git.run(["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", "Record \(file)"], in: folder)
        }
        return folder
    }

    /// The session record the item's worker left: the held receipt, in its worktree.
    func record(_ item: String, in folder: URL) throws -> SessionRecord {
        SessionRecord(
            item: item, account: .codex, startedAt: clock.now, endedAt: clock.now, exit: .completed,
            receipt: try heldReceipt(), worktree: folder.path)
    }

    /// The commits on `folder`'s `HEAD` the origin's `master` lacks, oldest first.
    func commits(in folder: URL) async throws -> [String] {
        try await repo.git.run(["rev-list", "--reverse", "origin/master..HEAD"], in: folder)
    }
}

/// Serialized: each test runs many `git` processes, and run side by side they starve the suites
/// with a time limit (`ConfigPipelineTests`) on a small CI runner.
@Suite(.serialized) struct HeldResultsTests {
    // MARK: Settings

    @Test func theHeldSettingsDefaultToTheInstructionAndTheReferenceTrackerFiles() async throws {
        let settings = HeldSettings()
        #expect(settings.instruction == "If your only change records tracker state, such as a blocker you found, "
            + "commit it on your branch, do not open a pull request, and end with outcome held.")
        #expect(settings.patterns == [
            "ISSUES.md", "DECISIONS.md", "SLICES.md", "ROADMAP.md", "ROADMAP-LINKS.md", "LANES.md", "FIX-BACKLOG.md",
            "docs/slices/v*/S-*.md", "docs/issues/[BH]-*.md", "docs/decisions/D-*.md",
            "docs/lanes/*.md", "docs/features/F-*.md",
        ])
        #expect(OutcomeSettings().held == "Outcome: held")
        #expect(OutcomeSettings().read(try heldReceipt()).outcome == .held)
        // Stored before a field existed: that field reads its default.
        let decoded = try JSONDecoder().decode(HeldSettings.self, from: Data(#"{"instruction":""}"#.utf8))
        #expect(decoded == HeldSettings(instruction: ""))
        #expect(decoded.briefInstruction == nil)
        let setup = try await Setup.make()
        #expect(try await setup.store.heldSettings() == HeldSettings())
        let changed = HeldSettings(instruction: "End with outcome held.", trackerPatterns: "backlog/*\n\n  NOTES.md ")
        try await setup.store.setHeldSettings(changed)
        #expect(try await setup.store.heldSettings() == changed)
        #expect(changed.patterns == ["backlog/*", "NOTES.md"])
    }

    @Test func olderDefaultPatternsRecognizeSeparateRecords() throws {
        let legacy = HeldSettings(trackerPatterns: [
            "ISSUES.md", "DECISIONS.md", "SLICES.md", "ROADMAP.md", "ROADMAP-LINKS.md", "LANES.md", "FIX-BACKLOG.md",
        ].joined(separator: "\n"))
        let decoded = try JSONDecoder().decode(HeldSettings.self, from: JSONEncoder().encode(legacy))
        #expect(decoded.isTracker("ISSUES.md"))
        #expect(decoded.isTracker("docs/slices/v1.2.0/S-101.md"))
        #expect(decoded.isTracker("docs/issues/H-04.md"))
        #expect(decoded.isTracker("docs/features/F-02.md"))
        #expect(!decoded.isTracker("docs/slices/v1.2.0/Other.swift"))
    }

    @Test func aTrackerPatternMatchesThePathFromTheRepositorysRoot() {
        let settings = HeldSettings(trackerPatterns: "ISSUES.md\nbacklog/*\n*.tracker")
        #expect(settings.isTracker("ISSUES.md"))
        #expect(!settings.isTracker("docs/ISSUES.md"))
        #expect(settings.isTracker("backlog/slices/S-1.md"))
        #expect(settings.isTracker("notes.tracker"))
        #expect(!settings.isTracker("Sources/X.swift"))
        #expect(!HeldSettings(trackerPatterns: "").isTracker("ISSUES.md"))
    }

    // MARK: Holding

    @Test func aHeldReceiptWhoseDiffTouchesOnlyIssuesIsStoredHeldWithItsBranchAndCommits() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-1", files: ["ISSUES.md"])
        let commits = try await setup.commits(in: folder)
        #expect(commits.count == 1)
        let actions = try await setup.outcomes().act(on: try setup.record("S-1", in: folder))
        let action = try #require(actions.first)
        #expect(actions.count == 1)
        #expect(action.outcome == .held)
        #expect(action.step == .held)
        #expect(action.branch == "croisquessein/S-1")
        #expect(action.reason
            == "only tracker files change (ISSUES.md); 1 commit on croisquessein/S-1 kept for one combined landing")
        #expect(try await setup.store.latestOutcome(item: "S-1")?.step == .held)
        #expect(try await setup.store.heldResults() == [HeldResult(
            item: "S-1", repository: setup.repo.clone.path, branch: "croisquessein/S-1", commits: commits,
            paths: ["ISSUES.md"], worktree: folder.path, heldAt: setup.clock.now)])
    }

    @Test func everyCommitIsKeptOldestFirstAndAMovedMasterAddsNoPath() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-2", files: ["ISSUES.md", "DECISIONS.md"])
        // The remote moves on after the branch parted: its file is not the branch's change.
        _ = try await setup.repo.advanceRemote("Moved.swift", "moved\n")
        let commits = try await setup.commits(in: folder)
        let action = try #require(try await setup.outcomes().act(on: try setup.record("S-2", in: folder)).first)
        #expect(action.step == .held, "\(action.reason)")
        let held = try #require(try await setup.store.heldResults().first)
        #expect(held.commits == commits)
        #expect(held.commits.count == 2)
        #expect(held.paths == ["DECISIONS.md", "ISSUES.md"])
        #expect(action.reason.contains("2 commits on croisquessein/S-2"))
    }

    @Test func aHeldReceiptWhoseDiffAlsoTouchesASwiftFileIsParkedNamingThatPath() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-3", files: ["ISSUES.md", "Sources/X.swift"])
        let action = try #require(try await setup.outcomes().act(on: try setup.record("S-3", in: folder)).first)
        #expect(action.outcome == .held)
        #expect(action.step == .parked)
        #expect(action.reason == "held, but croisquessein/S-3 also changes Sources/X.swift, not a tracker file")
        #expect(try await setup.store.heldResults().isEmpty)
    }

    @Test func aHeldReceiptWithAnEmptyDiffIsParkedWithNothingToHold() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-4", files: [])
        let action = try #require(try await setup.outcomes().act(on: try setup.record("S-4", in: folder)).first)
        #expect(action.step == .parked)
        #expect(action.reason == "nothing to hold: croisquessein/S-4 changes no file")
        #expect(try await setup.store.heldResults().isEmpty)
    }

    @Test func theTrackerPatternsAreASetting() async throws {
        let setup = try await Setup.make()
        let backlog = HeldSettings(trackerPatterns: "backlog/*")
        let kept = try await setup.work("S-5", files: ["backlog/S-5.md"])
        #expect(try await setup.outcomes(backlog).act(on: try setup.record("S-5", in: kept)).first?.step == .held)
        let issues = try await setup.work("S-6", files: ["ISSUES.md"])
        let parked = try #require(try await setup.outcomes(backlog).act(on: try setup.record("S-6", in: issues)).first)
        #expect(parked.step == .parked)
        #expect(parked.reason.contains("also changes ISSUES.md"))
        #expect(try await setup.store.heldResults().map(\.item) == ["S-5"])
    }

    @Test func aDiffThatCannotRunParksTheItemWithWhy() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-7", files: ["ISSUES.md"])
        try await setup.repo.git.run(["update-ref", "-d", "refs/remotes/origin/master"], in: folder)
        try await setup.repo.git.run(["remote", "remove", "origin"], in: folder)
        let action = try #require(try await setup.outcomes().act(on: try setup.record("S-7", in: folder)).first)
        #expect(action.step == .parked)
        #expect(action.reason.hasPrefix("could not diff croisquessein/S-7 against origin/master"), "\(action.reason)")
    }

    @Test func aHeldItemsWorktreeSurvivesTheCleanUpAndALandedOnesDoesNot() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-8", files: ["ISSUES.md"])
        try await setup.outcomes().act(on: try setup.record("S-8", in: folder))
        #expect(try await setup.store.isConfirmedLanded(item: "S-8") == false)
        let removal = try await setup.manager.removeIfLanded(
            "S-8", in: setup.repo.clone, landed: try await setup.store.isConfirmedLanded(item: "S-8"))
        #expect(removal == .notLanded)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        #expect(try await setup.store.liveWorktree(item: "S-8", repository: setup.repo.clone.path) != nil)
        // Once closed, the same clean-up removes it.
        try await setup.store.recordOutcomes([OutcomeAction(
            item: "S-8", outcome: .landed, step: .closed, reason: "landed", at: setup.clock.now)])
        #expect(try await setup.store.isConfirmedLanded(item: "S-8"))
        #expect(try await setup.manager.removeIfLanded(
            "S-8", in: setup.repo.clone, landed: try await setup.store.isConfirmedLanded(item: "S-8")) == .removed)
    }

    @Test func aLaterHeldResultForTheItemReplacesTheEarlierOne() async throws {
        let setup = try await Setup.make()
        let folder = try await setup.work("S-9", files: ["ISSUES.md"])
        try await setup.outcomes().act(on: try setup.record("S-9", in: folder))
        try setup.repo.write("SLICES.md", "Struck.\n", in: folder)
        try await setup.repo.git.run(["add", "SLICES.md"], in: folder)
        try await setup.repo.git.run(["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", "Strike"], in: folder)
        try await setup.outcomes().act(on: try setup.record("S-9", in: folder))
        let held = try await setup.store.heldResults()
        #expect(held.count == 1)
        #expect(held.first?.paths == ["ISSUES.md", "SLICES.md"])
        #expect(held.first?.commits.count == 2)
    }

    // MARK: Scenario

    @Test func theHeldScenarioShowsOneHeldResultAndOneParkedWithItsPath() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/held.json"))
        let outcomes = try #require(export.outcomes)
        #expect(outcomes.map(\.item) == ["S-921", "S-922"])
        #expect(outcomes.map(\.outcome) == ["held", "held"])
        #expect(outcomes.map(\.next) == ["held", "parked"])
        #expect(outcomes[0].reason.contains("only tracker files change (ISSUES.md)"))
        #expect(outcomes[1].reason == "held, but croisquessein/S-922 also changes Sources/X.swift, not a tracker file")
        #expect(outcomes.allSatisfy { $0.receipt == "held.md" })
    }
}
