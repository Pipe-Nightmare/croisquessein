import Foundation

/// What the window shows, assembled in the agent from what the engine already knows (S-77): the
/// run service owns one `LiveState`, which owns the work source (S-31) and keeps its last answer.
///
/// The queue is read when the service starts, when Settings → Work source changes, and every
/// `queueInterval` after, while a command is set. A read runs on its own task, so a snapshot never waits on a queue
/// command: it carries the last good rows, and a failing command's error beside them.
///
/// It also owns the usage ledger (S-26 to S-30) and the remote CI queue (S-69), since S-78. The ledger
/// opens over the service's store with Settings → Usage's sources and is read at start, on every
/// Settings → Usage write, and whenever `tick()` finds `ledgerInterval` has passed since its last read;
/// the run service ticks on its heartbeat. `RemoteCI.run()` keeps its own interval while a command is
/// set. Each keeps its last good answer on a failure, and the snapshot carries what each holds.
public actor LiveState {
    /// How often the queue is read again while nothing else asks.
    public static let queueInterval: Duration = .seconds(300)

    /// How often the usage ledger reads its sources again (S-78).
    public static let ledgerInterval: Duration = .seconds(60)

    nonisolated let sessions: LiveSessions
    private let runner: any ProcessRunner
    private let clock: any CroisquesseinClock
    private let home: URL
    private var settings: WorkSourceSettings
    private var source: WorkSource
    /// Counts settings changes, so a read of an older source is dropped when it answers.
    private var generation = 0
    private var queue: QueueState
    private var departures: [OrderDeparture] = []
    private var started = false
    private var reading: Task<Void, Never>?
    private var ticking: Task<Void, Never>?
    /// The usage ledger, once `updateUsage(_:store:)` has opened it over the store.
    private var ledger: Ledger?
    private var store: Store?
    private var usage = UsageSettings()
    /// Counts usage settings changes, so a ledger opened or read for older settings is dropped.
    private var usageGeneration = 0
    private var ledgerReading: Task<Void, Never>?
    private var ledgerReadAt: Date?
    /// Why the ledger could not be opened over the store, or nil.
    public private(set) var ledgerFailure: String?
    private let remoteCI: RemoteCI
    private var remoteCISettings = RemoteCISettings()
    private var remoteCIRunning: Task<Void, Never>?
    /// The read a started loop begins with, so `settled()` can wait for it.
    private var remoteCIFirstRead: Task<RemoteCIState, Never>?
    public init(
        settings: WorkSourceSettings = WorkSourceSettings(), runner: any ProcessRunner = SystemProcessRunner(),
        clock: any CroisquesseinClock = SystemClock(), home: URL = FileManager.default.homeDirectoryForCurrentUser,
        sessions: LiveSessions? = nil
    ) {
        self.sessions = sessions ?? LiveSessions(git: Git(environment: Git.environment(home: home)))
        self.runner = runner
        self.clock = clock
        self.home = home
        self.settings = settings
        let source = WorkSource(settings: settings, runner: runner, clock: clock, home: home)
        self.source = source
        queue = Self.unread(settings)
        remoteCI = RemoteCI(settings: RemoteCISettings(), runner: runner, clock: clock, home: home)
    }

    /// Reads the queue now and every `queueInterval` after, once.
    public func start() {
        guard !started else { return }
        started = true
        resume()
        runRemoteCI()
        readLedger(force: true)
    }

    /// Stops reading; a read in flight is cancelled, which ends its command.
    public func stop() {
        started = false
        ticking?.cancel()
        ticking = nil
        generation += 1 // what the cancelled read answers is not a reading of the queue
        reading?.cancel()
        reading = nil
        remoteCIFirstRead?.cancel()
        remoteCIFirstRead = nil
        remoteCIRunning?.cancel()
        remoteCIRunning = nil
        usageGeneration += 1
        ledgerReading?.cancel()
        ledgerReading = nil
    }

    /// Takes Settings → Usage. The first call, and any with changed sources, opens the usage ledger
    /// over `store` afresh, starting from what the store holds: each account's newest reported
    /// snapshot and any cooldown. The same sources set again are read again at once, keeping the
    /// figures until the answer. Once started, the sources are read straight away.
    public func updateUsage(_ settings: UsageSettings, store: Store) async {
        let reopen = settings != usage || ledger == nil || self.store !== store
        self.store = store
        usage = settings
        guard reopen else {
            if started { readLedger(force: true) }
            return
        }
        usageGeneration += 1
        ledgerReading?.cancel()
        ledgerReading = nil
        ledgerReadAt = nil
        let generation = usageGeneration
        let sources = settings.sources(home: home, clock: clock)
        let opened: Ledger?
        let failure: String?
        do {
            opened = try await Ledger(store: store, sources: sources, clock: clock)
            failure = nil
        } catch {
            opened = nil
            failure = String(describing: error)
        }
        guard generation == usageGeneration else { return } // newer settings arrived meanwhile
        ledger = opened
        ledgerFailure = failure
        if started { readLedger(force: true) }
    }

    /// S-153: the account rules changed, so the ledger judges every account again under them now
    /// rather than at the next heartbeat, and the snapshot after the write shows the new
    /// eligibility. It judges the figures already read and reads no source: a full read can take
    /// minutes over a large Codex sessions folder, and the write waits for this.
    public func rulesChanged() async {
        await ledger?.reassess()
    }

    /// The run service's heartbeat: reads the ledger again once `ledgerInterval` has passed since
    /// its last read. The read runs on its own task, so the heartbeat never waits on it.
    public func tick() {
        guard started else { return }
        readLedger()
    }

    /// Takes Settings → Remote CI. A changed command drops its old reading and, once started, is
    /// read at once; with no command nothing waits on the clock and every runner kind reads "no data".
    public func updateRemoteCI(_ settings: RemoteCISettings) async {
        let scheduleChanged = remoteCISettings.command != settings.command
            || remoteCISettings.intervalMinutes != settings.intervalMinutes
        remoteCISettings = settings
        await remoteCI.update(settings)
        guard scheduleChanged else { return }
        remoteCIFirstRead?.cancel()
        remoteCIFirstRead = nil
        remoteCIRunning?.cancel()
        remoteCIRunning = nil
        if started { runRemoteCI() }
    }

    /// The ledger's state as last read, or every window "no data" while no ledger is open, with
    /// why it could not be opened when that failed (S-152).
    public var ledgerState: LedgerState {
        get async { await ledger?.state ?? LedgerState(unavailable: ledgerFailure) }
    }

    /// The remote CI queue as last read.
    public var remoteCIState: RemoteCIState {
        get async { await remoteCI.state }
    }

    /// Runs the remote CI read loop while a command is set, starting with any read now due.
    private func runRemoteCI() {
        guard remoteCIRunning == nil, remoteCISettings.isSet else { return }
        let remoteCI = remoteCI
        let first = Task { await remoteCI.readIfDue() }
        remoteCIFirstRead = first
        remoteCIRunning = Task {
            _ = await first.value
            await remoteCI.run()
        }
    }

    /// Starts a ledger read unless one is in flight or, without `force`, the last read is younger
    /// than `ledgerInterval`.
    private func readLedger(force: Bool = false) {
        guard let ledger, ledgerReading == nil else { return }
        let now = clock.now
        if !force, let last = ledgerReadAt, now < last.addingTimeInterval(Self.ledgerInterval.timeInterval) { return }
        ledgerReadAt = now
        let generation = usageGeneration
        ledgerReading = Task { [weak self] in
            await ledger.refresh()
            await self?.tookLedger(generation: generation)
        }
    }

    private func tookLedger(generation: Int) {
        guard generation == usageGeneration else { return }
        ledgerReading = nil
    }

    /// Takes Settings → Work source. A changed command starts from a fresh work source, so its
    /// old rows go at once and a read of the old command that answers later is dropped. Once
    /// started, the commands are read straight away; the same settings set again read them again
    /// and keep the rows until the answer.
    public func update(_ settings: WorkSourceSettings) {
        guard settings != self.settings else {
            if started { read() }
            return
        }
        self.settings = settings
        generation += 1
        reading?.cancel()
        reading = nil
        source = WorkSource(settings: settings, runner: runner, clock: clock, home: home)
        queue = Self.unread(settings)
        ticking?.cancel()
        ticking = nil
        if started { resume() }
    }

    /// The queue as last read: the last good rows, with any later failure beside them.
    public var queueState: QueueState {
        var state = queue
        state.departures = departures
        return state
    }

    /// The current work source and ledger shared by the snapshot and manual dispatcher.
    var dispatchContext: (WorkSource, Ledger?) { (source, ledger) }

    func recordDeparture(_ departure: OrderDeparture) {
        departures.append(departure)
    }

    /// A read taken outside the timer, as a remote dispatch takes one before it starts anything
    /// (S-125), shows at once, unless the work source has since been replaced.
    func took(_ state: QueueState, from reader: WorkSource) {
        guard reader === source else { return }
        queue = state
    }

    /// Starting another item uses the re-derived queue from this boundary once it answers.
    func itemEnded() {
        if started { read() }
    }

    /// Waits for the read in flight, if any, to answer. Tests use it; nothing else needs to.
    public func settled() async {
        await reading?.value
        await ledgerReading?.value
        _ = await remoteCIFirstRead?.value
    }

    /// The window's snapshot: the given store state, the last good queue, the ledger's and the
    /// remote CI queue's last answers (S-78), and the clock's now. `results` is the store's
    /// attempt history (S-137), nil while the store is not open. It never waits on a queue or CI
    /// command, or on a usage source.
    public func snapshot(
        accounts: AccountsState, config: ConfigState, decisions: DecisionsState,
        rules: AccountRulesState = AccountRulesState(), metrics: MetricsState = MetricsState(),
        improvements: ImprovementState? = nil, runCheckpoint: RunCheckpoint? = nil,
        inbox: InboxState = InboxState(), hostedRun: HostedRunState? = nil,
        landings: [ItemLanding] = [], journeys: [String: JourneyState]? = nil, outcomeTimes: [String: Date]? = nil,
        results: ResultHistory? = nil
    ) async -> CroisquesseinSnapshot {
        let now = clock.now
        var queue = queueState
        queue.landings = landings
        let ledger = await ledgerState
        let remoteCI = await remoteCIState
        let sessions = await sessions.state
        return CroisquesseinSnapshot(
            accounts: accounts, queue: queue, now: now, config: config, ledger: ledger, remoteCI: remoteCI,
            sessions: sessions, decisions: decisions, rules: rules, metrics: metrics, runCheckpoint: runCheckpoint,
            inbox: inbox, runControl: hostedRun?.control, journeys: journeys, improvements: improvements, hostedRun: hostedRun,
            outcomeTimes: outcomeTimes, results: results)
    }

    /// Reads now and every `queueInterval` after, unless no command is set: then nothing waits on
    /// the clock.
    private func resume() {
        let unread = Self.unread(settings)
        guard unread.queueRead.isSet || unread.decisionsRead.isSet else { return }
        read()
        let clock = clock
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: Self.queueInterval) } catch { return }
                await self?.read()
            }
        }
    }

    /// Starts a read of the current source unless one is already in flight.
    private func read() {
        guard reading == nil else { return }
        let source = source
        let generation = generation
        reading = Task { [weak self] in
            let state = await source.refresh()
            await self?.took(state, generation: generation)
        }
    }

    private func took(_ state: QueueState, generation: Int) {
        guard generation == self.generation else { return }
        queue = state
        reading = nil
    }

    /// The queue before any read: which commands are set, and no rows.
    private static func unread(_ settings: WorkSourceSettings) -> QueueState {
        var state = QueueState()
        state.queueRead.isSet = !settings.queueCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        state.decisionsRead.isSet = !settings.decisionsCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return state
    }
}
