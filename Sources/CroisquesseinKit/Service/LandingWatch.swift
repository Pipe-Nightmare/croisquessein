import Foundation

/// Follows pull requests (S-67, S-68) and Lockkeeper merge queues (S-94) on a timer in the
/// background agent, whether or not a run is going (S-92).
///
/// `LandingWatch` is the sole caller of `PullRequestFollower` and `Outcomes.followQueue()` inside
/// the running agent, so an active run and the background timer never act on one landing twice.
/// When nothing is waiting it holds no timer on the clock and runs no commands. Each pending pull
/// request and the merge queue run in their own tasks, so one slow or failing command never blocks
/// the other checks. Any item whose check confirms a landing also sweeps its worktree (S-85).
public actor LandingWatch {
    /// How often Lockkeeper status files (and non-Lockkeeper queued branches) are checked while
    /// at least one item is following a merge queue.
    public static let queuePollInterval: Duration = .seconds(30)

    private struct AttachedRun {
        let run: String
        let decisionLog: DecisionLog
        let wake: @Sendable () async -> Void
    }

    private let store: Store
    private let git: Git
    private let runner: any ProcessRunner
    private let clock: any CroisquesseinClock
    private let home: URL
    private let live: LiveState
    private let onItemClosed: (@Sendable () async -> Void)?
    private let defaultRunName: String

    private var started = false
    private var stopping = false
    private var timer: Task<Void, Never>?
    private var scheduledWake: Date?
    private var nextQueuePollAt: Date?
    private var inFlightPRs: [String: Task<Void, Never>] = [:]
    private var inFlightQueue: Task<Void, Never>?
    private var attachedRun: AttachedRun?
    private var runUpdates: [OutcomeAction] = []

    init(
        store: Store, git: Git, runner: any ProcessRunner, clock: any CroisquesseinClock,
        home: URL, live: LiveState, onItemClosed: (@Sendable () async -> Void)? = nil, defaultRunName: String
    ) {
        self.store = store
        self.git = git
        self.runner = runner
        self.clock = clock
        self.home = home
        self.live = live
        self.onItemClosed = onItemClosed
        self.defaultRunName = defaultRunName
    }

    /// Starts watching any items already waiting in the store (surviving a service relaunch).
    /// When nothing is waiting, no command runs and nothing sleeps on the clock.
    public func start() async {
        guard !started, !stopping else { return }
        started = true
        await pollAndSchedule()
    }

    /// Stops the timer and cancels any in-flight checks before the store closes.
    public func stop() async {
        stopping = true
        started = false
        timer?.cancel()
        timer = nil
        scheduledWake = nil
        for task in inFlightPRs.values { task.cancel() }
        inFlightQueue?.cancel()
        for task in inFlightPRs.values { await task.value }
        await inFlightQueue?.value
        inFlightPRs = [:]
        inFlightQueue = nil
        attachedRun = nil
    }

    /// Wakes the watch after an item finishes or landing settings change.
    public func wake(refreshQueue: Bool = false) async {
        guard started, !stopping else { return }
        if refreshQueue { nextQueuePollAt = nil }
        await pollAndSchedule()
    }

    /// Waits for all currently in-flight landing checks to finish. Tests use this; nothing else needs to.
    public func settled() async {
        while !inFlightPRs.isEmpty || inFlightQueue != nil {
            let prs = Array(inFlightPRs.values)
            let queue = inFlightQueue
            for task in prs { await task.value }
            await queue?.value
        }
    }

    /// Attaches the currently active run so landing decisions log under its run and wake it on updates.
    func attach(run: String, decisionLog: DecisionLog, wake: @escaping @Sendable () async -> Void) {
        attachedRun = AttachedRun(run: run, decisionLog: decisionLog, wake: wake)
        runUpdates = []
    }

    /// Detaches the run once it stops.
    func detach(run: String) {
        guard attachedRun?.run == run else { return }
        attachedRun = nil
        runUpdates = []
    }

    /// Ensures any checks currently due have run, then returns and clears the updates observed
    /// since the run's last drain.
    func drainRunUpdates() async -> [OutcomeAction] {
        if started, !stopping {
            await pollAndSchedule()
            await settled()
        }
        let drained = runUpdates
        runUpdates = []
        return drained
    }

    /// The earliest next poll deadline for waiting pull requests, or nil when none is schedulable.
    func nextPullRequestPoll(includeRequestsNeedingAutoMerge: Bool = true) async throws -> Date? {
        let settings = try await store.outcomeSettings()
        guard !settings.pullRequestStatusCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let pending = try await store.pendingPullRequests()
        return pending.compactMap { action in
            guard let follow = action.pullRequest, includeRequestsNeedingAutoMerge || !follow.needsAutoMerge else {
                return nil
            }
            return follow.nextPollAt
        }.min()
    }

    // MARK: - Snapshot projections

    /// Confirmed and reported landings from each item's latest outcome, for `QueueState.landings`.
    static func landings(from latestOutcomes: [OutcomeAction]) -> [ItemLanding] {
        latestOutcomes.compactMap { action in
            switch action.step {
            case .closed: ItemLanding(item: action.item, state: .confirmed)
            case .landingUnconfirmed: ItemLanding(item: action.item, state: .reported)
            default: nil
            }
        }
    }

    /// Merge queue journeys by item id from each item's latest outcome, for `CroisquesseinSnapshot.journeys`.
    static func journeys(
        from latestOutcomes: [OutcomeAction], mergeQueues: MergeQueueSettings
    ) -> [String: JourneyState]? {
        let configured = Set(mergeQueues.rows.map(\.repository))
        var result: [String: JourneyState] = [:]
        for action in latestOutcomes {
            switch action.step {
            case .followingQueue:
                if action.reason == notFollowedReason
                    || (action.repository.map { !configured.contains($0) } ?? true) {
                    result[action.item] = .notFollowed
                } else if sourceUnavailable(action) {
                    result[action.item] = .unavailable(reason: action.reason)
                } else if let journey = action.journey {
                    result[action.item] = .followed(
                        journey: journey, gateStartedAt: gateStartedAt(for: journey, at: action.at))
                }
            case .repair:
                if let journey = action.journey {
                    result[action.item] = .followed(
                        journey: journey, failingTests: action.repair?.failingTests ?? [])
                }
            case .parked, .closed:
                if let journey = action.journey {
                    result[action.item] = .followed(journey: journey)
                }
            default:
                break
            }
        }
        return result.isEmpty ? nil : result
    }

    /// The reason a queued item no Lockkeeper status file follows gives: the agent's own landing
    /// check follows it instead.
    static let notFollowedReason = "not followed: not on Lockkeeper"

    /// A queued item whose Lockkeeper status could not be read, did not list its branch, or could
    /// not confirm the landing it recorded: its journey is unknown, never a step toward landing.
    static func sourceUnavailable(_ action: OutcomeAction) -> Bool {
        QueueStatusIssue.allCases.contains { $0.description == action.reason }
            || action.reason.hasPrefix("Lockkeeper status does not list ")
            || action.reason == "Lockkeeper cannot confirm the recorded landing"
            || action.journey == nil
    }

    private static func gateStartedAt(for journey: QueueJourney, at observedAt: Date) -> TimeInterval? {
        guard journey.state == .gating, let elapsed = journey.elapsedSeconds else { return nil }
        return observedAt.timeIntervalSince1970 - elapsed
    }

    // MARK: - Polling loop

    private func pollAndSchedule() async {
        guard started, !stopping else { return }
        let now = clock.now
        let pendingPRs: [OutcomeAction]
        let followingQueue: [OutcomeAction]
        let outcomeSettings: OutcomeSettings
        let mergeQueueSettings: MergeQueueSettings
        do {
            let latest = try await store.latestOutcomes()
            pendingPRs = latest.filter { $0.step == .awaitingMerge }
            followingQueue = latest.filter { $0.step == .followingQueue }
            outcomeSettings = try await store.outcomeSettings()
            mergeQueueSettings = try await store.mergeQueueSettings()
        } catch {
            NSLog("Croisquessein LandingWatch could not read store: %@", String(describing: error))
            return
        }
        guard started, !stopping else { return }

        let statusCommand = outcomeSettings.pullRequestStatusCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        var nextDeadline: Date?

        if !statusCommand.isEmpty {
            let updateCommand = outcomeSettings.pullRequestUpdateCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            let updater: (any BranchUpdater)? = updateCommand.isEmpty ? nil : BranchUpdateCommandAdapter(
                commandLine: updateCommand, runner: runner, clock: clock, home: home)
            let adapter = PullRequestCommandAdapter(commandLine: statusCommand, runner: runner, clock: clock, home: home)
            let follower = PullRequestFollower(
                store: store, git: git, clock: clock, adapter: adapter, updater: updater,
                updateLimit: outcomeSettings.pullRequestUpdateLimit, decisionLog: attachedRun?.decisionLog)

            for action in pendingPRs {
                guard let follow = action.pullRequest else { continue }
                if inFlightPRs[action.item] != nil { continue }
                if follow.nextPollAt <= now {
                    let item = action.item
                    inFlightPRs[item] = Task { [weak self] in
                        let updates: [OutcomeAction]
                        do {
                            updates = try await follower.poll(action)
                        } catch is CancellationError {
                            updates = []
                        } catch {
                            NSLog("Croisquessein LandingWatch PR poll failed for %@: %@", item, String(describing: error))
                            updates = []
                        }
                        await self?.finishedPR(item: item, updates: updates)
                    }
                } else {
                    nextDeadline = minDate(nextDeadline, follow.nextPollAt)
                }
            }
        }

        if followingQueue.isEmpty {
            nextQueuePollAt = nil
        } else if inFlightQueue == nil {
            if let dueAt = nextQueuePollAt, dueAt > now {
                nextDeadline = minDate(nextDeadline, dueAt)
            } else {
                let locations = mergeQueueSettings.locations(home: home)
                let outcomes = Outcomes(
                    store: store, git: git, clock: clock, settings: outcomeSettings, queueLocations: locations)
                inFlightQueue = Task { [weak self] in
                    let updates: [OutcomeAction]
                    do {
                        updates = try await outcomes.followQueue()
                    } catch is CancellationError {
                        updates = []
                    } catch {
                        NSLog("Croisquessein LandingWatch queue follow failed: %@", String(describing: error))
                        updates = []
                    }
                    await self?.finishedQueue(updates: updates)
                }
            }
        }

        rescheduleTimer(for: nextDeadline)
    }

    private func finishedPR(item: String, updates: [OutcomeAction]) async {
        guard !stopping else {
            inFlightPRs[item] = nil
            return
        }
        await handleUpdates(updates)
        inFlightPRs[item] = nil
        await pollAndSchedule()
    }

    private func finishedQueue(updates: [OutcomeAction]) async {
        guard !stopping else {
            inFlightQueue = nil
            return
        }
        let stillFollowing = (try? await store.latestOutcomes().contains { $0.step == .followingQueue }) ?? false
        nextQueuePollAt = stillFollowing ? clock.now.addingTimeInterval(Self.queuePollInterval.timeInterval) : nil
        await handleUpdates(updates)
        inFlightQueue = nil
        await pollAndSchedule()
    }

    private func handleUpdates(_ updates: [OutcomeAction]) async {
        guard !updates.isEmpty else { return }
        var closedItems: [String] = []
        var terminalChanged = false
        let queue = await live.queueState
        for action in updates {
            await recordDecision(for: action, queue: queue)
            if action.step == .closed { closedItems.append(action.item) }
            if action.step == .closed || action.step == .repair || action.step == .failedLanding || action.step == .parked {
                terminalChanged = true
            }
            if attachedRun != nil {
                runUpdates.append(action)
            }
        }
        if !closedItems.isEmpty {
            await onItemClosed?()
            await sweepClosedWorktrees(for: closedItems)
        }
        if terminalChanged {
            await live.itemEnded()
        }
        if let wake = attachedRun?.wake {
            await wake()
        }
    }

    private func recordDecision(for action: OutcomeAction, queue: QueueState) async {
        let row = queue.items.first { $0.id == action.item }
        var inputs = ItemInputs(id: action.item, tier: nil)
        if let row, let manual = try? await store.itemOverride(item: row.id, repository: row.repository) {
            inputs = ItemInputs(manual.applied(to: Tiers.judged(row)), override: manual)
        }
        let runName = attachedRun?.run ?? defaultRunName
        let decision = Decision(
            at: action.at, run: runName, item: action.item, repository: action.repository ?? row?.repository ?? "",
            kind: .outcome, account: nil, reason: "\(action.outcomeName) → \(action.step.rawValue) (\(action.reason))",
            inputs: DecisionInputs(mode: .automatic, item: inputs))
        do {
            if let log = attachedRun?.decisionLog {
                try await log.record(decision)
            } else {
                try await store.recordDecision(decision)
            }
        } catch {
            NSLog("Croisquessein LandingWatch could not record decision for %@: %@", action.item, String(describing: error))
        }
    }

    private func sweepClosedWorktrees(for items: [String]) async {
        do {
            let records = try await store.worktrees().filter { $0.removedAt == nil && items.contains($0.item) }
            guard !records.isEmpty else { return }
            let settings = try await store.runawaySettings()
            let sweeper = WorktreeSweeper(
                store: store, git: git, clock: clock, liveSessions: live.sessions,
                leaseStatus: settings.leaseAdapter(runner: runner, clock: clock, home: home))
            for record in records {
                await sweeper.sweep(after: record)
            }
        } catch {
            NSLog("Croisquessein LandingWatch could not sweep closed worktrees: %@", String(describing: error))
        }
    }

    private func rescheduleTimer(for deadline: Date?) {
        guard let deadline else {
            timer?.cancel()
            timer = nil
            scheduledWake = nil
            return
        }
        if let existing = scheduledWake, existing == deadline, timer != nil { return }
        timer?.cancel()
        scheduledWake = deadline
        let clock = clock
        timer = Task { [weak self] in
            do {
                try await clock.sleep(until: deadline)
                try Task.checkCancellation()
            } catch {
                return
            }
            await self?.timerFired(for: deadline)
        }
    }

    private func timerFired(for deadline: Date) async {
        guard scheduledWake == deadline else { return }
        timer = nil
        scheduledWake = nil
        await pollAndSchedule()
    }

    private func minDate(_ lhs: Date?, _ rhs: Date) -> Date {
        guard let lhs else { return rhs }
        return min(lhs, rhs)
    }
}
