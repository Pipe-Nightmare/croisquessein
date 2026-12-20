import CroisquesseinRemote
import Foundation

/// The operations sent by a board card or an account drop. The service resolves each ID in its
/// own work source. A drop also names the repository the client saw on the card.
public enum WorkAction: Codable, Equatable, Sendable {
    case dispatch(item: String)
    case drop(item: String, repository: String, account: Provider, overridingRemoteCI: Bool? = nil)
    case setTier(item: String, tier: Int)
    case setParked(item: String, parked: Bool)
    /// Reads what Work this item would do, starting nothing (S-139). The item is the one in
    /// `repository`; `account` names one by hand, nil lets Dispatch choose.
    case review(item: String, repository: String, account: Provider?)
    /// Starts the reviewed item when the row, as read again, and its policy still match `review`.
    case confirm(item: String, repository: String, account: Provider?, review: String, overridingRemoteCI: Bool? = nil)

    var item: String {
        switch self {
        case .dispatch(let item), .drop(let item, _, _, _), .setTier(let item, _), .setParked(let item, _),
             .review(let item, _, _), .confirm(let item, _, _, _, _): item
        }
    }

    /// The repository the client saw the row in, when the action names one.
    var repository: String? {
        switch self {
        case .drop(_, let repository, _, _), .review(_, let repository, _), .confirm(_, let repository, _, _, _):
            repository
        case .dispatch, .setTier, .setParked: nil
        }
    }
}

/// The answer recorded for one request ID, independent of later changes to the queue or accounts.
public enum WorkAnswer: Codable, Equatable, Sendable {
    case started(Decision)
    case waiting(Decision, wait: String)
    case changed(Decision)
    /// What a start would do, read without starting it (S-139).
    case reviewed(DispatchPreview)
    case refused([String])
    case remoteCIOverrideRequired(String)
    case failed(String)
}

/// The agent's manual dispatcher. It holds the first answer to each request in this agent launch,
/// and holds the worker tasks separately from the connections that asked it to start them.
actor Engine {
    private let store: Store
    private let support: URL
    private let home: URL
    private let runner: any ProcessRunner
    private let clock: any CroisquesseinClock
    private let git: Git
    private let identity: EngineIdentity
    private let live: LiveState
    let landingWatch: LandingWatch
    private let onSessionCaptured: (@Sendable () async -> Void)?
    private let onItemClosed: (@Sendable () async -> Void)?
    private var folder: RunFolder?
    private var answers: [UUID: Task<WorkAnswer, Never>] = [:]
    /// The tail of the one line every Board action and remote dispatch waits in, so two starts of
    /// the same item never overlap (S-125).
    private var lastRequest: Task<Void, Never>?
    private var working: [UUID: Task<Bool, Never>] = [:]
    private var stopAnswers: [UUID: Task<String?, Never>] = [:]
    private var stopping = false
    private let sessionStops = RunSessionStops()
    private var sweepTask: Task<Void, Never>?
    private var nextSweep: Date?
    static let sweepInterval: Duration = .seconds(86_400)

    init(
        store: Store, support: URL, home: URL, runner: any ProcessRunner, clock: any CroisquesseinClock,
        git: Git, identity: EngineIdentity, live: LiveState,
        onSessionCaptured: (@Sendable () async -> Void)? = nil,
        onItemClosed: (@Sendable () async -> Void)? = nil
    ) {
        self.store = store
        self.support = support
        self.home = home
        self.runner = runner
        self.clock = clock
        self.git = git
        self.identity = identity
        self.live = live
        self.landingWatch = LandingWatch(
            store: store, git: git, runner: runner, clock: clock, home: home, live: live, onItemClosed: onItemClosed,
            defaultRunName: "run-\(RunFolder.stamp(identity.startedAt))-\(identity.id.uuidString.lowercased())")
        self.onSessionCaptured = onSessionCaptured
        self.onItemClosed = onItemClosed
    }

    private var prepared: [InterruptedLease] = []

    func recover() async throws {
        prepared = try await Recovery(store: store, git: git, clock: clock, support: support, home: home).settle()
    }

    /// Startup settles dead processes first. Only after the work source and
    /// usage ledger are live can a prepared finish be authorized again.
    func resumePrepared(using configured: Dispatcher? = nil) async {
        guard !prepared.isEmpty, !stopping else { return }
        let pending = prepared
        prepared = []
        for lease in pending {
            do {
                if let ticket = lease.running?.ticket {
                    let proof = try await store.observeGate(ticket)
                    switch proof.verdict(permitsPass: true) {
                    case .inconclusive, .pending:
                        prepared.append(lease)
                        continue
                    case .passed, .failed: break
                    }
                }
                let dispatcher: Dispatcher
                if let configured {
                    dispatcher = configured
                } else {
                    let (source, ledger) = await live.dispatchContext
                    guard let ledger, !stopping else { prepared.append(lease); continue }
                    let settings = try await EngineAdapters.Settings(store: store)
                    let loaded = await EngineAdapters.load(settings, home: home, runner: runner, clock: clock)
                    dispatcher = try await self.dispatcher(
                        source: source, ledger: ledger, adapters: Array(loaded.adapters.values), namedRun: lease.run)
                }
                let worker = ItemWorker(
                    dispatcher: dispatcher, git: git, runner: runner, home: home, liveSessions: live.sessions,
                    onSessionCaptured: onSessionCaptured)
                if try await worker.resumeFinish(lease) != nil {
                    await live.itemEnded()
                    await onItemClosed?()
                }
            } catch {
                // Retain the reservation. A refusal cannot authorize a fresh implementation.
                NSLog("Croisquessein kept the prepared finish for %@: %@", lease.item, String(describing: error))
            }
        }
    }

    /// Starts the initial sweep, then uses the service heartbeat to start later sweeps.
    @discardableResult
    func sweepIfDue(at now: Date) -> Task<Void, Never>? {
        guard sweepTask == nil, !stopping, now >= (nextSweep ?? .distantPast) else { return nil }
        nextSweep = now.addingTimeInterval(Self.sweepInterval.timeInterval)
        sweepTask = Task {
            defer { sweepTask = nil }
            do {
                let settings = try await store.runawaySettings()
                await WorktreeSweeper(
                    store: store, git: git, clock: clock, liveSessions: live.sessions,
                    leaseStatus: settings.leaseAdapter(runner: runner, clock: clock, home: home)
                ).sweep()
            } catch {
                NSLog("Croisquessein could not read lease settings for worktree cleanup: %@", String(describing: error))
            }
        }
        return sweepTask
    }

    func perform(_ action: WorkAction, requestID: UUID) async -> WorkAnswer {
        if let previous = answers[requestID] { return await previous.value }
        guard !stopping else { return .refused(["the background service is stopping"]) }
        let task = inLine { await self.apply(action, requestID: requestID) }
        answers[requestID] = task
        return await task.value
    }

    /// Runs `body` after every earlier request in the line has finished.
    private func inLine<Answer: Sendable>(_ body: @escaping @Sendable () async -> Answer) -> Task<Answer, Never> {
        let predecessor = lastRequest
        let task = Task<Answer, Never> {
            _ = await predecessor?.value
            return await body()
        }
        lastRequest = Task { _ = await task.value }
        return task
    }

    /// What a remote dispatch did (S-125).
    enum RemoteStart: Equatable, Sendable {
        /// Started on `account`; its session was launched at `startedAt`.
        case started(item: String, account: Provider, startedAt: Date)
        /// Nothing started, for this safe reason.
        case refused(RemoteDispatchOutcome.Reason)
        /// Nothing started: every account waits only for its canary, and the first runs at `at` (B-22).
        case canaryDue(at: Date)
        /// The store, ledger or service could not take it: nothing started.
        case unavailable
    }

    /// Starts the one item `target` names, in the same line as the Board's own actions (S-125).
    /// The queue is read afresh first; a failed read or a target no current row carries starts
    /// nothing. The item must be eligible and its landing route known and consistent with its
    /// repository's merge queue. `bind` records the resolved item before the start. Account
    /// choice, rules, lease, worktree and launch are local Dispatch's own.
    func startRemote(
        target: String, bind: @escaping @Sendable (QueueItem) async throws -> Void
    ) async -> RemoteStart {
        guard !stopping else { return .unavailable }
        return await inLine { await self.applyRemote(target: target, bind: bind) }.value
    }

    private func applyRemote(
        target: String, bind: @Sendable (QueueItem) async throws -> Void
    ) async -> RemoteStart {
        guard !stopping else { return .unavailable }
        let (source, ledger) = await live.dispatchContext
        let queue = await source.refresh()
        await live.took(queue, from: source)
        guard queue.queueRead.isSet, queue.queueRead.readAt != nil, queue.queueRead.failure == nil else {
            return .refused(.queueUnavailable)
        }
        guard let item = queue.items.first(where: { $0.remoteTarget == target }) else { return .refused(.targetChanged) }
        guard queue.order?.eligible.contains(item.id) == true else {
            return .refused(queue.order?.skip(item.id)?.reasons.contains { $0.kind == .parked } == true ? .parked : .ineligible)
        }
        guard let ledger else { return .unavailable }
        do {
            if let refusal = Self.landingRefusal(item, queues: try await store.mergeQueueSettings()) {
                return .refused(refusal)
            }
            if try await store.liveLease(item: item.id, repository: item.repository) != nil {
                return .refused(.alreadyStarted)
            }
            try await bind(item)
            let settings = try await EngineAdapters.Settings(store: store)
            let loaded = await EngineAdapters.load(settings, home: home, runner: runner, clock: clock)
            let dispatcher = try await dispatcher(
                source: source, ledger: ledger, adapters: Array(loaded.adapters.values), forWork: true)
            switch try await dispatcher.dispatch(item: Tiers.judged(item)) {
            case .started(let dispatched):
                let startedAt = supervise(dispatched, requestID: UUID(), dispatcher: dispatcher, queue: queue.items)
                if let departure = dispatched.departure { await live.recordDeparture(departure) }
                return .started(item: dispatched.item.id, account: dispatched.account, startedAt: startedAt)
            case .waiting(let decision, _):
                if let at = await canaryWait(decision) { return .canaryDue(at: at) }
                return .refused(.noAccount)
            case .refused(let refusals):
                return .refused(Self.reason(refusals))
            }
        } catch {
            return .unavailable
        }
    }

    /// The one route a remote start may take (S-125). A direct push names `origin/master`, which a
    /// repository with a merge queue protects; a queued landing names `merge-queue`. Any other
    /// text is unknown and starts nothing.
    static func landingRefusal(_ item: QueueItem, queues: MergeQueueSettings) -> RemoteDispatchOutcome.Reason? {
        switch item.landing.trimmingCharacters(in: .whitespacesAndNewlines) {
        case LandingCheck.target:
            queues.rows.contains { $0.repository == item.repository } ? .protectedTarget : nil
        case "merge-queue": nil
        default: .unknownLanding
        }
    }

    /// When every account the wait judged is refused only because its canary is due, the earliest
    /// moment the Studio runs one of those canaries (B-22): when its 30-minute floor ends, or now when
    /// none is ahead. Nil for any other wait, or when a canary cannot be read, which a client is told
    /// as `noAccount`.
    private func canaryWait(_ decision: Decision) async -> Date? {
        guard let accounts = decision.inputs?.accounts, Self.waitsOnlyForCanaries(accounts) else { return nil }
        let now = clock.now
        var earliest: Date?
        for account in accounts {
            guard let record = try? await store.canaryRecord(account.provider) else { return nil }
            let last = record.last
            let runs = max(last.map { $0.ranAt.addingTimeInterval(Canary.interval) } ?? now, now)
            earliest = min(earliest ?? runs, runs)
        }
        return earliest
    }

    /// Whether every one of `accounts` is refused for a due canary and nothing else (B-22).
    static func waitsOnlyForCanaries(_ accounts: [AccountInputs]) -> Bool {
        !accounts.isEmpty && accounts.allSatisfy { $0.refusals == [.canaryDue] }
    }

    /// The one safe reason a remote client is told for local Dispatch's refusals, most specific first.
    static func reason(_ refusals: [StartRefusal]) -> RemoteDispatchOutcome.Reason {
        func has(_ test: (StartRefusal) -> Bool) -> Bool { refusals.contains(where: test) }
        if has({ $0 == .parked }) { return .parked }
        if has({ if case .leaseHeld = $0 { true } else { $0 == .followingQueue || $0 == .sweepingWorktree } }) {
            return .alreadyStarted
        }
        if has({ if case .order = $0 { true } else { false } }) { return .ineligible }
        // The checkout's fetched base is not the revision the row was read at.
        if has({ $0 == .brief(.changedBase) || $0 == .brief(.changedScope) }) { return .targetChanged }
        if has({ if case .remoteCISaturated = $0 { true } else { false } }) { return .remoteCISaturated }
        if has({ if case .noCheckout = $0 { true } else if case .noAdapter = $0 { true } else if case .brief = $0 { true } else { false } }) {
            return .notConfigured
        }
        return .noAccount
    }

    /// A retry keeps the original answer and can never stop a later run of the same item.
    func stopSession(item: String, provider: Provider, requestID: UUID) async -> String? {
        if let previous = stopAnswers[requestID] { return await previous.value }
        let sessions = live.sessions
        let stop = cleanStop { await sessions.stop(item: item, provider: provider) }
        let task = Task<String?, Never> {
            switch await stop.value {
            case .stopped: nil
            case .noSession: "no stoppable session for \(item) on \(provider.displayName)"
            case .noExit: "\(item) did not exit during clean stop"
            case .notReleased: "\(item) stopped, but the worker could not finish capture or release its lease"
            }
        }
        stopAnswers[requestID] = task
        return await task.value
    }

    /// Stops the one execution the Mac's Sessions named (S-149), through the same clean stop as a
    /// remote client's. A retry keeps the original answer; an execution that has ended, or that a
    /// replacement session has taken over, is refused and nothing else is stopped.
    func stopSession(execution: String, requestID: UUID) async -> String? {
        if let previous = stopAnswers[requestID] { return await previous.value }
        let sessions = live.sessions
        let stop = cleanStop { await sessions.stop(execution: execution) }
        let task = Task<String?, Never> {
            switch await stop.value {
            case .stopped: nil
            case .noSession: "that session is no longer running"
            case .noExit: "the session did not exit during clean stop"
            case .notReleased: "the session stopped, but its worker could not finish capture or release its lease"
            }
        }
        stopAnswers[requestID] = task
        return await task.value
    }

    /// Stops the one execution a remote client named (S-105), through the same clean stop, capture
    /// and lease release as the Mac's own Stop cleanly. The caller has claimed the request, so a
    /// repeat never reaches here.
    func stopSession(execution: String) async -> CleanStopOutcome {
        let sessions = live.sessions
        return await cleanStop { await sessions.stop(execution: execution) }.value
    }

    /// What became of one clean stop: the session's own stop, then its worker's capture and release.
    enum CleanStopOutcome: Equatable, Sendable {
        case stopped, noSession, noExit, notReleased
    }

    private func cleanStop(
        _ stop: @escaping @Sendable () async -> (id: UUID, report: StopReport)?
    ) -> Task<CleanStopOutcome, Never> {
        let workers = working
        return Task {
            guard let (id, report) = await stop() else { return .noSession }
            guard report.exit != nil else { return .noExit }
            if await workers[id]?.value == false { return .notReleased }
            return .stopped
        }
    }

    /// Let dispatched workers finish capturing and releasing their leases before closing the store.
    func finish() async {
        stopping = true
        await landingWatch.stop()
        sweepTask?.cancel()
        _ = await sweepTask?.value
        _ = await lastRequest?.value
        await sessionStops.stop()
        for task in working.values { _ = await task.value }
    }

    func makeRun(named run: String, request: RunRequest) async throws -> UnattendedRun {
        let (source, ledger) = await live.dispatchContext
        guard let ledger else { throw RunHostError("the usage ledger is unavailable") }
        let settings = try await EngineAdapters.Settings(store: store)
        let loaded = await EngineAdapters.load(settings, home: home, runner: runner, clock: clock)
        let dispatcher = try await dispatcher(
            source: source, ledger: ledger, adapters: Array(loaded.adapters.values), namedRun: run)
        return UnattendedRun(
            dispatcher: dispatcher, git: git, bound: request.bound, runner: runner, home: home,
            mode: request.mode, liveSessions: live.sessions, landingWatch: landingWatch,
            onSessionCaptured: onSessionCaptured, onItemClosed: onItemClosed, scope: request.scope)
    }

    func bestAccount(in queue: QueueState, using ledger: Ledger) async -> Provider? {
        guard let eligible = queue.order?.eligible, !eligible.isEmpty else { return nil }
        let byID = Dictionary(queue.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let items = eligible.compactMap { byID[$0] }
        do {
            let dispatcher = try await dispatcher(source: nil, ledger: ledger, adapters: [])
            return try await dispatcher.bestAccount(next: items)
        } catch {
            return nil
        }
    }

    private func apply(_ action: WorkAction, requestID: UUID) async -> WorkAnswer {
        let (source, ledger) = await live.dispatchContext
        let queue: QueueState
        switch action {
        case .review, .confirm:
            // S-139: a review and its confirmation each read the row afresh, so the review shows
            // the current revision and a confirmation sees any change since.
            queue = await source.refresh()
            await live.took(queue, from: source)
            guard queue.queueRead.isSet, queue.queueRead.readAt != nil, queue.queueRead.failure == nil else {
                return .refused(["the queue could not be read; nothing was started"])
            }
        case .dispatch, .drop, .setTier, .setParked:
            queue = await source.state
        }
        let matches = queue.items.filter { $0.id == action.item }
        guard let first = matches.first else {
            return .refused(["\(action.item) is not in the queue"])
        }
        let item: QueueItem
        if let repository = action.repository {
            // Two projects may show the same number: only the row in the named repository is meant.
            guard let named = matches.first(where: { $0.repository == repository }) else {
                return .refused(["\(action.item) is not in the queue for \(repository)"])
            }
            item = named
        } else {
            item = first
        }
        guard let ledger else { return .failed("the usage ledger is unavailable") }
        do {
            let adapters: [any AgentAdapter]
            switch action {
            case .dispatch, .drop, .review, .confirm:
                let settings = try await EngineAdapters.Settings(store: store)
                let loaded = await EngineAdapters.load(settings, home: home, runner: runner, clock: clock)
                adapters = Array(loaded.adapters.values)
            case .setTier, .setParked:
                adapters = []
            }
            let dispatcher = try await dispatcher(source: source, ledger: ledger, adapters: adapters, forWork: true)
            let result: DispatchResult
            switch action {
            case .dispatch:
                result = try await dispatcher.dispatch(item: Tiers.judged(item))
            case .drop(_, _, let account, let overridingRemoteCI):
                let tiers = try await store.accountTiers()
                switch try await Tiers.dispatchByHand(
                    Tiers.judged(item), to: account, through: dispatcher, tiers: tiers,
                    overridingRemoteCI: overridingRemoteCI == true
                ) {
                case .asked(let asked): result = asked
                case .refused(let refusal): return .refused([refusal.description])
                }
            case .setTier(_, let tier):
                return .changed(try await dispatcher.setTier(item, to: tier))
            case .setParked(_, let parked):
                return .changed(try await dispatcher.setParked(item, parked))
            case .review(_, _, let account):
                let tiers = account == nil ? nil : try await store.accountTiers()
                return .reviewed(try await dispatcher.preview(item: Tiers.judged(item), account: account, tiers: tiers))
            case .confirm(_, _, let account, let review, let overridingRemoteCI):
                let tiers = account == nil ? nil : try await store.accountTiers()
                result = try await dispatcher.confirm(
                    item: Tiers.judged(item), account: account, review: review, tiers: tiers,
                    overridingRemoteCI: overridingRemoteCI == true)
            }
            switch result {
            case .refused(let refusals):
                if case .drop = action, refusals.count == 1,
                   case .remoteCISaturated(let reason, _) = refusals[0] {
                    return .remoteCIOverrideRequired(reason)
                }
                return .refused(refusals.map(\.description))
            case .waiting(let decision, let wait):
                return .waiting(decision, wait: wait.description)
            case .started(let dispatched):
                supervise(dispatched, requestID: requestID, dispatcher: dispatcher, queue: queue.items)
                if let departure = dispatched.departure { await live.recordDeparture(departure) }
                return .started(dispatched.decision)
            }
        } catch {
            return .failed(String(describing: error))
        }
    }

    private func dispatcher(
        source: WorkSource?, ledger: Ledger, adapters: [any AgentAdapter], forWork: Bool = false,
        namedRun: String? = nil
    ) async throws -> Dispatcher {
        let worktreeSettings = try await store.worktreeSettings()
        let checkouts = try await store.checkoutSettings()
        let tiers = try await store.accountTiers()
        let runFolder: RunFolder
        if let folder, namedRun == nil {
            runFolder = folder
        } else {
            let capture = try await store.captureSettings()
            let root = capture.runsRoot(support: support, home: home)
            let name = namedRun ?? "run-\(RunFolder.stamp(identity.startedAt))-\(identity.id.uuidString.lowercased())"
            runFolder = RunFolder(url: root.appendingPathComponent(name, isDirectory: true))
            if forWork { folder = runFolder }
        }
        return Dispatcher(
            store: store, ledger: ledger, workSource: source,
            worktrees: WorktreeManager(
                git: git, store: store, root: worktreeSettings.rootFolder(support: support, home: home), clock: clock),
            adapters: adapters, checkout: checkouts.resolver(home: home), runFolder: runFolder, clock: clock,
            allowsTier: Tiers.rule(tiers), remoteCIState: { [live] in await live.remoteCIState })
    }

    /// Hands `dispatched` to its worker and returns the moment its session counts as launched.
    @discardableResult
    private func supervise(
        _ dispatched: Dispatched, requestID: UUID, dispatcher: Dispatcher, queue: [QueueItem]
    ) -> Date {
        let worker = ItemWorker(
            dispatcher: dispatcher, git: git, runner: runner, home: home, liveSessions: live.sessions,
            onSessionCaptured: onSessionCaptured)
        let startedAt = clock.now
        working[requestID] = Task {
            defer { working[requestID] = nil }
            let finished: Bool
            do {
                _ = try await worker.work(
                    dispatched, startedAt: startedAt, queue: queue, liveID: requestID, stopControl: sessionStops)
                finished = true
            } catch {
                // An error before capture began can leave the CLI running. Use its normal clean stop.
                if let adapter = dispatcher.adapters[dispatched.account] { await adapter.stop(dispatched.session) }
                finished = false
                NSLog("Croisquessein could not finish item %@: %@", dispatched.item.id, String(describing: error))
            }
            await live.itemEnded()
            await landingWatch.wake()
            await onItemClosed?()
            return finished
        }
        return startedAt
    }
}
