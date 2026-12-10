import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A manager over `repo`, with a store in the repo's own temporary folder.
private func manager(_ repo: TempRepo, clock: ManualClock = ManualClock()) throws -> WorktreeManager {
    let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
    return WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
}

private func branchExists(_ branch: String, in repo: TempRepo) async throws -> Bool {
    try await repo.git.commit("refs/heads/\(branch)", in: repo.clone) != nil
}

@Suite struct WorktreeManagerTests {
    @Test func creatingFromOriginMasterGivesABranchAtTheRemotesTipRecordedWithItsBase() async throws {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let worktrees = try manager(repo, clock: clock)
        let tip = try await repo.head(of: repo.clone)
        let record = try await worktrees.worktree(for: "S-19", in: repo.clone)
        #expect(record.branch == "croisquessein/S-19")
        #expect(record.path == repo.worktreeRoot.appendingPathComponent("repository-S-19").path)
        #expect(record.base == "origin/master")
        #expect(record.baseCommit == tip)
        #expect(record.createdAt == clock.now)
        let folder = URL(fileURLWithPath: record.path)
        #expect(try await repo.head(of: folder) == tip)
        #expect(try await repo.git.run(["branch", "--show-current"], in: folder) == ["croisquessein/S-19"])
        #expect(try await worktrees.store.worktrees() == [record])
    }

    @Test func creatingFromABuiltDependencysBranchStartsAtThatBranchsTip() async throws {
        let repo = try await TempRepo.make()
        let worktrees = try manager(repo)
        let dependency = try await worktrees.worktree(for: "S-18", in: repo.clone)
        let built = try await repo.commit("STOP.md", "stop\n", message: "Build S-18", in: URL(fileURLWithPath: dependency.path))
        let record = try await worktrees.worktree(for: "S-22", in: repo.clone, base: .branch(dependency.branch))
        #expect(record.base == "croisquessein/S-18")
        #expect(record.baseCommit == built)
        #expect(try await repo.head(of: URL(fileURLWithPath: record.path)) == built)
    }

    @Test func askingAgainForTheSameItemReusesItsWorktree() async throws {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let worktrees = try manager(repo, clock: clock)
        let first = try await worktrees.worktree(for: "S-19", in: repo.clone)
        try Data("work in progress\n".utf8).write(to: URL(fileURLWithPath: first.path).appendingPathComponent("WIP.md"))
        _ = try await repo.advanceRemote()
        clock.advance(by: .seconds(600))
        let again = try await worktrees.worktree(for: "S-19", in: repo.clone)
        #expect(again == first)
        #expect(FileManager.default.fileExists(atPath: URL(fileURLWithPath: again.path).appendingPathComponent("WIP.md").path))
    }

    @Test func aConfirmedLandedCleanWorktreeIsRemovedAndItsBranchRemains() async throws {
        let repo = try await TempRepo.make()
        let worktrees = try manager(repo)
        let record = try await worktrees.worktree(for: "S-19", in: repo.clone)
        #expect(try await worktrees.removeIfLanded("S-19", in: repo.clone, landed: false) == .notLanded)
        #expect(FileManager.default.fileExists(atPath: record.path))
        #expect(try await worktrees.removeIfLanded("S-19", in: repo.clone, landed: true) == .removed)
        #expect(!FileManager.default.fileExists(atPath: record.path))
        #expect(try await branchExists("croisquessein/S-19", in: repo))
        #expect(try await worktrees.store.liveWorktree(item: "S-19", repository: repo.clone.path) == nil)
        #expect(try await worktrees.store.worktrees().first?.removedAt != nil)
        // Asked for again, the item gets a worktree on its kept branch.
        let again = try await worktrees.worktree(for: "S-19", in: repo.clone)
        #expect(again.branch == "croisquessein/S-19")
        #expect(FileManager.default.fileExists(atPath: again.path))
    }

    @Test func aDirtyWorktreeIsNotRemovedAndTheReasonNamesTheChangedFiles() async throws {
        let repo = try await TempRepo.make()
        let worktrees = try manager(repo)
        let record = try await worktrees.worktree(for: "S-19", in: repo.clone)
        let folder = URL(fileURLWithPath: record.path)
        try Data("# Changed\n".utf8).write(to: folder.appendingPathComponent("README.md"))
        try Data("new\n".utf8).write(to: folder.appendingPathComponent("NEW.md"))
        #expect(try await worktrees.removeIfLanded("S-19", in: repo.clone, landed: true) == .dirty(files: ["README.md", "NEW.md"]))
        #expect(FileManager.default.fileExists(atPath: record.path))
    }

    @Test func aRemoteThatHasMovedIsFetchedBeforeTheWorktreeIsMade() async throws {
        let repo = try await TempRepo.make()
        let worktrees = try manager(repo)
        let stale = try await repo.head(of: repo.clone)
        let moved = try await repo.advanceRemote()
        #expect(moved != stale)
        let record = try await worktrees.worktree(for: "S-19", in: repo.clone)
        #expect(record.baseCommit == moved)
        #expect(try await repo.head(of: URL(fileURLWithPath: record.path)) == moved)
    }

    @Test func anItemIdThatCannotNameABranchIsRefused() async throws {
        let repo = try await TempRepo.make()
        let worktrees = try manager(repo)
        await #expect(throws: WorktreeError.badItem("../S-19")) {
            try await worktrees.worktree(for: "../S-19", in: repo.clone)
        }
    }

    @Test func theRootDefaultsToApplicationSupportAndIsStored() async throws {
        let support = URL(fileURLWithPath: "/tmp/support/Croisquessein", isDirectory: true)
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        #expect(WorktreeSettings().rootFolder(support: support, home: home).path == "/tmp/support/Croisquessein/Worktrees")
        #expect(WorktreeSettings(root: "~/Worktrees").rootFolder(support: support, home: home).path == "/Users/someone/Worktrees")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("croisquessein-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        #expect(try await store.worktreeSettings() == WorktreeSettings())
        try await store.setWorktreeSettings(WorktreeSettings(root: "/Volumes/Work/trees"))
        #expect(try await store.worktreeSettings().root == "/Volumes/Work/trees")
    }

    @Test func theWorktreeScenarioExportsThePathBranchAndBaseThenTheWorktreeGoneAndBranchKept() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/worktree-basic.json"))
        #expect(export.steps.map(\.step) == ["worktree S-900", "advance 600s", "worktree S-900", "landed S-900"])
        let steps = try #require(export.worktrees)
        #expect(steps.count == 3)
        #expect(steps[0].path == "worktrees/repository-S-900")
        #expect(steps[0].branch == "croisquessein/S-900")
        #expect(steps[0].baseCommit?.count == 40)
        #expect(steps[0].worktreeExists && steps[0].branchExists)
        #expect(steps[1].path == steps[0].path && steps[1].baseCommit == steps[0].baseCommit)
        #expect(steps[2].removal == "removed")
        #expect(!steps[2].worktreeExists)
        #expect(steps[2].branchExists)
        #expect(export.sessions.isEmpty)
    }
}
