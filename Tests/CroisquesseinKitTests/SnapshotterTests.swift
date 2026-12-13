import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

/// A repository with one item's worktree, a manager and a snapshotter on one `ManualClock`.
private struct Setup {
    let repo: TempRepo
    let clock: ManualClock
    let manager: WorktreeManager
    let snapshotter: Snapshotter
    let record: WorktreeRecord
    var folder: URL { URL(fileURLWithPath: record.path, isDirectory: true) }

    static func make(item: String = "S-20") async throws -> Setup {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let manager = WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
        let record = try await manager.worktree(for: item, in: repo.clone)
        return Setup(
            repo: repo, clock: clock, manager: manager, snapshotter: Snapshotter(git: repo.git, clock: clock),
            record: record)
    }

    func write(_ file: String, _ contents: String) throws {
        let url = folder.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
    }

    func git(_ arguments: [String]) async throws -> [String] {
        try await repo.git.run(arguments, in: folder)
    }

    /// The files a commit's tree holds, sorted.
    func files(_ commit: String) async throws -> [String] {
        try await git(["ls-tree", "-r", "--name-only", commit]).sorted()
    }

    func show(_ commit: String, _ file: String) async throws -> String {
        try await git(["show", "\(commit):\(file)"]).joined(separator: "\n")
    }

    func snapshotRef() async throws -> String? {
        try await snapshotter.latest(record.item, in: repo.clone)
    }
}

/// Hands each watched snapshot result to the test, in order.
private final class Results: @unchecked Sendable {
    let stream: AsyncStream<Result<SnapshotResult, any Error>>
    let continuation: AsyncStream<Result<SnapshotResult, any Error>>.Continuation
    init() {
        (stream, continuation) = AsyncStream.makeStream(of: Result<SnapshotResult, any Error>.self)
    }
}

@Suite struct SnapshotterTests {
    @Test func editsFollowedByThreeMinutesAddOneSnapshotHoldingThemAndNoEditsAddNone() async throws {
        let setup = try await Setup.make()
        let results = Results()
        let watcher = Task {
            await setup.snapshotter.watch(setup.record.item, worktree: setup.folder, every: .seconds(180)) {
                results.continuation.yield($0)
            }
        }
        defer { watcher.cancel() }
        var next = results.stream.makeAsyncIterator()
        await setup.clock.waitForSleepers(1)
        try setup.write("NOTES.md", "First pass.\n")
        try setup.write("README.md", "# Changed\n")
        setup.clock.advance(by: .seconds(179))
        #expect(try await setup.snapshotRef() == nil)
        setup.clock.advance(by: .seconds(1))
        guard case .taken(let commit, _) = try #require(await next.next()).get() else {
            Issue.record("three minutes of edits added no snapshot")
            return
        }
        #expect(try await setup.snapshotRef() == commit)
        #expect(try await setup.files(commit) == ["NOTES.md", "README.md"])
        #expect(try await setup.show(commit, "README.md") == "# Changed")
        await setup.clock.waitForSleepers(1)
        setup.clock.advance(by: .seconds(180))
        #expect(try #require(await next.next()).get() == .unchanged)
        #expect(try await setup.snapshotRef() == commit)
        #expect(try await setup.git(["log", "--format=%H", Snapshotter.ref(for: "S-20"), "-1"]) == [commit])
    }

    @Test func aNewWorktreeWithNoEditsTakesNoSnapshot() async throws {
        let setup = try await Setup.make()
        #expect(try await setup.snapshotter.snapshot("S-20", worktree: setup.folder, reason: .interval) == .unchanged)
        #expect(try await setup.snapshotRef() == nil)
    }

    @Test func theBranchTheRealIndexAndTheAgentsStagedChangesAreUntouched() async throws {
        let setup = try await Setup.make()
        // The agent has committed once, staged one change and left another unstaged.
        let agentCommit = try await setup.repo.commit("AGENT.md", "agent\n", message: "Agent's commit", in: setup.folder)
        try setup.write("STAGED.md", "staged\n")
        _ = try await setup.git(["add", "STAGED.md"])
        try setup.write("README.md", "# Unstaged\n")
        let index = URL(fileURLWithPath: try #require(
            try await setup.git(["rev-parse", "--path-format=absolute", "--git-path", "index"]).first))
        let indexBytes = try Data(contentsOf: index)
        let staged = try await setup.git(["diff", "--cached", "--name-status"])
        let status = try await setup.git(["status", "--porcelain=v1", "--untracked-files=all"])
        let tip = try await setup.repo.git.commit("refs/heads/croisquessein/S-20", in: setup.repo.clone)
        guard case .taken(let commit, let parent) = try await setup.snapshotter.snapshot(
            "S-20", worktree: setup.folder, reason: .interval)
        else {
            Issue.record("no snapshot was taken")
            return
        }
        #expect(parent == agentCommit)
        #expect(try await setup.show(commit, "README.md") == "# Unstaged")
        #expect(try await setup.files(commit) == ["AGENT.md", "README.md", "STAGED.md"])
        #expect(try Data(contentsOf: index) == indexBytes)
        #expect(try await setup.git(["diff", "--cached", "--name-status"]) == staged)
        #expect(try await setup.git(["status", "--porcelain=v1", "--untracked-files=all"]) == status)
        #expect(try await setup.repo.git.commit("refs/heads/croisquessein/S-20", in: setup.repo.clone) == tip)
        #expect(try await setup.repo.head(of: setup.folder) == agentCommit)
        #expect(try await setup.git(["branch", "--show-current"]) == ["croisquessein/S-20"])
    }

    @Test func theCLIsExitAddsASnapshotWithUntrackedFilesAndWithoutIgnoredOnes() async throws {
        let setup = try await Setup.make()
        try setup.write(".gitignore", "build/\n")
        try setup.write("NEW.md", "untracked\n")
        try setup.write("build/out.log", "ignored\n")
        let home = setup.repo.folder.appendingPathComponent("home", isDirectory: true)
        let adapter = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: setup.clock,
            environment: [
                "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
                "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/claude-complete.jsonl").path,
            ], policy: .fixture(.claudeCode))
        let launched = try adapter.launch(SessionRequest(item: "S-20", prompt: "Do the slice.", worktree: setup.folder))
        let reasons = Results()
        let session = setup.snapshotter.snapshotting(launched, worktree: setup.folder, every: .seconds(180)) { reason, result in
            if reason == .exit { reasons.continuation.yield(result) }
        }
        #expect(session.processGroup == launched.processGroup)
        let events = await session.allEvents()
        guard case .exit = events.last else {
            Issue.record("the session's events did not end with its exit")
            return
        }
        #expect(events.filter { if case .exit = $0 { true } else { false } }.count == 1)
        var next = reasons.stream.makeAsyncIterator()
        guard case .taken(let commit, _) = try #require(await next.next()).get() else {
            Issue.record("the exit added no snapshot")
            return
        }
        // Taken before the exit was passed on, so it is on the ref once the events have ended.
        #expect(try await setup.snapshotRef() == commit)
        #expect(try await setup.files(commit) == [".gitignore", "NEW.md", "README.md"])
    }

    @Test func eachSnapshotsParentIsThePreviousSnapshot() async throws {
        let setup = try await Setup.make()
        let head = try await setup.repo.head(of: setup.folder)
        var commits: [String] = []
        for pass in 1...3 {
            try setup.write("NOTES.md", String(repeating: "pass\n", count: pass))
            setup.clock.advance(by: .seconds(180))
            guard case .taken(let commit, let parent) = try await setup.snapshotter.snapshot(
                "S-20", worktree: setup.folder, reason: .interval)
            else {
                Issue.record("pass \(pass) added no snapshot")
                return
            }
            #expect(parent == (commits.last ?? head))
            #expect(try await setup.git(["rev-parse", "\(commit)^"]) == [commits.last ?? head])
            commits.append(commit)
        }
        let log = try await setup.git(["log", "--format=%H %s", Snapshotter.ref(for: "S-20")])
        #expect(Array(log.prefix(3)) == commits.reversed().map { "\($0) Snapshot of S-20 (interval)" })
    }

    @Test func pushingTheBranchToTheOriginSendsNoSnapshotRef() async throws {
        let setup = try await Setup.make()
        try setup.write("NOTES.md", "work\n")
        _ = try await setup.snapshotter.snapshot("S-20", worktree: setup.folder, reason: .exit)
        _ = try await setup.repo.commit("NOTES.md", "work\n", message: "Agent's commit", in: setup.folder)
        _ = try await setup.git(["push", "--quiet", "origin", "croisquessein/S-20"])
        _ = try await setup.git(["push", "--quiet", "--all", "origin"])
        _ = try await setup.git(["push", "--quiet", "--tags", "origin"])
        let remote = try await setup.repo.git.run(["for-each-ref", "--format=%(refname)"], in: setup.repo.origin)
        #expect(remote.contains("refs/heads/croisquessein/S-20"))
        #expect(!remote.contains { $0.hasPrefix("refs/croisquessein/") })
        #expect(try await setup.snapshotRef() != nil)
    }

    @Test func anAbandonedDirtyWorktreeIsSnapshottedThenRemovedWithItsRefAndBranchKept() async throws {
        let setup = try await Setup.make()
        try setup.write("WIP.md", "unfinished\n")
        try setup.write("README.md", "# Half done\n")
        let lastSession = setup.clock.now
        let after = WorktreeSettings().abandonAfter
        setup.clock.advance(by: .seconds(after.timeInterval - 1))
        #expect(try await setup.manager.removeIfAbandoned(
            "S-20", in: setup.repo.clone, lastSession: lastSession, after: after, snapshotter: setup.snapshotter)
            == .notAbandoned)
        #expect(FileManager.default.fileExists(atPath: setup.record.path))
        #expect(try await setup.snapshotRef() == nil)
        setup.clock.advance(by: .seconds(1))
        #expect(try await setup.manager.removeIfAbandoned(
            "S-20", in: setup.repo.clone, lastSession: lastSession, after: after, snapshotter: setup.snapshotter)
            == .removed)
        #expect(!FileManager.default.fileExists(atPath: setup.record.path))
        let snapshot = try #require(try await setup.snapshotRef())
        #expect(try await setup.repo.git.run(["ls-tree", "-r", "--name-only", snapshot], in: setup.repo.clone).sorted()
            == ["README.md", "WIP.md"])
        #expect(try await setup.repo.git.run(["log", "-1", "--format=%s", snapshot], in: setup.repo.clone)
            == ["Snapshot of S-20 (abandoned)"])
        #expect(try await setup.repo.git.commit("refs/heads/croisquessein/S-20", in: setup.repo.clone) != nil)
        #expect(try await setup.manager.store.liveWorktree(item: "S-20", repository: setup.repo.clone.path) == nil)
    }

    @Test func aWorktreeWithNoSessionIsAbandonedFromWhenItWasMade() async throws {
        let setup = try await Setup.make()
        let after = Duration.seconds(3_600)
        setup.clock.advance(by: .seconds(3_599))
        #expect(try await setup.manager.removeIfAbandoned(
            "S-20", in: setup.repo.clone, lastSession: nil, after: after, snapshotter: setup.snapshotter)
            == .notAbandoned)
        setup.clock.advance(by: .seconds(1))
        #expect(try await setup.manager.removeIfAbandoned(
            "S-20", in: setup.repo.clone, lastSession: nil, after: after, snapshotter: setup.snapshotter) == .removed)
        // Clean, so no snapshot was needed.
        #expect(try await setup.snapshotRef() == nil)
        #expect(try await setup.manager.removeIfAbandoned(
            "S-20", in: setup.repo.clone, lastSession: nil, after: after, snapshotter: setup.snapshotter) == .unknown)
    }

    @Test func anAbandonedWorktreeWhoseFolderIsAlreadyGoneIsUnregisteredByPath() async throws {
        let setup = try await Setup.make()
        let unknown = setup.repo.worktreeRoot.appendingPathComponent("unregistered-with-the-store")
        try await setup.repo.git.run(["worktree", "add", "-b", "unknown", unknown.path, "HEAD"], in: setup.repo.clone)
        try FileManager.default.removeItem(at: unknown)
        try FileManager.default.removeItem(at: setup.folder)
        setup.clock.advance(by: .seconds(60))
        #expect(try await setup.manager.removeIfAbandoned(
            "S-20", in: setup.repo.clone, lastSession: nil, after: .seconds(60), snapshotter: setup.snapshotter)
            == .removed)
        let registrations = try await setup.repo.git.run(["worktree", "list", "--porcelain"], in: setup.repo.clone)
        #expect(registrations.contains { $0.hasSuffix("/unregistered-with-the-store") })
        #expect(!registrations.contains { $0.hasSuffix("/repository-S-20") })
        #expect(try await setup.manager.store.liveWorktree(item: "S-20", repository: setup.repo.clone.path) == nil)
    }

    @Test func anItemIdThatCannotNameARefIsRefused() async throws {
        let setup = try await Setup.make()
        await #expect(throws: WorktreeError.badItem("../S-20")) {
            try await setup.snapshotter.snapshot("../S-20", worktree: setup.folder, reason: .interval)
        }
    }

    @Test func settingsDefaultToThreeMinutesAndSevenDaysAndOlderStoredSettingsReadThem() throws {
        let defaults = WorktreeSettings()
        #expect(defaults.snapshotMinutes == 3 && defaults.snapshotInterval == .seconds(180))
        #expect(defaults.abandonDays == 7 && defaults.abandonAfter == .seconds(7 * 86_400))
        let older = try JSONDecoder().decode(WorktreeSettings.self, from: Data(#"{"root":"~/Trees"}"#.utf8))
        #expect(older == WorktreeSettings(root: "~/Trees"))
        let set = WorktreeSettings(root: "", snapshotMinutes: 5, abandonDays: 14)
        #expect(try JSONDecoder().decode(WorktreeSettings.self, from: JSONEncoder().encode(set)) == set)
        #expect(WorktreeSettings(snapshotMinutes: 0, abandonDays: 0).snapshotInterval == .seconds(60))
        #expect(WorktreeSettings(snapshotMinutes: 0, abandonDays: 0).abandonAfter == .seconds(86_400))
    }

    @Test func theSnapshotScenarioExportsTheSnapshotCommitsAndTheirLog() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/snapshot-edits.json"))
        let snapshots = try #require(export.snapshots)
        #expect(snapshots.map(\.step) == ["advance 120s", "advance 180s", "exit S-900"])
        #expect(snapshots.map(\.reason) == [.interval, .interval, .exit])
        let first = try #require(snapshots[0].commit)
        #expect(snapshots[0].files == [".gitignore", "NOTES.md", "README.md"])
        #expect(snapshots[1].commit == nil && snapshots[1].files.isEmpty)
        let last = try #require(snapshots[2].commit)
        #expect(snapshots[2].parent == first)
        #expect(snapshots[2].files == [".gitignore", "NOTES.md", "README.md", "Sources/greeting.txt"])
        let log = try #require(export.snapshotLogs?["S-900"])
        #expect(Array(log.prefix(2)) == ["\(last) Snapshot of S-900 (exit)", "\(first) Snapshot of S-900 (interval)"])
        // The scratch repository's commits are dated, and the clock is the scenario's, so a rerun matches.
        let again = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/snapshot-edits.json"))
        #expect(again.snapshots == export.snapshots)
    }
}
