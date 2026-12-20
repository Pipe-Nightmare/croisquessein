import CroisquesseinRemote
import Darwin
import Foundation

/// The long-lived owner of engine state (D-06). It runs in the background agent, owns the store
/// (S-08) and every later engine part, and answers clients; it keeps going with no client
/// connected. The app holds only a `ServiceClient`. Tests run it in-process through
/// `InProcessServiceConnection`.
public actor RunService {
    /// How often the service counts a heartbeat.
    public static let heartbeatInterval: Duration = .seconds(30)

    public nonisolated let engine: EngineIdentity
    private let clock: any CroisquesseinClock
    private let store: Store?
    private var storeStatus: StoreStatus
    private var heartbeats = 0
    private var lastHeartbeat: Date
    private var beating: Task<Void, Never>?
    private var starting: Task<Void, Never>?
    private var stopping = false
    private let fileEvents: (any FileEvents)?
    private let home: URL
    private let processRunner: any ProcessRunner
    private var canaryRuns: [Provider: Task<CanaryCheck, any Error>] = [:]
    /// Each due canary the 30-minute floor held, waiting for its floor (B-21).
    private var heldCanaries: [Provider: Task<Void, Never>] = [:]
    private var pipeline: ConfigPipeline?
    private let live: LiveState
    private let checkouts: CheckoutValidator
    private let workEngine: Engine?
    private let runHost: RunHost?
    private let humanAnswers: HumanAnswers?
    private let improvements: ImprovementHost?
    private let notificationHost: NotificationHost?
    /// Remote dispatch claims under way in this process, by client and request (S-125). An
    /// unsettled claim not listed here was interrupted, and is settled from its evidence.
    private var dispatching: Set<String> = []

    /// Opens the store in `folder`. A store that cannot be opened is kept as a visible status,
    /// never hidden: every client reads it in `state.accounts.store`. With `fileEvents`, a set
    /// config source is watched and re-rendered once it settles (S-14), its targets resolved
    /// against `home`. The work-source commands run through `processRunner` in `home` (S-77). A checkout set in
    /// Settings is checked with `checkoutGit`, by default the system git with `home` (S-80).
    public init(
        folder: URL, clock: any CroisquesseinClock = SystemClock(), processID: Int32 = getpid(),
        fileEvents: (any FileEvents)? = nil, home: URL = FileManager.default.homeDirectoryForCurrentUser,
        processRunner: any ProcessRunner = SystemProcessRunner(), checkoutGit: Git? = nil,
        keepAwake: (@Sendable () throws -> (@Sendable () -> Void))? = nil,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.clock = clock
        self.fileEvents = fileEvents
        self.home = home
        self.processRunner = processRunner
        let git = checkoutGit ?? Git(environment: Git.environment(home: home))
        checkouts = CheckoutValidator(git: git, home: home)
        let live = LiveState(runner: processRunner, clock: clock, home: home, sessions: LiveSessions(git: git))
        self.live = live
        let now = clock.now
        let identity = EngineIdentity(processID: processID, startedAt: now)
        engine = identity
        lastHeartbeat = now
        do {
            let opened = try Store(folder: folder)
            store = opened
            let improvements = ImprovementHost(store: opened, clock: clock)
            self.improvements = improvements
            let work = Engine(
                store: opened, support: folder, home: home, runner: processRunner, clock: clock,
                git: git, identity: identity, live: live,
                onSessionCaptured: { await improvements.sessionCaptured() },
                onItemClosed: { await improvements.itemClosed() })
            workEngine = work
            let notifications = NotificationHost(store: opened, clock: clock, calendar: calendar)
            notificationHost = notifications
            runHost = RunHost(
                store: opened, clock: clock, acquireAssertion: keepAwake ?? SystemRunWakeAssertion.acquire,
                onRunFinished: { runID in await notifications.recordRunFinished(id: runID) }
            ) {
                try await work.makeRun(named: $0, request: $1)
            }
            let discussions = QuestionDiscussions(
                store: opened, clock: clock, folder: folder.appendingPathComponent("Discussions", isDirectory: true),
                accounts: { [processRunner] in
                    let settings = try await EngineAdapters.Settings(store: opened)
                    let loaded = await EngineAdapters.load(settings, home: home, runner: processRunner, clock: clock)
                    let order = try await opened.accountOrder()
                    return QuestionDiscussions.Accounts(
                        adapters: loaded.adapters, unavailable: loaded.unavailable,
                        order: Provider.allCases.sorted { order.place($0) < order.place($1) }, grace: settings.stop.grace)
                },
                eligibility: { provider in await Self.eligibility(of: provider, live: live, store: opened) })
            humanAnswers = HumanAnswers(
                store: opened, git: git, runner: processRunner, clock: clock, home: home, discussions: discussions)
            storeStatus = .open
        } catch let StoreError.newerDatabase(found, supported) {
            store = nil
            workEngine = nil
            runHost = nil
            humanAnswers = nil
            improvements = nil
            notificationHost = nil
            storeStatus = .newerDatabase(found: found, supported: supported)
        } catch {
            store = nil
            workEngine = nil
            runHost = nil
            humanAnswers = nil
            improvements = nil
            notificationHost = nil
            storeStatus = .failed(String(describing: error))
        }
    }

    /// Starts counting heartbeats on the clock, watching the config source, reading the queue
    /// (S-77), the usage sources and the remote CI command (S-78), once.
    public func start() async {
        if let starting { return await starting.value }
        guard beating == nil, !stopping else { return }
        let task = Task { await startParts() }
        starting = task
        await task.value
        starting = nil
    }

    private func startParts() async {
        if let workEngine {
            do {
                try await workEngine.recover()
                storeStatus = .open
            } catch {
                let reason = "startup recovery could not finish: \(error)"
                storeStatus = .failed(reason)
                NSLog("Croisquessein %@", reason)
                return
            }
        }
        guard !stopping else { return }
        await restartConfigPipeline()
        if let store, storeStatus == .open, let settings = try? await store.workSourceSettings() {
            await live.update(settings)
        }
        if let store, storeStatus == .open {
            if let usage = try? await store.usageSettings() { await live.updateUsage(usage, store: store) }
            if let remoteCI = try? await store.remoteCISettings() { await live.updateRemoteCI(remoteCI) }
        }
        await live.start()
        guard !stopping else { return }
        if storeStatus == .open {
            await improvements?.refresh()
            await notificationHost?.load()
            await workEngine?.resumePrepared()
            await runHost?.restore()
            await evaluateNotifications()
        }
        await workEngine?.sweepIfDue(at: clock.now)
        if storeStatus == .open { await workEngine?.landingWatch.start() }
        let clock = clock
        beating = Task { [weak self] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: Self.heartbeatInterval) } catch { return }
                await self?.beat(at: clock.now)
            }
        }
    }

    /// Internal dispatch only. Clients cannot submit commands or manufacture gate evidence.
    func verify(_ gate: DirectGate) async throws -> (GateEvidence, GateVerdict) {
        await start()
        guard let store, storeStatus == .open, !stopping else { throw Store.GateError.unavailable }
        return try await ItemWorker.verify(gate, store: store)
    }

    /// Stops the heartbeat and closes the store.
    public func stop() async {
        guard !stopping else { return }
        stopping = true
        await starting?.value
        beating?.cancel()
        beating = nil
        let held = heldCanaries.values
        held.forEach { $0.cancel() }
        for task in held { await task.value }
        await humanAnswers?.stopDiscussions()
        async let finishingRun: Void? = runHost?.finish()
        async let finishingManual: Void? = workEngine?.finish()
        _ = await (finishingRun, finishingManual)
        await live.stop()
        await pipeline?.stop()
        pipeline = nil
        await store?.close()
    }

    /// Counts a heartbeat and lets the live state read the ledger when it is due (S-78).
    private func beat(at date: Date) async {
        heartbeats += 1
        lastHeartbeat = date
        await live.tick()
        await workEngine?.resumePrepared()
        await workEngine?.sweepIfDue(at: date)
        if storeStatus == .open { await evaluateNotifications() }
    }

    /// Applies `request` and answers with the state after it.
    public func handle(_ request: ServiceRequest) async -> ServiceResponse {
        // The listener may receive work before the initial startup task reaches this actor.
        // Both dispatch paths must cross the same startup boundary as a restored schedule.
        switch request {
        case .work, .runControl, .answerCheckpoint, .inboxAction, .markImprovementLanded:
            await start()
        default:
            await starting?.value
        }
        if stopping {
            let reason = "the background service is stopping"
            if case .work = request { return .work(.refused([reason])) }
            return .refused(reason)
        }
        if case .setRunawaySettings(let settings) = request, !settings.refusals.isEmpty { // S-81: stores nothing
            return .refused(settings.refusals.map(\.reason).joined(separator: "; "))
        }
        if case .work(let action, let requestID) = request {
            guard let workEngine, storeStatus == .open else {
                return .work(.failed("the background service's store is unavailable"))
            }
            return .work(await workEngine.perform(action, requestID: requestID))
        }
        if case .runControl(let action, let requestID) = request {
            guard let runHost, storeStatus == .open else {
                return .refused("the background service's store is unavailable")
            }
            if let reason = await runHost.perform(action, requestID: requestID) { return .refused(reason) }
            return .state(await state())
        }
        if case .answerCheckpoint(let run, let number, let answer, let requestID) = request {
            guard let runHost, storeStatus == .open else {
                return .refused("the background service's store is unavailable")
            }
            if let reason = await runHost.answerCheckpoint(
                run: run, number: number, answer: answer, requestID: requestID
            ) {
                return .refused(reason)
            }
            return .state(await state())
        }
        if case .inboxAction(let action, let entryID, let requestID) = request {
            guard let humanAnswers, storeStatus == .open else {
                return .refused("the background service's store is unavailable")
            }
            let queue = await live.queueState
            switch await humanAnswers.perform(action, entryID: entryID, queue: queue, requestID: requestID) {
            case .ok(let answer):
                if case .acceptCandidate = action { await improvements?.refresh() }
                return .inboxAction(answer)
            case .refused(let reason): return .refused(reason)
            }
        }
        if case .markImprovementLanded(let fingerprint, let requestID) = request {
            guard let improvements, storeStatus == .open else {
                return .refused("the background service's store is unavailable")
            }
            switch await improvements.markLanded(fingerprint: fingerprint, requestID: requestID) {
            case .ok(let marked): return .markImprovementLanded(marked)
            case .refused(let reason): return .refused(reason)
            }
        }
        if case .notifications = request {
            guard let notificationHost, storeStatus == .open else {
                return .refused("the background service's store is unavailable")
            }
            await evaluateNotifications()
            return .notifications(await notificationHost.state())
        }
        if case .markNotificationsPosted(let ids) = request {
            guard let notificationHost, storeStatus == .open else {
                return .refused("the background service's store is unavailable")
            }
            return .notifications(await notificationHost.markPosted(ids))
        }
        if case .replay(let run, let settings) = request {
            guard let store, storeStatus == .open else {
                return .refused("the background service's store is unavailable")
            }
            // S-151: the log as stored, judged by the developer command's engine; nothing is written.
            do {
                let decisions = try await store.decisions().filter { $0.run == run }
                return .replay(Replay.compare(decisions, settings: settings))
            } catch {
                return .refused("the decision log could not be read: \(error)")
            }
        }
        if case .stopSession(let item, let provider, let requestID) = request {
            guard let workEngine, storeStatus == .open else {
                return .refused("the background service's store is unavailable")
            }
            if let reason = await workEngine.stopSession(item: item, provider: provider, requestID: requestID) {
                return .refused(reason)
            }
            return .state(await state())
        }
        if case .stopExecution(let execution, let requestID) = request {
            guard let workEngine, storeStatus == .open else {
                return .refused("the background service's store is unavailable")
            }
            if let reason = await workEngine.stopSession(execution: execution, requestID: requestID) {
                return .refused(reason)
            }
            return .state(await state())
        }
        var refusal: String?
        if let store, storeStatus == .open {
            do {
                switch request {
                case .state, .snapshot, .work, .stopSession, .stopExecution, .runControl, .answerCheckpoint, .inboxAction,
                     .markImprovementLanded, .notifications, .markNotificationsPosted, .replay: break
                case .setPaused(let provider, let paused): try await store.setPaused(paused, for: provider)
                case .setAccountRule(let provider, let rule, let limits):
                    let before = try await store.updateAccountRule(rule, limits: limits, for: provider)
                    if let limits { AccountLog.log(AccountLog.rules(provider, from: before, to: (rule, limits))) }
                    await live.rulesChanged() // S-153: the cards' eligibility follows at once
                case .runCanary(let provider):
                    let result = try await runCanary(provider, store: store)
                    AccountLog.log(AccountLog.canary(provider, result))
                case .setCLISearchPath(let path): try await store.setCLISearchPath(path)
                case .setConfigSettings(let settings):
                    try await store.setConfigSettings(settings)
                    if beating != nil { await restartConfigPipeline() } // S-14
                case .renderConfig:
                    await pipeline?.render()
                    refusal = await pipeline?.lastError
                    if refusal == nil { await improvements?.refresh() }
                case .runCanaries: try await runCanaries(store: store, dueOnly: false)
                case .setWorkSourceSettings(let settings):
                    try await store.setWorkSourceSettings(settings)
                    await live.update(settings) // S-77: read again once started
                case .setLoginSettings(let settings): try await store.setLoginSettings(settings)
                case .setWorktreeSettings(let settings): try await store.setWorktreeSettings(settings)
                case .setStopSettings(let settings): try await store.setStopSettings(settings)
                case .setEnvironmentSettings(let settings): try await store.setEnvironmentSettings(settings)
                case .setRemoteCISettings(let settings):
                    try await store.setRemoteCISettings(settings)
                    await live.updateRemoteCI(settings) // S-78: read at once once started
                case .setUsageSettings(let settings):
                    try await store.setUsageSettings(settings)
                    await live.updateUsage(settings, store: store) // S-78
                case .setAccountRules(let rules):
                    try await store.setAccountRules(rules)
                    await live.rulesChanged()
                case .setCaptureSettings(let settings): try await store.setCaptureSettings(settings)
                case .setPromptSettings(let settings): try await store.setPromptSettings(settings)
                case .setOutcomeSettings(let settings):
                    try await store.setOutcomeSettings(settings)
                    await workEngine?.landingWatch.wake()
                case .setMergeQueueSettings(let settings):
                    do {
                        try await store.setMergeQueueSettings(settings)
                        await workEngine?.landingWatch.wake(refreshQueue: true)
                    } catch let reason as MergeQueueSettings.Refusal {
                        refusal = reason.description
                    }
                case .setAccountOrder(let order): try await store.setAccountOrder(order)
                case .setResumeSettings(let settings): try await store.setResumeSettings(settings)
                case .setWorkerPoolSettings(let settings): try await store.setWorkerPoolSettings(settings)
                case .setWorkerSettings(let settings): try await store.setWorkerSettings(settings)
                case .setHeldSettings(let settings): try await store.setHeldSettings(settings)
                case .setRunawaySettings(let settings): // S-81: each account's limits stay as stored
                    try await store.updateRunawayRules(settings)
                case .setCheckout(let repository, let folder): // S-80
                    let settings = try await store.checkoutSettings()
                    if folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        try await store.setCheckoutSettings(settings.removing(repository))
                    } else {
                        switch await checkouts.validate(repository: repository, folder: folder) {
                        case .success(let checkout): try await store.setCheckoutSettings(settings.setting(checkout))
                        case .failure(let reason): refusal = reason.description
                        }
                    }
                case .setImprovementSettings(let settings):
                    try await store.setImprovementSettings(settings)
                    await improvements?.refresh()
                case .setNotificationSettings(let settings):
                    if let notificationHost {
                        try await notificationHost.updateSettings(settings)
                    } else {
                        try await store.setNotificationSettings(settings)
                    }
                }
            } catch {
                storeStatus = .failed(String(describing: error))
            }
        }
        if let refusal { return .refused(refusal) }
        if request == .snapshot { return .snapshot(await snapshot()) }
        return .state(await state())
    }

    /// Applies one authenticated remote client's action (S-104). The client and request ID are
    /// claimed durably before any effect, so a repeated delivery, from a reconnect or a relaunch,
    /// returns the first result and changes nothing. A pause or resume goes through the same
    /// `setPaused` as the Studio's own card; a stop through the same clean stop as its Sessions
    /// view, for the one execution named (S-105). The record and the log name the client, action,
    /// target and result, never a credential.
    func remoteAction(_ request: RemoteActionRequest, client: UUID) async -> RemoteActionReceipt.Result {
        if case .dispatch = request.action { return await remoteDispatch(request, client: client).result }
        await starting?.value
        guard let store, storeStatus == .open, !stopping else { return .unavailable }
        do {
            if let existing = try await store.claimRemoteAction(client: client, request: request, at: clock.now) {
                guard existing.action == request.action else { return .conflict }
                return existing.result ?? .pending
            }
        } catch {
            return .unavailable
        }
        let result: RemoteActionReceipt.Result
        switch request.action {
        case .setPaused(let account, let paused):
            if let provider = Provider(rawValue: account.rawValue) {
                if case .refused = await handle(.setPaused(provider, paused: paused)) {
                    result = .unavailable
                } else {
                    result = storeStatus == .open ? .applied : .unavailable
                }
            } else {
                result = .unlisted
            }
        case .stop(let execution):
            result = switch await workEngine?.stopSession(execution: execution) {
            case .stopped: .applied
            case .noSession: .refused
            case .noExit, .notReleased: .failed
            case nil: .unavailable
            }
        case .dispatch:
            result = .unlisted // answered above
        }
        // A result that cannot be written leaves the claim pending: a repeat still applies nothing.
        try? await store.settleRemoteAction(client: client, request: request.id, result: result)
        AccountLog.log(AccountLog.remote(request.action, client: client, request: request.id, result: result))
        return result
    }

    /// Starts the one Board item a remote client named by its target (S-125). The client and
    /// request are claimed durably first, so a repeat, after a lost reply or a relaunch, answers
    /// from the record and never starts a second worker. Any claim left unsettled by an
    /// interruption is settled from the item's lease before another start is tried. The start
    /// itself waits in line with the Board's own actions and goes through local Dispatch.
    func remoteDispatch(
        _ request: RemoteActionRequest, client: UUID
    ) async -> (result: RemoteActionReceipt.Result, dispatch: RemoteDispatchOutcome?) {
        guard case .dispatch(let target) = request.action else { return (.unlisted, nil) }
        await starting?.value
        guard let store, let workEngine, storeStatus == .open, !stopping else { return (.unavailable, nil) }
        // Listed before the claim, so a second delivery racing this one reads it as under way.
        let key = Self.dispatchKey(client: client, request: request.id)
        let mine = dispatching.insert(key).inserted
        defer { if mine { dispatching.remove(key) } }
        do {
            if let existing = try await store.claimRemoteAction(client: client, request: request, at: clock.now) {
                guard existing.action == request.action else { return (.conflict, nil) }
                if let result = existing.result { return (result, existing.dispatch) }
                guard mine else { return (.pending, nil) }
                return await settleInterrupted(existing, store: store)
            }
            guard mine else { return (.pending, nil) }
            for record in try await store.unsettledRemoteDispatches()
            where !dispatching.contains(Self.dispatchKey(client: record.client, request: record.request)) {
                _ = await settleInterrupted(record, store: store)
            }
        } catch {
            return (.unavailable, nil)
        }
        let answer: (result: RemoteActionReceipt.Result, dispatch: RemoteDispatchOutcome?)
        switch await workEngine.startRemote(target: target, bind: { item in
            try await store.bindRemoteDispatch(
                client: client, request: request.id, item: item.id, repository: item.repository)
        }) {
        case .started(let item, let account, let startedAt):
            answer = (.applied, RemoteDispatchOutcome(
                account: RemoteSessionsState.Account(rawValue: account.rawValue),
                execution: RemoteSessionsState.execution(item: item, provider: account, startedAt: startedAt)))
        case .refused(let reason): answer = (.refused, RemoteDispatchOutcome(reason: reason))
        case .canaryDue(let at): answer = (.refused, RemoteDispatchOutcome(reason: .canaryDue, canaryAt: at))
        case .unavailable: answer = (.unavailable, nil)
        }
        // A result that cannot be written leaves the claim unsettled: a repeat settles it from the
        // item's lease and starts nothing.
        try? await store.settleRemoteAction(
            client: client, request: request.id, result: answer.result, dispatch: answer.dispatch)
        AccountLog.log(AccountLog.remote(request.action, client: client, request: request.id, result: answer.result))
        return answer
    }

    private static func dispatchKey(client: UUID, request: UUID) -> String {
        "\(client.uuidString)/\(request.uuidString)"
    }

    /// Settles a dispatch claim this process is not running, from evidence only: a lease taken for
    /// its item since the claim means it started; no binding, or no such lease, means it did not.
    /// It never starts anything. A store that cannot be read leaves the claim pending.
    private func settleInterrupted(
        _ record: RemoteActionRecord, store: Store
    ) async -> (result: RemoteActionReceipt.Result, dispatch: RemoteDispatchOutcome?) {
        var answer: (result: RemoteActionReceipt.Result, dispatch: RemoteDispatchOutcome?) =
            (.failed, RemoteDispatchOutcome(reason: .interrupted))
        do {
            if let item = record.item, let repository = record.repository,
               let lease = try await store.leases(item: item, repository: repository, since: record.claimedAt).first {
                let sessions = await live.sessions.state.sessions.filter { $0.status != .finished }
                let executions = RemoteSessionsState.executions(sessions)
                let index = sessions.firstIndex {
                    $0.item == item && $0.provider == lease.account && ($0.startedAt ?? .distantPast) >= lease.takenAt
                }
                answer = (.applied, RemoteDispatchOutcome(
                    account: RemoteSessionsState.Account(rawValue: lease.account.rawValue),
                    execution: index.map { executions[$0] }))
            }
            try await store.settleRemoteAction(
                client: record.client, request: record.request, result: answer.result, dispatch: answer.dispatch)
        } catch {
            return (.pending, nil)
        }
        AccountLog.log(AccountLog.remote(record.action, client: record.client, request: record.request,
                                         result: answer.result))
        return answer
    }

    /// `client`'s own recent remote stops and their recorded results (S-105). Empty when the
    /// store cannot be read: a read never invents an outcome.
    func remoteStops(client: UUID) async -> [RemoteSessionsState.StopReceipt] {
        guard let store, storeStatus == .open else { return [] }
        return (try? await store.remoteStops(client: client)) ?? []
    }

    /// `client`'s own recent remote dispatches and their recorded outcomes (S-126). Empty when the
    /// store cannot be read: a read never invents an outcome.
    func remoteDispatches(client: UUID) async -> [RemoteSessionsState.DispatchReceipt] {
        guard let store, storeStatus == .open else { return [] }
        return (try? await store.remoteDispatches(client: client)) ?? []
    }

    /// The executions remote clients dispatched, newest first, with the Studio's evidence for each
    /// (S-127): the same for every enrolled reader. Empty when the store cannot be read: a read never
    /// invents an outcome.
    func followedExecutions() async -> [FollowedExecution] {
        guard let store, storeStatus == .open else { return [] }
        return (try? await store.followedExecutions()) ?? []
    }

    /// Decodes a request, applies it and encodes the answer: what a connection carries.
    public func handle(wire request: Data) async -> Data {
        let response: ServiceResponse
        do {
            response = await handle(try ServiceWire.decode(ServiceRequest.self, from: request))
        } catch {
            response = .refused("unreadable request: \(error)")
        }
        // Encoding these value types cannot fail; an empty answer reads as a broken connection.
        return (try? ServiceWire.encode(response)) ?? Data()
    }

    /// The config pipeline, or nil when no source is set.
    public func configPipeline() -> ConfigPipeline? {
        pipeline
    }

    /// Replaces the config pipeline with one for the stored settings (S-14).
    private func restartConfigPipeline() async {
        await pipeline?.stop()
        pipeline = nil
        guard let store, storeStatus == .open,
              let settings = try? await store.configSettings(), settings.source() != nil else { return }
        let next = ConfigPipeline(
            settings: settings, home: home, store: store, clock: clock, events: fileEvents,
            commits: GitSourceCommitReader(git: Git(environment: Git.environment(home: home))),
            didSettleRender: { [weak self] in await self?.runCanariesAfterRender() })
        // Even if a folder cannot be watched, a manual render can report the source's state.
        pipeline = next
        try? await next.start()
        await next.renderIfUndigested()
        await scheduleHeldCanaries()
    }

    private func runCanariesAfterRender() async {
        guard let store, storeStatus == .open else { return }
        do {
            try await runCanaries(store: store, dueOnly: true)
        } catch {
            storeStatus = .failed(String(describing: error))
        }
        await scheduleHeldCanaries()
        if storeStatus == .open { await improvements?.refresh() }
    }

    /// Gives each due canary a run when its 30-minute floor ends (B-21). A settled render makes a
    /// tool due and runs its canary at once, unless the tool's last canary started under 30 minutes
    /// ago; nothing else asked again, so the tool took no work until some later render fell after
    /// the floor. Now it waits for the floor and no longer. A due canary with no floor ahead runs
    /// at once, as after a restart. Only with a config source set.
    private func scheduleHeldCanaries() async {
        guard !stopping, pipeline != nil, let store, storeStatus == .open else { return }
        for provider in Provider.allCases where heldCanaries[provider] == nil {
            guard let record = try? await store.canaryRecord(provider), record.due, record.expected != nil,
                  record.target?.written != false else { continue }
            let floor = record.last.map { $0.ranAt.addingTimeInterval(Canary.interval) } ?? clock.now
            let clock = clock
            heldCanaries[provider] = Task { [weak self] in
                do { try await clock.sleep(until: floor) } catch { return }
                await self?.runHeldCanary(provider)
            }
        }
    }

    private func runHeldCanary(_ provider: Provider) async {
        var check: CanaryCheck?
        if !stopping, let store, storeStatus == .open {
            do {
                if try await store.canaryRecord(provider).due {
                    check = try await runCanary(provider, store: store)
                    check.map { AccountLog.log(AccountLog.canary(provider, $0)) }
                }
            } catch {
                storeStatus = .failed(String(describing: error))
            }
        }
        heldCanaries[provider] = nil
        // Another canary started meanwhile, so the floor moved: wait for that one's.
        if case .reused = check { await scheduleHeldCanaries() }
    }

    /// For tests: whether `provider` has a held canary waiting for its floor.
    package func heldCanaryWaiting(_ provider: Provider) -> Bool {
        heldCanaries[provider] != nil
    }

    /// For tests: returns once `provider`'s held canary, if any, has run.
    package func heldCanaryFinished(_ provider: Provider) async {
        await heldCanaries[provider]?.value
    }

    private func runCanaries(store: Store, dueOnly: Bool) async throws {
        for provider in Provider.allCases {
            if dueOnly, try await !store.canaryRecord(provider).due { continue }
            _ = try await runCanary(provider, store: store)
        }
    }

    /// A card and Config can ask for the same account at once. Share that account's check
    /// before reading settings or locating its CLI, and keep other accounts independent.
    private func runCanary(_ provider: Provider, store: Store) async throws -> CanaryCheck {
        if let running = canaryRuns[provider] { return try await running.value }
        let task = Task { try await self.performCanary(provider, store: store) }
        canaryRuns[provider] = task
        defer { canaryRuns[provider] = nil }
        return try await task.value
    }

    private func performCanary(_ provider: Provider, store: Store) async throws -> CanaryCheck {
        let record = try await store.canaryRecord(provider)
        guard record.expected != nil, record.target?.written != false else { return .notRendered }
        if let last = record.last, clock.now < last.ranAt.addingTimeInterval(Canary.interval) {
            return .reused(last)
        }
        let settings = try await EngineAdapters.Settings(store: store)
        let resolved = await EngineAdapters.load(
            settings, home: home, runner: processRunner, clock: clock, providers: [provider])
        let checker = CanaryChecker(
            store: store, clock: clock, adapters: Array(resolved.adapters.values), unavailable: resolved.unavailable)
        return try await checker.check(provider)
    }

    /// Whether `provider` may take a discussion turn now (S-145): the checks dispatch uses, from the
    /// ledger once it runs, else the account's pause and canary from the store.
    private static func eligibility(of provider: Provider, live: LiveState, store: Store) async -> Eligibility {
        if let ledger = await live.dispatchContext.1 { return await ledger.accountEligibility(for: provider) }
        do {
            let paused = try await store.accounts().first { $0.provider == provider }?.paused ?? false
            let canary = try await store.canaryRecord(provider).eligibility
            return Eligibility.decide(paused: paused, canary: canary, usage: .eligible)
        } catch {
            return Eligibility([.unreadable("\(error)")])
        }
    }

    /// Waits until no discussion reply is on its way (S-145), for tests and demonstrations.
    package func discussionsSettled() async {
        await humanAnswers?.discussionsSettled()
    }

    /// The window's state now (S-77): accounts, canaries and the decision log from the store, the
    /// last good queue from the work source, and the clock's now. It never waits on a queue command.
    public func snapshot() async -> CroisquesseinSnapshot {
        let state = await state()
        var accounts = state.accounts
        var decisions = DecisionsState()
        var landings: [ItemLanding] = []
        var journeys: [String: JourneyState]?
        var outcomeTimes: [String: Date]?
        var results: ResultHistory?
        var landing: LandingState?
        if let store, storeStatus == .open {
            do {
                decisions = DecisionsState(try await store.decisions())
                let latest = try await store.latestOutcomes()
                landings = LandingWatch.landings(from: latest)
                journeys = LandingWatch.journeys(
                    from: latest, mergeQueues: state.mergeQueues?.settings ?? MergeQueueSettings())
                outcomeTimes = Dictionary(latest.map { ($0.item, $0.at) }, uniquingKeysWith: max)
                // S-138: each item's way to master, from the same latest outcomes.
                landing = LandingWatch.follows(
                    from: latest, mergeQueues: state.mergeQueues?.settings ?? MergeQueueSettings(),
                    heldItems: (try? await store.heldLandingItems()) ?? [],
                    updateLimit: try? await store.outcomeSettings().pullRequestUpdateLimit,
                    distances: await workEngine?.landingWatch.branchDistances() ?? [:])
            } catch {
                storeStatus = .failed(String(describing: error))
                accounts = AccountsState(store: storeStatus)
            }
            if storeStatus == .open {
                // An unreadable history says why; it never closes the store or empties the queue (S-137).
                do {
                    results = ResultHistory(results: try await store.resultHistory())
                } catch {
                    results = ResultHistory(failure: String(describing: error))
                }
            }
        }
        // S-153: Accounts → Rules reads the order and usage sources from the same snapshot as the cards.
        let rules = AccountRulesState(
            usage: state.accountRules, limits: state.runawaySettings.accounts, order: state.accountOrder,
            sources: state.usageSettings)
        let checkpoint = storeStatus == .open ? await runHost?.openCheckpoint() : nil
        let digests = storeStatus == .open ? (await runHost?.unattendedDigests() ?? []) : []
        let currentQueue = await live.queueState
        let inbox: InboxState
        if let humanAnswers, storeStatus == .open {
            inbox = await humanAnswers.inboxState(queue: currentQueue, digests: digests)
        } else {
            inbox = InboxState()
        }
        let cached = storeStatus == .open ? await improvements?.cachedState() : nil
        // S-154: Configuration edits the tools and project sources from the same snapshot as each
        // tool's check. The CLIs' locations are the app's to add: answering never runs a CLI.
        var config = state.config
        if storeStatus == .open {
            config.setup = ConfigSetup(
                searchPath: state.cliSearchPath, settings: state.configSettings, workSource: state.workSourceSettings,
                worktrees: state.worktreeSettings, prompts: state.promptSettings, checkouts: state.checkouts)
            config.setup?.takeRunGroups(from: state) // S-155: execution, landing and integrations
        }
        var snapshot = await live.snapshot(
            accounts: accounts, config: config, decisions: decisions, rules: rules,
            metrics: cached?.metrics ?? MetricsState(), improvements: cached?.improvements,
            runCheckpoint: checkpoint, inbox: inbox, hostedRun: state.hostedRun,
            landings: landings, journeys: journeys, outcomeTimes: outcomeTimes, results: results)
        if let humanAnswers, storeStatus == .open {
            snapshot.queue = await humanAnswers.applyingParks(to: snapshot.queue)
        }
        snapshot.landing = storeStatus == .open ? landing : nil
        if let workEngine, storeStatus == .open, let ledger = await live.dispatchContext.1 {
            snapshot.ledger.bestAccount = await workEngine.bestAccount(in: snapshot.queue, using: ledger)
        }
        return snapshot
    }

    /// The main checkout Settings → Checkouts gives `repository`, resolved against the home, or nil when none is
    /// set or the store is not open (S-80): the answer `Dispatcher`'s resolver needs.
    public func checkoutFolder(for repository: String) async -> URL? {
        guard let store, storeStatus == .open, let settings = try? await store.checkoutSettings() else { return nil }
        return settings.folder(for: repository, home: home)
    }

    /// Observe completion in process without keeping a client connected.
    func waitForRun() async {
        await runHost?.waitForRun()
    }

    /// The live state the window's snapshots come from (S-77).
    public func liveState() -> LiveState {
        live
    }

    /// The background landing watch (S-92), or nil when the store failed to open.
    public func landingWatch() -> LandingWatch? {
        workEngine?.landingWatch
    }

    /// The live metrics and improvements host (S-91).
    func improvementHost() -> ImprovementHost? {
        improvements
    }

    /// The service's state now.
    public func state() async -> ServiceState {
        var accounts = AccountsState(store: storeStatus)
        var searchPath = CLISearchPath.standard
        var config = ConfigSettings()
        var workSource = WorkSourceSettings()
        var login = LoginSettings()
        var worktrees = WorktreeSettings()
        var canaries = ConfigState()
        var stopping = StopSettings()
        var environment = EnvironmentSettings()
        var remoteCI = RemoteCISettings()
        var rules = AccountRules()
        var capture = CaptureSettings()
        var prompts = PromptSettings()
        var outcomes = OutcomeSettings()
        var mergeQueues = MergeQueueSettings()
        var order = AccountOrder.standard
        var resume = ResumeSettings()
        var workers = WorkerPoolSettings()
        var workerSettings = WorkerSettings()
        var held = HeldSettings()
        var usage = UsageSettings()
        var runaway = RunawaySettings()
        var checkoutSettings = CheckoutSettings()
        var improvement = ImprovementSettings()
        var notifications: NotificationSettings?
        if let store, storeStatus == .open {
            do {
                accounts.accounts = try await store.accounts()
                searchPath = try await store.cliSearchPath()
                config = try await store.configSettings()
                workSource = try await store.workSourceSettings()
                login = try await store.loginSettings()
                worktrees = try await store.worktreeSettings()
                canaries = try await store.configState()
                stopping = try await store.stopSettings()
                environment = try await store.environmentSettings()
                remoteCI = try await store.remoteCISettings()
                rules = try await store.accountRules()
                capture = try await store.captureSettings()
                prompts = try await store.promptSettings()
                outcomes = try await store.outcomeSettings()
                mergeQueues = try await store.mergeQueueSettings()
                order = try await store.accountOrder()
                resume = try await store.resumeSettings()
                workers = try await store.workerPoolSettings()
                workerSettings = try await store.workerSettings()
                held = try await store.heldSettings()
                usage = try await store.usageSettings()
                runaway = try await store.runawaySettings()
                checkoutSettings = try await store.checkoutSettings()
                improvement = try await store.improvementSettings()
                notifications = try await store.notificationSettings()
            } catch {
                storeStatus = .failed(String(describing: error))
                accounts = AccountsState(store: storeStatus)
            }
        }
        return ServiceState(
            engine: engine, heartbeats: heartbeats, lastHeartbeat: lastHeartbeat, accounts: accounts,
            cliSearchPath: searchPath, configSettings: config, workSourceSettings: workSource,
            loginSettings: login, worktreeSettings: worktrees, config: canaries,
            stopSettings: stopping, environmentSettings: environment, remoteCISettings: remoteCI,
            accountRules: rules, captureSettings: capture, promptSettings: prompts, outcomeSettings: outcomes,
            mergeQueues: MergeQueueState(settings: mergeQueues, issues: mergeQueues.issues(home: home, at: clock.now)),
            accountOrder: order, resumeSettings: resume, workerPoolSettings: workers,
            workerSettings: workerSettings, heldSettings: held, usageSettings: usage,
            runawaySettings: runaway,
            checkouts: checkoutSettings.rows(queue: await live.queueState.items.map(\.repository)),
            improvementSettings: improvement, hostedRun: storeStatus == .open ? await runHost?.read() : nil,
            notificationSettings: notifications)
    }

    /// Evaluates live inbox entries, account cooldowns and the morning summary schedule (S-90).
    private func evaluateNotifications() async {
        guard let notificationHost, storeStatus == .open else { return }
        let digests = await runHost?.unattendedDigests() ?? []
        let currentQueue = await live.queueState
        let inbox: InboxState
        if let humanAnswers {
            inbox = await humanAnswers.inboxState(queue: currentQueue, digests: digests)
        } else {
            inbox = InboxState()
        }
        await notificationHost.evaluate(inbox: inbox)
    }
}
