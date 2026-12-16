import Foundation

/// One tier-1 item for a worker to land using the repository's own procedure.
public struct HeldLandingItem: Codable, Equatable, Sendable {
    public let id: String
    public let repository: String
    public let branch: String
    public let worktree: String
    public let brief: String
    public let members: [HeldResult]
    public let isCombined: Bool
    public let createdAt: Date

    public let tier: Int
}

/// Combines held tracker changes in each repository at the threshold or at a milestone.
public struct HeldBatch: Sendable {
    public let manager: WorktreeManager
    public let log: DecisionLog

    public init(manager: WorktreeManager, log: DecisionLog) {
        self.manager = manager
        self.log = log
    }

    /// Records fresh landing items and clears members of previously confirmed landings.
    @discardableResult
    public func run(atMilestone: Bool) async throws -> [HeldLandingItem] {
        let key = manager.store.fileURL
        guard await HeldBatchActivity.shared.begin(key) else { return [] }
        do {
            let items = try await advance(atMilestone: atMilestone)
            await HeldBatchActivity.shared.end(key)
            return items
        } catch {
            await HeldBatchActivity.shared.end(key)
            throw error
        }
    }

    private func advance(atMilestone: Bool) async throws -> [HeldLandingItem] {
        let store = manager.store
        let settings = try await store.heldSettings()
        var state = try await store.heldBatchState()
        for item in state.items {
            guard let outcome = try await store.latestOutcome(item: item.id),
                  outcome.step == .closed, outcome.branch == item.branch else { continue }
            try await clear(item)
            state.items.removeAll { $0.id == item.id }
            try await store.saveHeldBatchState(state)
        }

        let unavailable = state.items.flatMap(\.members) + state.skipped
        let held = try await store.heldResults()
        let groups = Dictionary(grouping: held.filter { !unavailable.contains($0) }, by: \.repository)
        let planCount = state.plans.count
        for repository in groups.keys.sorted() {
            let results = groups[repository, default: []]
            guard atMilestone || results.count >= settings.batchSize else { continue }
            guard !state.plans.contains(where: { $0.repository == repository }) else { continue }
            let id = "held-batch-" + UUID().uuidString.lowercased()
            state.plans.append(HeldBatchPlan(id: id, repository: repository, members: results))
        }
        if state.plans.count != planCount {
            try await store.saveHeldBatchState(state)
        }

        var added: [HeldLandingItem] = []
        for plan in state.plans {
            let prepared = try await prepare(plan, prompt: settings.landingPrompt)
            state.items += prepared.items
            state.skipped += prepared.skipped
            state.plans.removeAll { $0.id == plan.id }
            try await store.saveHeldBatchState(state)
            added += prepared.items
        }
        return added
    }

    private func prepare(_ plan: HeldBatchPlan, prompt: String) async throws
        -> (items: [HeldLandingItem], skipped: [HeldResult])
    {
        let repository = URL(fileURLWithPath: plan.repository, isDirectory: true)
        var available: [HeldResult] = []
        var skipped: [HeldResult] = []
        for result in plan.members {
            let ref = "refs/heads/\(result.branch)"
            let branches = try await manager.git.run(["for-each-ref", "--format=%(refname)", ref], in: repository)
            if !branches.contains(ref) {
                try await log.record(Decision(
                    at: manager.clock.now, run: log.run, item: result.item, repository: result.repository,
                    kind: .outcome, account: nil, reason: "held branch \(result.branch) vanished; skipped in \(plan.id)"))
                skipped.append(result)
            } else {
                available.append(result)
            }
        }
        guard !available.isEmpty else { return ([], skipped) }

        let worktree = try await manager.worktree(for: plan.id, in: repository)
        let folder = URL(fileURLWithPath: worktree.path, isDirectory: true)
        let git = manager.git
        try await restorePreparation(worktree, folder: folder)
        var members: [HeldResult] = []
        var conflicts: [HeldLandingItem] = []
        for (index, result) in available.enumerated() {
            do {
                // One sequence per result so abort also rolls back earlier picks from this result.
                try await git.run([
                    "-c", "commit.gpgSign=false", "-c", "rerere.enabled=false",
                    "cherry-pick", "--keep-redundant-commits",
                ] + result.commits, in: folder)
                members.append(result)
            } catch {
                guard try await !git.run(["diff", "--name-only", "--diff-filter=U"], in: folder).isEmpty else { throw error }
                try await git.run(["cherry-pick", "--abort"], in: folder)
                conflicts.append(landingItem(
                    id: "\(plan.id)-conflict-\(index + 1)", repository: plan.repository, branch: result.branch,
                    worktree: result.worktree, members: [result], isCombined: false, prompt: prompt))
            }
        }
        if members.isEmpty {
            let check = await LandingCheck(git: git).check(worktree: folder)
            _ = try await manager.removeIfLanded(plan.id, in: repository, landed: check == .confirmed)
            return (conflicts, skipped)
        }
        let combined = landingItem(
            id: plan.id, repository: plan.repository, branch: worktree.branch, worktree: worktree.path,
            members: members, isCombined: true, prompt: prompt)
        return ([combined] + conflicts, skipped)
    }

    /// A plan is stored before git changes and published only after all picks. Retry an interrupted
    /// plan from the original base, but preserve any unrelated changes in its worktree.
    private func restorePreparation(_ worktree: WorktreeRecord, folder: URL) async throws {
        let git = manager.git
        guard try await git.run(["branch", "--show-current"], in: folder).first == worktree.branch else {
            throw HeldBatchError.changedWorktree(worktree.path)
        }
        let sequencer = try await git.run(
            ["rev-parse", "--path-format=absolute", "--git-path", "sequencer"], in: folder).first
        let picking = try await git.commit("CHERRY_PICK_HEAD", in: folder) != nil
        if picking || sequencer.map({ FileManager.default.fileExists(atPath: $0) }) == true {
            try await git.run(["cherry-pick", "--abort"], in: folder)
        }
        guard try await git.run(["status", "--porcelain=v1", "--untracked-files=all"], in: folder).isEmpty else {
            throw HeldBatchError.changedWorktree(worktree.path)
        }
        if try await git.commit("HEAD", in: folder) != worktree.baseCommit {
            try await git.run(["reset", "--keep", worktree.baseCommit], in: folder)
        }
    }

    private func landingItem(
        id: String, repository: String, branch: String, worktree: String, members: [HeldResult],
        isCombined: Bool, prompt: String
    ) -> HeldLandingItem {
        let template = prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? HeldSettings.defaultLandingPrompt
            : prompt
        let brief = BriefWriter.fill(template, values: [
            "{id}": id, "{repository}": repository, "{branch}": branch, "{tier}": "tier 1",
            "{items}": members.map(\.item).joined(separator: ", "),
        ])
        let namedBranch = template.contains("{branch}") ? brief : "\(brief)\n\nBranch: \(branch)"
        return HeldLandingItem(
            id: id, repository: repository, branch: branch, worktree: worktree, brief: namedBranch,
            members: members, isCombined: isCombined, createdAt: manager.clock.now, tier: 1)
    }

    private func clear(_ item: HeldLandingItem) async throws {
        let store = manager.store
        let repository = URL(fileURLWithPath: item.repository, isDirectory: true)
        for member in item.members where try await store.heldResults().contains(member) {
            if let record = try await store.liveWorktree(item: member.item, repository: item.repository),
               record.path == member.worktree, record.branch == member.branch {
                _ = try await manager.removeIfLanded(member.item, in: repository, landed: true)
            }
            let latest = try await store.latestOutcome(item: member.item)
            if latest?.step != .closed {
                var closed = OutcomeAction(
                    item: member.item, outcome: .landed, step: .closed,
                    reason: "confirmed through held landing item \(item.id)", branch: member.branch, at: manager.clock.now)
                // The held execution's own landing (S-127).
                closed.execution = latest?.execution
                try await store.recordOutcomes([closed])
            }
            try await store.clearHeldBatchMember(member)
        }
        if item.isCombined {
            _ = try await manager.removeIfLanded(item.id, in: repository, landed: true)
        }
    }
}

private enum HeldBatchError: Error {
    case changedWorktree(String)
}

/// Multiple run objects in the service can reach a batch boundary at once.
private actor HeldBatchActivity {
    static let shared = HeldBatchActivity()
    private var active: Set<URL> = []

    func begin(_ key: URL) -> Bool { active.insert(key).inserted }
    func end(_ key: URL) { active.remove(key) }
}

private struct HeldBatchPlan: Codable {
    let id: String
    let repository: String
    let members: [HeldResult]
}

private struct HeldBatchState: Codable {
    static let key = "held.batchState"

    var plans: [HeldBatchPlan] = []
    var items: [HeldLandingItem] = []
    var skipped: [HeldResult] = []
}

extension Store {
    /// The durable internal queue. A landing item stays here until its landing is confirmed.
    public func heldLandingItems() throws -> [HeldLandingItem] {
        try heldBatchState().items
    }

    fileprivate func heldBatchState() throws -> HeldBatchState {
        guard let value = try setting(HeldBatchState.key) else { return HeldBatchState() }
        return try JSONDecoder().decode(HeldBatchState.self, from: Data(value.utf8))
    }

    fileprivate func saveHeldBatchState(_ state: HeldBatchState) throws {
        let data = try JSONEncoder().encode(state)
        try setSetting(String(decoding: data, as: UTF8.self), for: HeldBatchState.key)
    }

    fileprivate func clearHeldBatchMember(_ member: HeldResult) throws {
        guard try heldResults().contains(member) else { return }
        try open().query(
            "DELETE FROM held_results WHERE repository = ? AND item = ?",
            [.text(member.repository), .text(member.item)])
    }
}
