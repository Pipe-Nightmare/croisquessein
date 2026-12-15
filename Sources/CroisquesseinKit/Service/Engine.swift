import Foundation

/// The operations sent by a board card or an account drop. The service resolves each ID in its
/// own work source. A drop also names the repository the client saw on the card.
public enum WorkAction: Codable, Equatable, Sendable {
    case dispatch(item: String)
    case drop(item: String, repository: String, account: Provider, overridingRemoteCI: Bool? = nil)
    case setTier(item: String, tier: Int)
    case setParked(item: String, parked: Bool)

    var item: String {
        switch self {
        case .dispatch(let item), .drop(let item, _, _, _), .setTier(let item, _), .setParked(let item, _): item
        }
    }
}

/// The answer recorded for one request ID, independent of later changes to the queue or accounts.
public enum WorkAnswer: Codable, Equatable, Sendable {
    case started(Decision)
    case waiting(Decision, wait: String)
    case changed(Decision)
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
    private var lastRequest: Task<WorkAnswer, Never>?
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
        let predecessor = lastRequest
        let task = Task {
            _ = await predecessor?.value
            return await apply(action, requestID: requestID)
        }
        answers[requestID] = task
        lastRequest = task
        return await task.value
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
            onSessionCaptured: onSessionCaptured, onItemClosed: onItemClosed)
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
        let queue = await source.state
        guard let item = queue.items.first(where: { $0.id == action.item }) else {
            return .refused(["\(action.item) is not in the queue"])
        }
        if case .drop(_, let repository, _, _) = action, item.repository != repository {
            return .refused(["\(action.item) is not in the queue for \(repository)"])
        }
        guard let ledger else { return .failed("the usage ledger is unavailable") }
        do {
            let adapters: [any AgentAdapter]
            switch action {
            case .dispatch, .drop:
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

    private func supervise(_ dispatched: Dispatched, requestID: UUID, dispatcher: Dispatcher, queue: [QueueItem]) {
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
    }
}
