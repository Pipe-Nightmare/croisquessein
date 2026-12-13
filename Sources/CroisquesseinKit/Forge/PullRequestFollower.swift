import Foundation

/// Identifies the precise pull request and checkout from which its landing is confirmed.
public struct PullRequestFollow: Codable, Equatable, Sendable {
    public let number: Int
    public let worktree: String
    public var nextPollAt: Date
    public var status: PullRequestStatus?
    /// Keep the request for human attention through temporary command failures.
    public var needsAutoMerge: Bool
    // Optional so pending requests saved before branch updates can still be followed.
    var updateAttempts: Int?

    public var updatesAttempted: Int { updateAttempts ?? 0 }

    public init(number: Int, worktree: String, nextPollAt: Date) {
        self.number = number
        self.worktree = worktree
        self.nextPollAt = nextPollAt
        needsAutoMerge = false
    }

    /// Accepts the receipt's explicit PR number (including the number part of a forge PR link).
    /// Unrelated numbers, dates and malformed references do not identify a pull request.
    static func number(in text: String) -> Int? {
        let match = text.firstMatch(of: /(?i)(?:^|\b(?:pull request|PR)[ \t]+|\/pull\/)[ \t]*#?([0-9]+)\b/)
        guard let digits = match?.1, let number = Int(digits), number > 0 else { return nil }
        return number
    }
}

/// Follows the forge and confirms landings on the remote, without running a worker session.
public struct PullRequestFollower: Sendable {
    public static let pollInterval: Duration = .seconds(180)

    let store: Store
    let git: Git
    let clock: any CroisquesseinClock
    let adapter: any PullRequestAdapter
    private let updater: (any BranchUpdater)?
    private let updateLimit: Int
    private let decisionLog: DecisionLog?

    public init(
        store: Store, git: Git, clock: any CroisquesseinClock, adapter: any PullRequestAdapter,
        updater: (any BranchUpdater)? = nil, updateLimit: Int = OutcomeSettings.defaultPullRequestUpdateLimit,
        decisionLog: DecisionLog? = nil
    ) {
        self.store = store
        self.git = git
        self.clock = clock
        self.adapter = adapter
        self.updater = updater
        self.updateLimit = max(0, updateLimit)
        self.decisionLog = decisionLog
    }

    /// The next due check on the injected clock, if there is a pull request to follow.
    public func nextPoll(includeRequestsNeedingAutoMerge: Bool = true) async throws -> Date? {
        try await store.pendingPullRequests().compactMap { action in
            guard let follow = action.pullRequest, includeRequestsNeedingAutoMerge || !follow.needsAutoMerge else {
                return nil
            }
            return follow.nextPollAt
        }.min()
    }

    /// Poll due requests. The conditional write keeps competing readers from duplicating a result or repair.
    @discardableResult
    public func pollDue() async throws -> [OutcomeAction] {
        let now = clock.now
        let due = try await store.pendingPullRequests().filter { ($0.pullRequest?.nextPollAt ?? .distantFuture) <= now }
        var updates: [OutcomeAction] = []
        for action in due {
            try Task.checkCancellation()
            updates += try await poll(action)
        }
        return updates
    }

    /// Poll one pending pull request action. The conditional write keeps competing readers from
    /// duplicating a result or repair.
    @discardableResult
    public func poll(_ action: OutcomeAction) async throws -> [OutcomeAction] {
        guard let follow = action.pullRequest else { return [] }
        return try await poll(action, follow: follow)
    }

    private func poll(_ previous: OutcomeAction, follow initial: PullRequestFollow) async throws -> [OutcomeAction] {
        var follow = initial
        var action = previous
        let label = "pull request #\(follow.number)"
        let worktree = URL(fileURLWithPath: follow.worktree, isDirectory: true)
        switch await adapter.read(number: follow.number, worktree: worktree) {
        case .failure(let problem):
            let failure = CommandFailure(at: clock.now, problem: problem)
            action.reason = follow.needsAutoMerge
                ? "\(label) needs auto-merge; status command \(failure)"
                : "\(label) status command \(failure)"
        case .success(let status):
            follow.status = status
            follow.needsAutoMerge = status.state == .open && !status.autoMerge
            switch status.state {
            case .merged:
                switch await confirmed(status.mergeCommit, in: worktree) {
                case .success(true):
                    action.step = .closed
                    action.reason = "\(label) merged and its merge commit is on origin/master"
                    if let wait = status.firstRequiredRunnerWait {
                        action.runnerWaitSeconds = wait
                        action.reason += "; runner wait \(wait.formatted(.number.locale(Locale(identifier: "en_US_POSIX")))) s"
                    }
                case .success(false):
                    action.reason = "\(label) merged on the forge; merge commit is not yet on origin/master"
                case .failure(let problem):
                    action.reason = "\(label) merged on the forge; could not confirm: \(CommandFailure(at: clock.now, problem: problem).description)"
                }
            case .closed:
                action.step = .failedLanding
                action.reason = "\(label) closed without merging"
            case .open:
                let checks = Self.latestChecks(status.checks)
                let failed = checks.filter { $0.state == .failed }
                if let first = failed.first {
                    let names = failed.map(\.name)
                    let blocker = names.joined(separator: ", ")
                    action = try await repair(
                        action, follow: follow, blocker: blocker, log: first.logURL ?? "", failingTests: names,
                        reason: "\(label) check failed (\(blocker))")
                    return try await store.recordOutcomes([action], replacing: [previous])
                } else if let updater, let stall = Self.stall(status, checks: checks) {
                    return try await refresh(previous, follow: follow, stall: stall, with: updater, in: worktree)
                } else {
                    action.reason = status.autoMerge
                        ? "\(label) open (\(status.mergeState.rawValue)); auto-merge set"
                        : "\(label) open; auto-merge is not set"
                }
            }
        }
        return try await store.recordOutcomes([rescheduled(action, follow: follow)], replacing: [previous])
    }

    private static func latestChecks(_ checks: [PullRequestStatus.Check]) -> [PullRequestStatus.Check] {
        var latest: [String: Int] = [:]
        for (index, check) in checks.enumerated() {
            if let old = latest[check.name],
               (checks[old].queuedAt ?? .distantPast) > (check.queuedAt ?? .distantPast) {
                continue
            }
            latest[check.name] = index
        }
        return latest.values.sorted().map { checks[$0] }
    }

    private static func stall(_ status: PullRequestStatus, checks: [PullRequestStatus.Check]) -> String? {
        if checks.contains(where: { $0.state == .cancelled }) { return "check cancelled" }
        if status.mergeState == .behind { return "branch behind" }
        return nil
    }

    private func refresh(
        _ previous: OutcomeAction, follow initial: PullRequestFollow, stall: String,
        with updater: any BranchUpdater, in worktree: URL
    ) async throws -> [OutcomeAction] {
        let label = "pull request #\(initial.number)"
        let reason = "\(label) \(stall)"
        guard initial.updatesAttempted < updateLimit else {
            let blocker = "update limit (\(updateLimit)) reached: \(stall)"
            let action = try await repair(previous, follow: initial, blocker: blocker, reason: "\(reason); \(blocker)")
            return try await store.recordOutcomes([action], replacing: [previous])
        }

        try Task.checkCancellation()
        var follow = initial
        follow.updateAttempts = initial.updatesAttempted + 1
        var action = previous
        let attempt = "update \(follow.updatesAttempted) of \(updateLimit)"
        action.reason = "\(reason); \(attempt) reserved"
        // Claim this attempt before calling the forge. A concurrent poll of the same row
        // cannot claim it, and a restart keeps the attempt if the command's result is unknown.
        guard let reserved = try await store.recordOutcomes(
            [rescheduled(action, follow: follow)], replacing: [previous]).first else { return [] }
        if let decisionLog {
            try await decisionLog.record(Decision(
                at: reserved.at, run: decisionLog.run, item: previous.item, repository: previous.repository ?? "",
                kind: .outcome, account: nil, reason: "\(reason); requesting \(attempt) through the forge"))
        }
        switch await updater.update(number: follow.number, worktree: worktree) {
        case .success:
            action.reason = "\(reason); forge accepted \(attempt)"
            action = rescheduled(action, follow: follow)
        case .failure(let problem):
            let failure = CommandFailure(at: clock.now, problem: problem).description
            action = try await repair(
                action, follow: follow, blocker: failure, reason: "\(reason); forge refused \(attempt): \(failure)")
        }
        return try await store.recordOutcomes([action], replacing: [reserved])
    }

    private func repair(
        _ previous: OutcomeAction, follow initial: PullRequestFollow, blocker: String, log: String = "",
        failingTests: [String]? = nil, reason: String
    ) async throws -> OutcomeAction {
        let count = try await store.repairItems(item: previous.item).count + 1
        let repair = RepairItem(
            id: "repair-\(previous.item)-\(count)", item: previous.item, branch: previous.branch ?? "",
            blocker: blocker, log: log, failingTests: failingTests, createdAt: clock.now)
        var action = previous
        action.step = .repair
        action.repair = repair
        action.reason = "\(reason); repair item \(repair.id)"
        var follow = initial
        follow.needsAutoMerge = false
        return rescheduled(action, follow: follow)
    }

    private func rescheduled(_ previous: OutcomeAction, follow initial: PullRequestFollow) -> OutcomeAction {
        var action = previous
        var follow = initial
        action.at = clock.now
        follow.nextPollAt = action.at.addingTimeInterval(Self.pollInterval.timeInterval)
        action.pullRequest = follow
        return action
    }

    private func confirmed(_ oid: String?, in worktree: URL) async -> Result<Bool, CommandFailure.Problem> {
        guard let oid, [40, 64].contains(oid.utf8.count),
              oid.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            return .failure(.unreadable("forge did not report a full merge commit ID"))
        }
        do {
            // Fetch the exact ref. If origin/master disappeared this must fail, even if a
            // former remote tip is still cached locally.
            try await git.run(["fetch", "--quiet", "origin", "+refs/heads/master:refs/remotes/origin/master"], in: worktree)
            guard try await git.commit(oid, in: worktree) != nil else { return .success(false) }
            try await git.run(["merge-base", "--is-ancestor", oid, LandingCheck.target], in: worktree)
            return .success(true)
        } catch GitError.failed(_, "exit status 1", let stderr) where stderr.isEmpty {
            return .success(false)
        } catch {
            return .failure(.unreadable(String(describing: error)))
        }
    }
}

extension Store {
    /// Follow only the latest row for an item. Older pending rows are its history.
    func pendingPullRequests() throws -> [OutcomeAction] {
        try open().query(
            """
            SELECT pending.record FROM outcomes pending
            WHERE pending.step = 'awaiting merge'
              AND pending.id = (SELECT MAX(latest.id) FROM outcomes latest WHERE latest.item = pending.item)
            ORDER BY pending.id
            """
        ).compactMap { row in
            guard case .text(let text) = row.first else { return nil }
            return try OutcomeAction.decoded(text)
        }
    }

    /// The most recent measured runner wait for an item's confirmed pull request landing.
    public func runnerWait(item: String, repository: String) throws -> TimeInterval? {
        let rows = try open().query(
            """
            SELECT CAST(json_extract(record, '$.runnerWaitSeconds') AS TEXT) FROM outcomes
            WHERE item = ? AND json_extract(record, '$.repository') = ?
              AND step = 'closed' AND json_extract(record, '$.runnerWaitSeconds') IS NOT NULL
            ORDER BY id DESC LIMIT 1
            """, [.text(item), .text(repository)])
        guard case .text(let wait) = rows.first?.first else { return nil }
        return TimeInterval(wait)
    }
}
