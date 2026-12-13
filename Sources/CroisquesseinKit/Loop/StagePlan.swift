import Foundation

/// Only a repository adapter can opt in. The queue and the worker's own text
/// supply neither proof nor a command. The adapter validates the skill's scoped
/// checks, demonstration, coverage and reconciliation against this exact candidate.
struct StagePlan: Sendable {
    enum Stage: String { case implement, finish }

    enum Transition: String {
        case ready = "ready-for-verification"

        init?(_ receipt: String?) {
            guard let receipt else { return nil }
            self.init(rawValue: receipt.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    struct Candidate: Equatable, Sendable {
        let worktree: WorktreeRecord
        let commit, tree: String
    }

    struct Authorization: Sendable {
        let gate: DirectGate
        let push: @Sendable () async throws -> Void
    }

    let heavy, predictable, mechanical: Bool
    let authorize: @Sendable (Candidate) async throws -> Authorization?

    func allows(_ item: QueueItem, repair: Bool, worker: WorkerLaunch) -> Bool {
        heavy && predictable && mechanical && !repair && worker.inputs.choice.canSplit
            && !worker.lockedDefault && item.landing == LandingCheck.target
            && item.itemClass == .slice && item.skill == "do-slice" && item.placement == nil
            && item.waitsOnDecisions.isEmpty && item.waitsOnItems.isEmpty
            && item.routingWarnings.isEmpty && item.workerTier != .fast
            && CollisionTest.hasPaths(item) && item.ownedPaths.contains(where: Self.code)
    }

    static func code(_ path: String) -> Bool {
        !path.hasPrefix("docs/") && !["md", "txt"].contains((path as NSString).pathExtension.lowercased())
    }
}

/// Finishing requires an adapter that can restrict the session to the supplied
/// operation. Ordinary write-capable CLI launches never qualify.
protocol FinishAdapter: AgentAdapter {
    func launchFinish(_ request: SessionRequest, delivery: StageDelivery) throws -> AgentSession
}

/// At most one attempt, even if an adapter asks twice. Check the remote even
/// when the transport reports rejection, since the push may have reached it.
actor StageDelivery {
    nonisolated let commit: String
    private let operation: @Sendable () async throws -> LandingCheckResult
    private(set) var result: LandingCheckResult?
    private var started = false

    init(commit: String = "HEAD", _ operation: @escaping @Sendable () async throws -> LandingCheckResult) {
        self.commit = commit
        self.operation = operation
    }

    func deliver() async throws -> LandingCheckResult {
        guard !started else { throw BriefRefusal.changedScope }
        started = true
        let check = try await operation()
        result = check
        return check
    }
}

extension Dispatcher {
    func stages(
        for item: QueueItem, adapter: any AgentAdapter, repair: Bool
    ) async throws -> StagePlan? {
        guard let plan = stagePlan?(item), adapter is any FinishAdapter, workSource != nil,
              try await !store.mergeQueueSettings().rows.contains(where: { $0.repository == item.repository }),
              try await !store.lockedDefault(repository: item.repository, item: item.id) else { return nil }
        let worker = WorkerLaunch(
            provider: adapter.provider, version: adapter.cliVersion, policy: try await store.workerSettings()[adapter.provider].policy,
            item: item, locked: false, fresh: true, at: clock.now, finishing: true)
        return plan.allows(item, repair: repair, worker: worker) ? plan : nil
    }

    /// Re-read authorization at each boundary. In particular an old pass or
    /// worker receipt cannot substitute for a current, clean checkout.
    func authorize(
        _ item: QueueItem, lease: ItemLease, policy: WorkerPolicy, adapter: any AgentAdapter,
        candidate: StagePlan.Candidate, snapshot: String,
        stop: RunSessionStops?
    ) async throws -> StagePlan.Authorization {
        let folder = URL(fileURLWithPath: candidate.worktree.path, isDirectory: true)
        let git = worktrees.git
        let base = candidate.worktree.baseCommit
        let queue = await workSource?.refresh()
        let usage = await ledger.state.account(adapter.provider) ?? AccountUsage(provider: adapter.provider)
        guard try await store.assessSize(of: item, usage: usage, at: clock.now).fits,
              let current = queue?.items.first(where: { $0.id == item.id && $0.repository == item.repository }),
              queue?.queueRead.failure == nil, queue?.order?.eligible.contains(item.id) == true,
              Tiers.judged(current) == item,
              let checkout = checkout(item.repository), checkout.path == candidate.worktree.repository,
              let live = try await store.liveWorktree(item: item.id, repository: checkout.path),
              live.path == candidate.worktree.path, live.branch == candidate.worktree.branch, live.baseCommit == base,
              try await store.liveLease(item: item.id, repository: item.repository) == lease,
              try await !store.itemOverride(item: item.id, repository: item.repository).parked,
              try await store.otherOwners(of: item, queue: queue).isEmpty,
              try await store.workerSettings()[adapter.provider].policy == policy,
              allowsTier(adapter.provider, AccountChooser.tier(item.tier)),
              await ledger.accountEligibility(for: adapter.provider).refusals.isEmpty,
              let plan = try await stages(for: item, adapter: adapter, repair: false),
              let authorization = try await plan.authorize(candidate),
              authorization.gate.key.repository == item.repository,
              authorization.gate.key.tree == candidate.tree else { throw BriefRefusal.changedScope }

        try await git.run(["fetch", "--quiet", "origin"], in: folder)
        let common = try await git.run(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: checkout)
        let state = try await git.run(
            ["rev-parse", "--show-toplevel", "--path-format=absolute", "--git-common-dir",
             "HEAD", "HEAD^{tree}", "refs/remotes/origin/master", "--abbrev-ref", "HEAD"], in: folder)
        guard state.count == 6,
              URL(fileURLWithPath: state[0]).resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path,
              common == [state[1]], state[2] == candidate.commit, state[3] == candidate.tree,
              state[4] == base, state[5] == candidate.worktree.branch,
              try await git.run(["rev-parse", Snapshotter.ref(for: item.id),
                                 "\(snapshot)^{tree}"], in: folder) == [snapshot, candidate.tree],
              try await git.run(["status", "--porcelain", "--untracked-files=all"], in: folder).isEmpty,
              try await git.run(["merge-base", base, candidate.commit], in: folder) == [base] else {
            throw BriefRefusal.changedCheckout
        }
        let changed = try await git.run(["diff", "--no-renames", "--name-only", base, candidate.commit], in: folder)
        guard changed.contains(where: StagePlan.code), Set(changed).isSubset(of: item.ownedPaths),
              await stop?.requested != true, !Task.isCancelled else { throw BriefRefusal.changedScope }
        return authorization
    }
}
