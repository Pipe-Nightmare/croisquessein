import Foundation

public enum HeldBatchScenario {
    public enum Kind: String, Codable, Sendable {
        case clean
        case conflict
    }

    public struct Result: Codable, Equatable, Sendable {
        public let kind: Kind
        public let originMasterBefore: String
        public let originMasterAfterPreparing: String
        public let batchBase: String
        public let combinedCommits: [String]
        public let landingItems: [HeldLandingItem]
        public let confirmed: Bool
        public let remainingHeld: [String]
        public let removedWorktrees: [String]
    }

    static func run(_ kind: Kind, in folder: URL, clock: ScenarioClock) async throws -> Result {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let repository = try await ScratchRepository.make(in: folder, clock: clock)
        let manager = repository.manager
        let store = manager.store
        let git = repository.git
        let run = RunFolder(root: folder, startedAt: clock.now)
        let batch = HeldBatch(manager: manager, log: DecisionLog(store: store, runFolder: run))
        let outcomes = Outcomes(store: store, git: git, clock: clock, settings: OutcomeSettings())
        var checkedOut: [WorktreeRecord] = []
        let files = ["ISSUES.md", kind == .conflict ? "ISSUES.md" : "DECISIONS.md", "ROADMAP.md"]
        for (index, file) in files.enumerated() {
            let item = "S-\(index + 1)"
            let worktree = try await manager.worktree(for: item, in: repository.clone)
            checkedOut.append(worktree)
            let checkout = URL(fileURLWithPath: worktree.path, isDirectory: true)
            try Data("\(item) updated \(file).\n".utf8).write(to: checkout.appendingPathComponent(file))
            try await git.run(["add", file], in: checkout)
            try await git.run(["commit", "--quiet", "--no-gpg-sign", "-m", "\(item) updates \(file)"], in: checkout)
            _ = try await outcomes.act(on: SessionRecord(
                item: item, account: .codex, startedAt: clock.now, endedAt: clock.now, exit: .completed,
                receipt: "Outcome: held", worktree: worktree.path))
        }
        let before = try await git.run(["ls-remote", "origin", "refs/heads/master"], in: repository.clone)
            .first?.split(separator: "\t").first.map(String.init) ?? ""
        try await batch.run(atMilestone: false)
        let items = try await store.heldLandingItems()
        guard let combined = items.first(where: \.isCombined),
              let record = try await store.liveWorktree(item: combined.id, repository: repository.clone.path) else {
            throw ScenarioError.unreadable(path: folder.path, reason: "no combined held landing was queued")
        }
        let checkout = URL(fileURLWithPath: combined.worktree, isDirectory: true)
        let commits = try await git.run(["log", "--reverse", "--format=%H %s", "\(record.baseCommit)..HEAD"], in: checkout)
        let after = try await git.run(["ls-remote", "origin", "refs/heads/master"], in: repository.clone)
            .first?.split(separator: "\t").first.map(String.init) ?? ""

        // A fixture worker stands in for the repository's landing procedure on this bare local origin.
        try await git.run(["push", "--quiet", "origin", "HEAD:master"], in: checkout)
        let confirmed = try await outcomes.act(on: SessionRecord(
            item: combined.id, account: .codex, startedAt: clock.now, endedAt: clock.now, exit: .completed,
            receipt: "Outcome: landed", worktree: checkout.path)).first?.step == .closed
        try await batch.run(atMilestone: false)
        return Result(
            kind: kind, originMasterBefore: before, originMasterAfterPreparing: after, batchBase: record.baseCommit,
            combinedCommits: commits, landingItems: items, confirmed: confirmed,
            remainingHeld: try await store.heldResults().map(\.item),
            removedWorktrees: checkedOut.filter { !FileManager.default.fileExists(atPath: $0.path) }.map(\.item))
    }
}
