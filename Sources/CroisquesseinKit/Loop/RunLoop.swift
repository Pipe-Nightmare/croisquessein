import Foundation

/// Why an unattended run stopped, and when.
public struct RunStop: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The agreed bound: a count of items or a wall-clock time (`RunBound`).
        case bound
        /// No row of the queue is left for the run to take, and none waits on a ruling, or the
        /// rechecks while rows waited on one have lasted 12 hours (S-43).
        case nothingEligible = "nothing eligible"
        /// The next item has no account that may take it, and no known reset frees one.
        case noAccount = "no account"
        /// Two items in a row escalated (S-43).
        case escalations
        /// The same item's landing failed twice (S-43).
        case failedLanding = "failed landing"
        /// An item's receipt asks for a hard ask: money, permanent deletion, publishing or a product
        /// ruling with no precedent (S-43).
        case hardAsk = "hard ask"
        /// The maintainer stopped at a checkpoint.
        case maintainer
        /// A new agent found this run without a recorded stop.
        case agentRestarted = "agent restarted"
    }

    public var kind: Kind
    public var reason: String
    public var at: Date
    /// The items the run took.
    public var taken: Int

    public init(kind: Kind, reason: String, at: Date, taken: Int) {
        self.kind = kind
        self.reason = reason
        self.at = at
        self.taken = taken
    }
}

/// One item an unattended run took: where it ran, its sessions and what was done with its outcome.
public struct RunItem: Codable, Equatable, Sendable {
    public var item: String
    public var repository: String
    /// Its place in the run, from 1.
    public var number: Int
    /// Each account it ran on, in order: the dispatch's, then each hand-off's.
    public var accounts: [Provider]
    /// The brief's file, as filed in the run folder.
    public var briefFile: String
    var pendingTicket: GateTicket? = nil
    /// Each session, as captured on exit (S-21) under runaway detection (S-82).
    public var sessions: [SessionRecord]
    /// Each hand-off the resume policy made (S-50), as its decision reads.
    public var resumes: [String]
    /// Each step taken on its outcome, its dependents' included (S-41), or the resume policy's
    /// wait or park, or a runaway rule's park (S-82), as each reads.
    public var outcomes: [String]
    /// The step taken on its outcome (S-41), the resume policy's `wait` or `park` (S-50), or `park`
    /// when a runaway rule stopped a session (S-82).
    public var step: String
    public var reason: String
    public var at: Date
}

/// What one boundary of an unattended run did.
public enum RunStep: Equatable, Sendable {
    /// An item was taken and run to its end.
    case took(RunItem)
    /// The order's next row was refused by Dispatch; the run passes over it and goes on.
    case passed(item: String, reason: String)
    /// No account may take the next row until `until`; the run waited for it, or for its bound.
    case waited(item: String, until: Date)
    /// Nothing was eligible while rows wait on a ruling; the run waited until `until` to read the
    /// queue again (S-43).
    case rechecked(until: Date, reason: String)
    /// This attended run is waiting at a gate or digest.
    case checkpoint(RunCheckpoint)
    /// The run stopped.
    case stopped(RunStop)
}

/// An unattended run (SPEC.md, Work model → Unattended dispatch): at each item boundary it re-derives
/// the queue (S-31) and takes the first eligible row (S-40) it has not taken; Dispatch chooses the
/// account (S-37), makes the worktree, writes the brief, launches and takes the lease (S-34); then
/// `ItemWorker` (S-82) runs each session under runaway detection (S-23, S-24) and captures it on exit
/// (S-21), resumes a stop at a limit by hand-off where the resume policy says (S-22, S-50), leaves a
/// runaway stop parked, and acts on any other outcome (S-41); then the lease is released and the run
/// repeats until its bound, taking the next item past a parked one. Workers share a pool that holds
/// the claims of active items and admits a third worker only on request (S-46).
///
/// Every dispatch and wait is in the decision log with its reason (S-34, S-37), and so is every
/// hand-off, outcome and stop (B-02): a `resume` to the account handed to, an `outcome` per step
/// taken, the resume policy's `wait` or `park`, a runaway rule's `park` (S-82), and the `stop` under the
/// run's name. Each is also in
/// the run's ledger: the run folder's `ledger.jsonl`, beside each item's brief and each session's
/// receipt, and the store's `runs` and `run_items`. Outcomes are also each item's `outcomes` rows
/// (S-41), hand-offs its `handoffs` rows (S-22).
public actor UnattendedRun {
    public let dispatcher: Dispatcher
    public let git: Git
    public let bound: RunBound
    public let mode: RunMode
    /// The work this run may take (S-140): every boundary narrows the order to it, so an exhausted
    /// selection stops the run instead of widening to other ready work. Nil takes the whole queue.
    public let scope: RunScope?
    private let runner: any ProcessRunner
    private let home: URL
    /// Waits until a time: the clock's `sleep(until:)` unless a test gives its own.
    private let sleep: @Sendable (Date) async throws -> Void
    /// Handed each session's supervision as it starts (`ItemWorker`); nil watches none.
    private let watch: (@Sendable (RunawaySupervision) async -> Void)?
    public private(set) var items: [RunItem] = []
    public private(set) var stop: RunStop?
    public private(set) var checkpoint: RunCheckpoint?
    public private(set) var digests: [Inbox.Digest] = []
    private let liveSessions: LiveSessions?
    private let landingWatch: LandingWatch?
    private let onItemClosed: (@Sendable () async -> Void)?
    private let onSessionCaptured: (@Sendable () async -> Void)?
    private let sessionStops = RunSessionStops()
    private var stopRequested = false
    private var landingWoke = false
    private var resetWait: Task<Void, any Error>?
    private var pool = WorkerPool()
    private var started = 0
    private var poolChanged: CheckedContinuation<Void, Never>?
    private var workerWaitReasons: [String: String] = [:]
    /// The active sessions and wait reasons used by deterministic scenario checks.
    var activeSessions: [AgentSession] { pool.active.map { $0.dispatch.session } }
    func workerWaitReason(item: String) -> String? { workerWaitReasons[item] }
    private var begun = false
    private var stepping = false
    private var needsGate: Bool
    private var checkpointNumber = 0
    private var checkpointQueue: QueueState?
    private var lastGateCount = 0
    private var improvementLookbackStart: Int?
    private var reportedVersions: Set<String> = []
    private var terminal: RunStop?
    private var terminalReviewed = false
    /// Rows Dispatch refused this run: not offered again until the next run.
    private var passedOver: Set<String> = []
    /// Ready rows outside the selection at the last boundary, which the run leaves alone (S-140).
    private var readyOutside = 0
    private var remoteCIRechecks: [String: Date] = [:]
    /// Escalations in a row and failed landings so far (S-43).
    private var conditions = StopConditions()
    /// The wait while nothing is eligible and rows wait on a ruling (S-43).
    private var nothingEligible = NothingEligible()

    /// `runner` and `home` run the merge queue command (S-41) and the lease status command (S-23),
    /// as the work-source commands run. `sleep` waits for a reset; nil sleeps on the dispatcher's
    /// clock. `watch` reads each supervised session's progress, as `ItemWorker` says.
    public init(
        dispatcher: Dispatcher, git: Git, bound: RunBound, runner: any ProcessRunner = SystemProcessRunner(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        sleep: (@Sendable (Date) async throws -> Void)? = nil,
        watch: (@Sendable (RunawaySupervision) async -> Void)? = nil, mode: RunMode = .unattended,
        liveSessions: LiveSessions? = nil, landingWatch: LandingWatch? = nil,
        onSessionCaptured: (@Sendable () async -> Void)? = nil,
        onItemClosed: (@Sendable () async -> Void)? = nil, scope: RunScope? = nil
    ) {
        self.scope = scope
        self.watch = watch
        self.liveSessions = liveSessions
        self.landingWatch = landingWatch
        self.onSessionCaptured = onSessionCaptured
        self.onItemClosed = onItemClosed
        self.dispatcher = dispatcher
        self.git = git
        self.bound = bound
        self.mode = mode
        self.needsGate = mode == .attended
        self.runner = runner
        self.home = home
        let clock = dispatcher.clock
        self.sleep = sleep ?? { try await clock.sleep(until: $0) }
    }

    private var store: Store { dispatcher.store }
    private var clock: any CroisquesseinClock { dispatcher.clock }
    private var ledger: Ledger { dispatcher.ledger }
    private var runFolder: RunFolder { dispatcher.runFolder }
    private var log: DecisionLog { dispatcher.log }
    /// The run's name: its run folder's, such as `run-20261210T120000Z`.
    public var run: String { log.run }

    /// Steps an unattended run to its stop. Attended callers drive `next()` and `answer(_:at:)`.
    @discardableResult
    public func run() async throws -> RunStop {
        while true {
            switch try await next() {
            case .stopped(let stop): return stop
            case .checkpoint(let checkpoint): throw RunCheckpointError.answerRequired(checkpoint)
            default: continue
            }
        }
    }

    /// Close admissions before waiting for existing workers. A reset/recheck with no workers
    /// has no item boundary left to wait for.
    func requestStop(now: Bool) async {
        stopRequested = true
        resetWait?.cancel()
        if now { await sessionStops.stop() }
    }

    /// Records the response to the current sheet. An out-of-date response leaves the run waiting.
    @discardableResult
    public func answer(_ answer: RunCheckpoint.Answer, at number: Int) -> Bool {
        guard let checkpoint, checkpoint.number == number, checkpoint.answers.contains(answer) else { return false }
        switch answer {
        case .proceed:
            break
        case .replan:
            needsGate = true
            checkpointQueue = nil
            if terminal?.kind == .nothingEligible || terminal?.kind == .noAccount {
                terminal = nil
                terminalReviewed = false
                nothingEligible.reset()
            }
        case .stop:
            if terminal == nil {
                terminal = proposal(.maintainer, "the maintainer stopped at a checkpoint")
            }
            terminalReviewed = true
        }
        self.checkpoint = nil
        return true
    }

    /// One boundary: reread the work source, show any checkpoint, then take the first eligible row.
    public func next() async throws -> RunStep {
        if let stop { return .stopped(stop) }
        if let checkpoint { return .checkpoint(checkpoint) }
        guard !stepping else { throw RunCheckpointError.boundaryInProgress }
        stepping = true
        defer { stepping = false }
        do {
            return try await advance()
        } catch {
            // Already launched sessions keep their own supervision and release their leases.
            // Drain them before reporting an error, so no work is left running behind the caller.
            while !pool.isEmpty { _ = try? await waitForWorker(followPullRequests: false) }
            await landingWatch?.detach(run: run)
            throw error
        }
    }

    private func advance() async throws -> RunStep {
        if let completion = pool.popCompletion() { return try await settle(completion) }
        try Task.checkCancellation()
        if !begun {
            try await store.recordRunStart(run: run, bound: bound, at: clock.now)
            await landingWatch?.attach(run: run, decisionLog: log) { [weak self] in
                await self?.wakeFromLanding()
            }
            if let scope {
                try runFolder.append(RunLedgerEntry(at: clock.now, item: nil, step: "selected", reason: scope.description))
            }
            begun = true
        }
        let source = dispatcher.workSource
        let queue: QueueState
        if let approved = checkpointQueue {
            queue = approved
            checkpointQueue = nil
        } else {
            queue = await source?.itemBoundary() ?? QueueState()
            try await store.observeImprovementBoundary(queue)
        }
        // Every claim this boundary makes comes from the selection's rows alone (S-140).
        let whole = queue.order ?? Order.decide(queue.items, currentVersion: queue.currentVersion)
        let order = whole.within(scope, items: queue.items)
        readyOutside = whole.eligible.count - order.eligible.count
        if needsGate {
            let plan = try await candidates(in: queue, order: order)
            let acceptance = try await awaitingAcceptance(in: queue)
            let maintainerRows = queue.maintainerRows + acceptance.filter { held in
                !queue.maintainerRows.contains { $0.id == held.id && $0.repository == held.repository }
            }
            needsGate = false
            lastGateCount = items.count
            return ask(.gate(RunGate(
                decisions: queue.decisions, maintainerRows: maintainerRows, plan: plan.map { GateRow($0) }, bound: bound)),
                queue: queue)
        }
        let interval = try await store.milestoneSettings().itemInterval
        while true {
            if let completion = pool.popCompletion() { return try await settle(completion) }
            try Task.checkCancellation()
            if stopRequested, terminal == nil {
                terminal = proposal(.maintainer, "the maintainer stopped the run")
            }
            if terminal != nil || bound.reached(taken: started, at: clock.now) != nil || source == nil {
                if !pool.isEmpty { return try await waitForWorker(followPullRequests: false) }
                if terminal == nil {
                    terminal = bound.reached(taken: started, at: clock.now).map { proposal(.bound, $0) }
                        ?? proposal(.nothingEligible, "no work source is set")
                }
                return try await finish(queue, order: order)
            }

            try await pollPullRequests(queue: queue)
            if terminal != nil { continue }

            // Drain workers already started before an upcoming checkpoint. Never start a worker
            // past the item interval or while a newly emptied version needs to be reviewed.
            let newCut = order.newCutOwed.map { !reportedVersions.contains($0) } ?? false
            if !pool.isEmpty, started - lastGateCount >= interval || newCut {
                return try await waitForWorker()
            }
            let candidates = try await candidates(in: queue, order: order)
            let rows = candidates.filter { (remoteCIRechecks[$0.repository] ?? .distantPast) <= clock.now }
            if let completion = pool.popCompletion() { return try await settle(completion) }
            if rows.isEmpty {
                if !pool.isEmpty { return try await waitForWorker() }
                if let recheck = candidates.compactMap({ remoteCIRechecks[$0.repository] }).min() {
                    var wake = recheck
                    if case .until(let deadline) = bound { wake = min(wake, deadline) }
                    if let poll = try await nextPullRequestPoll() { wake = min(wake, poll) }
                    try await sleep(wake)
                    return .rechecked(until: wake, reason: "remote CI saturated")
                }
                return try await nothingToTake(queue, order: order)
            }
            if pool.isEmpty, let step = try await milestone(queue, order: order) { return step }
            let turn = try await improvementDeparture(in: rows)
            // Let priority work already launched settle before taking the turn, including a
            // filed improvement that ran as a repair or at an explicit first placement.
            if turn.departure != nil, !pool.isEmpty { return try await waitForWorker() }
            let dispatchOrder = turn.departure.map { departure in
                rows.filter { $0.id == departure.chosen }
            } ?? rows
            let settings = try await store.workerPoolSettings()
            guard let row = try nextWorker(in: dispatchOrder, settings: settings) else {
                if !settings.allowThirdWorker, pool.count == settings.limit {
                    if let step = try await waitForWorkerOrRequest() { return step }
                    continue
                }
                return try await waitForWorker()
            }
            await ledger.setItemTiers(Dictionary(
                queue.items.map { ($0.id, Tiers.judged($0).tier) }, uniquingKeysWith: { first, _ in first }))
            await ledger.refresh()
            if let completion = pool.popCompletion() { return try await settle(completion) }
            try Task.checkCancellation()
            if stopRequested || bound.reached(taken: started, at: clock.now) != nil { continue }
            nothingEligible.reset()
            let dispatchedAt = clock.now
            switch try await dispatcher.dispatch(item: row, orderDeparture: turn.departure) {
            case .started(let dispatched):
                try start(dispatched, at: dispatchedAt, queue: queue.items)
                if !turn.waitingForPriority {
                    improvementLookbackStart = nil
                }
            case .refused(let refusals):
                if refusals.count == 1, case .remoteCISaturated(_, let recheckAt) = refusals[0] {
                    remoteCIRechecks[row.repository] = recheckAt
                } else {
                    passedOver.insert(row.id)
                }
                let reason = refusals.map(\.description).joined(separator: "; ")
                try runFolder.append(RunLedgerEntry(at: clock.now, item: row.id, step: "refused", reason: reason))
                return .passed(item: row.id, reason: reason)
            case .waiting(let decision, let wait):
                // An active worker may free an account or produce a stop before the known reset.
                if !pool.isEmpty { return try await waitForWorker() }
                return try await waitForAccount(row, decision: decision, wait: wait, queue: queue, order: order)
            }
        }
    }

    private func improvementDeparture(in rows: [QueueItem]) async throws
        -> (departure: OrderDeparture?, waitingForPriority: Bool)
    {
        guard let improvementLookbackStart, try await store.improvementSettings().turnsPerMilestone > 0 else {
            return (nil, false)
        }
        if rows.first?.placement == .first { return (nil, true) }
        let filed = try await store.filedImprovements()
        let recent = items.dropFirst(improvementLookbackStart)
        guard let departure = Order.improvementDeparture(in: rows, filed: filed, recent: recent, at: clock.now) else {
            return (nil, false)
        }
        for row in rows {
            if let repair = try await store.latestOutcome(item: row.id), repair.step == .repair,
               repair.repository == nil || repair.repository == row.repository {
                return (nil, true)
            }
        }
        return (departure, false)
    }

    private func nextWorker(in rows: [QueueItem], settings: WorkerPoolSettings) throws -> QueueItem? {
        for row in rows {
            guard let reason = pool.waitReason(for: row, settings: settings, scope: scope) else { return row }
            // Legacy queues with no path claims ran serially and had no worker wait entries.
            if !CollisionTest.hasPaths(row), !pool.active.contains(where: { CollisionTest.hasPaths($0.dispatch.item) }) {
                continue
            }
            guard workerWaitReasons[row.id] != reason else { continue }
            try runFolder.append(RunLedgerEntry(at: clock.now, item: row.id, step: "worker waiting", reason: reason))
            workerWaitReasons[row.id] = reason
        }
        return nil
    }

    private func start(_ dispatched: Dispatched, at date: Date, queue: [QueueItem]) throws {
        let item = dispatched.item
        let alongside = pool.active.map { $0.dispatch.item.id }
        started += 1
        let active = WorkerPool.Active(dispatch: dispatched, number: started)
        pool.start(active)
        let worker = ItemWorker(
            dispatcher: dispatcher, git: git, runner: runner, home: home, liveSessions: liveSessions, watch: watch,
            onSessionCaptured: onSessionCaptured)
        Task {
            let result: Result<WorkedItem, any Error>
            do {
                result = .success(try await worker.work(dispatched, startedAt: date, queue: queue, stopControl: sessionStops))
            } catch {
                result = .failure(error)
            }
            pool.complete(active, result: result)
            wakePool()
        }
        workerWaitReasons[item.id] = nil
        if CollisionTest.hasPaths(item) {
            let reason = switch alongside.count {
            case 0: "started alone"
            case 1: "started alongside " + alongside[0]
            default: "started alongside " + alongside.joined(separator: ", ") + " after an explicit third-worker request"
            }
            try runFolder.append(RunLedgerEntry(
                at: date, item: item.id, number: started, accounts: [dispatched.account], step: "worker started", reason: reason))
        }
    }

    private func wakePool() {
        let waiter = poolChanged
        poolChanged = nil
        waiter?.resume()
    }

    private func wakeFromLanding() {
        landingWoke = true
        resetWait?.cancel()
        wakePool()
    }

    private func waitForWorker(followPullRequests: Bool = true) async throws -> RunStep {
        let deadline = followPullRequests ? try await nextPullRequestPoll() : nil
        if let completion = pool.popCompletion() { return try await settle(completion) }
        let alarm = deadline.map(armPullRequestPoll(at:))
        defer { alarm?.cancel() }
        await withCheckedContinuation { poolChanged = $0 }
        if let completion = pool.popCompletion() { return try await settle(completion) }
        guard let deadline else { preconditionFailure("a worker or pull request poll must wake the run") }
        return .rechecked(until: deadline, reason: "checking pull request landings")
    }

    private func waitForWorkerOrRequest() async throws -> RunStep? {
        let changes = try await store.workerPoolChanges()
        let alarm = try await nextPullRequestPoll().map(armPullRequestPoll(at:))
        defer { alarm?.cancel() }
        if let completion = pool.popCompletion() { return try await settle(completion) }
        let observer = Task {
            for await settings in changes where settings.allowThirdWorker {
                guard !Task.isCancelled else { return }
                wakePool()
                return
            }
        }
        defer { observer.cancel() }
        await withCheckedContinuation { poolChanged = $0 }
        guard let completion = pool.popCompletion() else { return nil }
        return try await settle(completion)
    }

    private func armPullRequestPoll(at deadline: Date) -> Task<Void, Never> {
        Task { [weak self, clock] in
            do {
                try await clock.sleep(until: deadline)
                try Task.checkCancellation()
                await self?.wakePool()
            } catch { return }
        }
    }

    private func pullRequestFollower(settings: OutcomeSettings) -> PullRequestFollower {
        let command = settings.pullRequestUpdateCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        let updater = command.isEmpty ? nil : BranchUpdateCommandAdapter(
            commandLine: command, runner: runner, clock: clock, home: home)
        return PullRequestFollower(
            store: store, git: git, clock: clock,
            adapter: PullRequestCommandAdapter(
                commandLine: settings.pullRequestStatusCommand, runner: runner, clock: clock, home: home),
            updater: updater, updateLimit: settings.pullRequestUpdateLimit, decisionLog: log)
    }

    private func nextPullRequestPoll(includeRequestsNeedingAutoMerge: Bool = true) async throws -> Date? {
        if let landingWatch {
            guard let date = try await landingWatch.nextPullRequestPoll(
                includeRequestsNeedingAutoMerge: includeRequestsNeedingAutoMerge) else { return nil }
            if case .until(let deadline) = bound { return min(date, deadline) }
            return date
        }
        let settings = try await store.outcomeSettings()
        guard !settings.pullRequestStatusCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let follower = pullRequestFollower(settings: settings)
        guard let date = try await follower.nextPoll(includeRequestsNeedingAutoMerge: includeRequestsNeedingAutoMerge) else {
            return nil
        }
        if case .until(let deadline) = bound { return min(date, deadline) }
        return date
    }

    private func pollPullRequests(queue: QueueState) async throws {
        if let landingWatch {
            for action in await landingWatch.drainRunUpdates() {
                try runFolder.append(RunLedgerEntry(at: action.at, item: action.item, step: action.step.rawValue, reason: action.reason))
                if terminal == nil, let (kind, reason) = conditions.afterLanding(action) {
                    terminal = proposal(kind, reason)
                }
            }
            return
        }
        let settings = try await store.outcomeSettings()
        let follower = pullRequestFollower(settings: settings)
        for action in try await follower.pollDue() {
            let row = queue.items.first { $0.id == action.item }
            var inputs = ItemInputs(id: action.item, tier: nil)
            if let row {
                let manual = try await store.itemOverride(item: row.id, repository: row.repository)
                inputs = ItemInputs(manual.applied(to: Tiers.judged(row)), override: manual)
            }
            try runFolder.append(RunLedgerEntry(at: action.at, item: action.item, step: action.step.rawValue, reason: action.reason))
            try await log.record(Decision(
                at: action.at, run: run, item: action.item, repository: action.repository ?? row?.repository ?? "",
                kind: .outcome, account: nil, reason: "\(action.outcomeName) → \(action.step.rawValue) (\(action.reason))",
                inputs: DecisionInputs(mode: .automatic, item: inputs)))
            if terminal == nil, let (kind, reason) = conditions.afterLanding(action) {
                terminal = proposal(kind, reason)
            }
        }
    }

    private func settle(_ completion: WorkerPool.Completion) async throws -> RunStep {
        let worked = try completion.result.get()
        let taken = try await record(worked, for: completion.worker)
        if worked.pendingTicket != nil {
            passedOver.insert(taken.item)
            return .took(taken)
        }
        let hardAsk = try await store.runStopSettings().hardAsk(in: taken.sessions.last?.receipt)
        if terminal == nil, let (kind, reason) = conditions.after(item: taken.item, action: worked.action, hardAsk: hardAsk) {
            terminal = proposal(kind, reason)
        }
        if hardAsk == nil, terminal?.kind != .hardAsk {
            try await HeldBatch(manager: dispatcher.worktrees, log: log).run(atMilestone: false)
        }
        await onItemClosed?()
        await landingWatch?.wake()
        return .took(taken)
    }

    private func waitForAccount(
        _ row: QueueItem, decision: Decision, wait: ItemWait, queue: QueueState, order: OrderDecision
    ) async throws -> RunStep {
        if stopRequested {
            terminal = proposal(.maintainer, "the maintainer stopped the run")
            return try await finish(queue, order: order)
        }
        guard case .held(let until, _) = wait else {
            terminal = proposal(.noAccount, decision.reason)
            return try await finish(queue, order: order)
        }
        try runFolder.append(RunLedgerEntry(at: clock.now, item: row.id, step: "waiting", reason: decision.reason))
        // Wait for the reset, or only to the wall-clock bound when it comes first.
        var wake = until
        if case .until(let deadline) = bound { wake = min(wake, deadline) }
        if let poll = try await nextPullRequestPoll() { wake = min(wake, poll) }
        try await waitForResetOrStop(until: wake)
        return .waited(item: row.id, until: wake)
    }

    /// Nothing is left to take: while rows wait on a ruling, wait for the next recheck (or the
    /// wall-clock bound, when it comes first) and read the queue again; otherwise, or once the wait
    /// has lasted 12 hours, stop (S-43). Each recheck is a `wait` in the log under the run's name.
    private func nothingToTake(_ queue: QueueState, order: OrderDecision) async throws -> RunStep {
        let waiting = NothingEligible.waiting(in: order)
        let rows = waiting.map(\.description).joined(separator: "; ")
        let rulingRecheck = nothingEligible.recheck(at: clock.now, waiting: waiting, settings: try await store.runStopSettings())
        let pullRequestRecheck = try await nextPullRequestPoll(includeRequestsNeedingAutoMerge: false)
        if let recheck = [rulingRecheck, pullRequestRecheck].compactMap({ $0 }).min() {
            if let step = try await milestone(queue, order: order) { return step }
            var wake = recheck
            if case .until(let deadline) = bound, deadline < wake { wake = deadline }
            let detail = recheck == pullRequestRecheck ? "checking pull request landings" : rows
            let reason = "nothing eligible; rechecking at \(ISO8601Text.text(wake)): \(detail)"
            try runFolder.append(RunLedgerEntry(at: clock.now, item: nil, step: "rechecking", reason: reason))
            try await log.record(Decision(
                at: clock.now, run: run, item: run, repository: "", kind: .wait, account: nil, reason: reason,
                inputs: DecisionInputs(
                    mode: .automatic, item: ItemInputs(id: run, tier: nil), queue: QueueInputs(queue))))
            try await waitForResetOrStop(until: wake)
            return .rechecked(until: wake, reason: reason)
        }
        if waiting.isEmpty {
            let why = queue.queueRead.failure.map { "; the queue command failed: \($0)" } ?? ""
            if let scope {
                // The selection is exhausted: the run stops rather than take the work outside it.
                let outside = readyOutside == 0 ? "" : "; \(readyOutside) ready "
                    + (readyOutside == 1 ? "row" : "rows") + " outside it left alone"
                terminal = proposal(.nothingEligible, "nothing eligible in the selected work (\(scope)): "
                    + "no row of it is left to take" + outside + why)
            } else {
                terminal = proposal(.nothingEligible, "nothing eligible: no row of the queue is left to take" + why)
            }
        } else {
            terminal = proposal(.nothingEligible, "nothing eligible after 12 hours of rechecks: \(rows)")
        }
        return try await finish(queue, order: order)
    }

    private func waitForResetOrStop(until date: Date) async throws {
        guard !stopRequested else { return }
        landingWoke = false
        let timer = Task { try await sleep(date) }
        resetWait = timer
        defer { resetWait = nil }
        do {
            try await withTaskCancellationHandler { try await timer.value } onCancel: { timer.cancel() }
        } catch is CancellationError where stopRequested || landingWoke {
            landingWoke = false
            return
        }
    }

    private func proposal(_ kind: RunStop.Kind, _ reason: String) -> RunStop {
        RunStop(kind: kind, reason: reason, at: clock.now, taken: started)
    }

    /// Preserves an automatic stop through the milestone. A continue acknowledges the digest.
    private func finish(_ queue: QueueState, order: OrderDecision) async throws -> RunStep {
        if !terminalReviewed, let step = try await milestone(queue, order: order) { return step }
        guard let terminal else { preconditionFailure("finish needs a stop") }
        return .stopped(try await stopRun(terminal, queue: queue))
    }

    private func ask(_ content: RunCheckpoint.Content, queue: QueueState) -> RunStep {
        checkpointNumber += 1
        let question = RunCheckpoint(number: checkpointNumber, content: content)
        checkpoint = question
        checkpointQueue = queue
        return .checkpoint(question)
    }

    private func milestone(_ queue: QueueState, order: OrderDecision) async throws -> RunStep? {
        let sinceGate = items.count - lastGateCount
        let settings = try await store.milestoneSettings()
        let intervalReached = sinceGate >= settings.itemInterval
        let version = order.newCutOwed.flatMap { reportedVersions.contains($0) ? nil : $0 }
        let imminentStop = terminalReviewed ? nil : terminal
        guard intervalReached || version != nil || imminentStop != nil else { return nil }
        if imminentStop?.kind != .hardAsk {
            try await HeldBatch(manager: dispatcher.worktrees, log: log).run(atMilestone: true)
        }
        // A boundary can also confirm held results or remove a filed row from the queue.
        await onItemClosed?()
        let candidates: [ImprovementCandidate.Summary]
        do {
            candidates = try await store.refreshImprovementCandidates(at: clock.now).map(\.summary)
        } catch {
            NSLog("Croisquessein could not refresh improvement candidates: %@", String(describing: error))
            candidates = []
        }
        let digest = MilestoneDigest(
            taken: items.count, sinceGate: sinceGate, intervalReached: intervalReached, emptiedVersion: version,
            imminentStop: imminentStop, decisions: queue.decisions,
            awaitingAcceptance: try await awaitingAcceptance(in: queue), improvementCandidates: candidates)
        try runFolder.append(digest: digest)
        digests.append(Inbox.Digest(
            run: run, number: digests.count + 1, at: clock.now, digest: digest, item: items.last?.item))
        if imminentStop == nil {
            improvementLookbackStart = digest.previousBoundaryCount
        }
        lastGateCount = items.count
        if let version { reportedVersions.insert(version) }
        if imminentStop != nil { terminalReviewed = true }
        return mode == .attended ? ask(.digest(digest), queue: queue) : nil
    }

    private func awaitingAcceptance(in queue: QueueState) async throws -> [GateRow] {
        try await store.latestOutcomes().filter { $0.step == .heldForAcceptance }.map { action in
            if let row = queue.items.first(where: { $0.id == action.item }) {
                return GateRow(row, nextAction: action.reason)
            }
            let repository = items.last(where: { $0.item == action.item })?.repository ?? ""
            return GateRow(id: action.item, title: action.item, repository: repository, nextAction: action.reason)
        }
    }

    /// The rows in dispatch order, with leases, parks and settled outcomes omitted.
    private func candidates(in queue: QueueState, order: OrderDecision) async throws -> [QueueItem] {
        let rows = Dictionary(queue.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var candidates: [QueueItem] = []
        for id in order.eligible {
            guard !passedOver.contains(id), !pool.contains(id), let row = rows[id] else { continue }
            if try await store.liveLease(item: row.id, repository: row.repository) != nil { continue }
            if try await store.itemOverride(item: row.id, repository: row.repository).parked { continue }
            if try await !store.parkedItems(item: row.id).isEmpty { continue }
            let latest = try await store.latestOutcome(item: row.id)
            if let latest, !Self.retries(latest) { continue }
            // Taken already this run: only a retry goes again.
            if items.contains(where: { $0.item == id }), latest.map(Self.retries) != true { continue }
            candidates.append(Tiers.judged(row))
        }
        return candidates
    }

    /// A rejected branch needs a repair dispatch (S-97). Failed outcomes, failed landings and
    /// items requeued from the inbox also go again. An item still following the queue stays there.
    static func retries(_ action: OutcomeAction) -> Bool {
        retries(step: action.step, outcome: action.outcome)
    }

    /// The same rule for a step and outcome as a result reports them, so a review (S-140) passes
    /// over exactly the settled rows a run passes over.
    public static func retries(step: OutcomeAction.Step, outcome: Outcome?) -> Bool {
        step == .repair || step == .failedLanding || step == .requeued || (step == .marked && outcome == .failed)
    }

    /// Persists the result with the worker's start number, even if a later worker finished first.
    private func record(_ worked: WorkedItem, for worker: WorkerPool.Active) async throws -> RunItem {
        let dispatched = worker.dispatch
        let item = dispatched.item
        let taken = RunItem(
            item: item.id, repository: item.repository, number: worker.number, accounts: worked.accounts,
            briefFile: relative(dispatched.briefFile.path), pendingTicket: worked.pendingTicket, sessions: worked.sessions, resumes: worked.resumes,
            outcomes: worked.outcomes, step: worked.step, reason: worked.reason, at: clock.now)
        let insertion = items.firstIndex { $0.number > taken.number } ?? items.endIndex
        items.insert(taken, at: insertion)
        try runFolder.append(RunLedgerEntry(
            at: taken.at, item: taken.item, number: taken.number, accounts: taken.accounts, brief: taken.briefFile,
            sessions: taken.sessions.compactMap { $0.folder.map(relative) }, exit: taken.sessions.last?.exit.name,
            resumes: taken.resumes, outcomes: taken.outcomes, step: taken.step, reason: taken.reason))
        try await store.recordRunItem(taken, run: run)
        return taken
    }

    /// Stops the run: writes the ledger's last line, stores the stop and logs it under the run's
    /// name, with the queue it read last, if any, as its inputs.
    @discardableResult
    private func stopRun(_ stop: RunStop, queue: QueueState) async throws -> RunStop {
        try runFolder.append(RunLedgerEntry(at: stop.at, item: nil, step: "stopped", reason: stop.reason))
        try await store.recordRunStop(stop, run: run)
        try await log.record(Decision(
            at: stop.at, run: run, item: run, repository: "", kind: .stop, account: nil, reason: stop.reason,
            inputs: DecisionInputs(
                mode: .automatic, item: ItemInputs(id: run, tier: nil), queue: QueueInputs(queue))))
        self.stop = stop
        await landingWatch?.detach(run: run)
        return stop
    }

    /// `path` relative to the run folder, or as it is when outside it.
    private func relative(_ path: String) -> String {
        let root = runFolder.url.standardizedFileURL.path + "/"
        let standard = URL(fileURLWithPath: path).standardizedFileURL.path
        return standard.hasPrefix(root) ? String(standard.dropFirst(root.count)) : standard
    }
}

// MARK: - Store

/// A run as the store holds it.
public struct RunRecord: Equatable, Sendable {
    public var run: String
    public var bound: RunBound
    public var startedAt: Date
    public var stop: RunStop?
}

extension Store {
    /// Records that `run` started, with its bound.
    func recordRunStart(run: String, bound: RunBound, at date: Date) throws {
        try open().query(
            "INSERT OR IGNORE INTO runs (run, bound, started_at) VALUES (?, ?, ?)",
            [.text(run), .text(try Self.json(bound)), .integer(Self.seconds(date))])
    }

    /// Records one item `run` took.
    func recordRunItem(_ item: RunItem, run: String) throws {
        let connection = try open()
        try connection.query(
            """
            INSERT INTO run_items (run, number, item, repository, accounts, step, reason, at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(run), .integer(Int64(item.number)), .text(item.item), .text(item.repository),
                .text(item.accounts.map(\.rawValue).joined(separator: ",")), .text(item.step), .text(item.reason),
                .integer(Self.seconds(item.at)),
            ])
        try connection.query("UPDATE runs SET items = MAX(items, ?) WHERE run = ?", [.integer(Int64(item.number)), .text(run)])
    }

    /// Records why and when `run` stopped.
    func recordRunStop(_ stop: RunStop, run: String) throws {
        try open().query(
            "UPDATE runs SET stopped_at = ?, stop_kind = ?, stop_reason = ?, items = ? WHERE run = ?",
            [
                .integer(Self.seconds(stop.at)), .text(stop.kind.rawValue), .text(stop.reason),
                .integer(Int64(stop.taken)), .text(run),
            ])
    }

    /// Every run, oldest first; a run with no stop is still going, or crashed.
    public func runs() throws -> [RunRecord] {
        try open().query(
            "SELECT run, bound, started_at, stopped_at, stop_kind, stop_reason, items FROM runs ORDER BY started_at, run"
        ).compactMap { row in
            guard row.count == 7, case .text(let run) = row[0], case .text(let boundText) = row[1],
                  case .integer(let started) = row[2], case .integer(let taken) = row[6],
                  let bound = try? Self.decodeBound(boundText) else { return nil }
            var stop: RunStop?
            if case .integer(let stopped) = row[3], case .text(let kindName) = row[4],
               let kind = RunStop.Kind(rawValue: kindName), case .text(let reason) = row[5] {
                stop = RunStop(
                    kind: kind, reason: reason, at: Date(timeIntervalSince1970: TimeInterval(stopped)), taken: Int(taken))
            }
            return RunRecord(
                run: run, bound: bound, startedAt: Date(timeIntervalSince1970: TimeInterval(started)), stop: stop)
        }
    }

    /// The items `run` took, in order: id, accounts, step and reason.
    public func runItems(run: String) throws -> [(item: String, accounts: [Provider], step: String, reason: String)] {
        try open().query(
            "SELECT item, accounts, step, reason FROM run_items WHERE run = ? ORDER BY number", [.text(run)]
        ).compactMap { row in
            guard row.count == 4, case .text(let item) = row[0], case .text(let accounts) = row[1],
                  case .text(let step) = row[2], case .text(let reason) = row[3] else { return nil }
            return (item, accounts.split(separator: ",").compactMap { Provider(rawValue: String($0)) }, step, reason)
        }
    }

    private static func seconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded(.down))
    }

    private static func json(_ bound: RunBound) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(bound), as: UTF8.self)
    }

    private static func decodeBound(_ text: String) throws -> RunBound {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RunBound.self, from: Data(text.utf8))
    }
}
