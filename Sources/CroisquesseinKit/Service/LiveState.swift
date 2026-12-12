import Foundation

/// What the window shows, assembled in the agent from what the engine already knows (S-77): the
/// run service owns one `LiveState`, which owns the work source (S-31) and keeps its last answer.
///
/// The queue is read when the service starts, when Settings → Work source changes, and every
/// `queueInterval` after, while a command is set. A read runs on its own task, so a snapshot never waits on a queue
/// command: it carries the last good rows, and a failing command's error beside them.
public actor LiveState {
    /// How often the queue is read again while nothing else asks.
    public static let queueInterval: Duration = .seconds(300)

    /// The snapshot's properties `snapshot(accounts:config:decisions:)` fills.
    public static let filled: Set<String> = ["version", "accounts", "queue", "now", "config", "decisions"]

    /// The snapshot's properties nothing fills yet, each with the slice that will. A property in
    /// neither list fails `LiveStateTests`, so a part nobody connected cannot go unnoticed. S-93
    /// empties it.
    public static let unconnected: [String: String] = [
        "ledger": "S-78", "remoteCI": "S-78", "sessions": "S-84", "rules": "S-89", "metrics": "S-91",
    ]

    private let runner: any ProcessRunner
    private let clock: any CroisquesseinClock
    private let home: URL
    private var settings: WorkSourceSettings
    private var source: WorkSource
    /// Counts settings changes, so a read of an older source is dropped when it answers.
    private var generation = 0
    private var queue: QueueState
    private var started = false
    private var reading: Task<Void, Never>?
    private var ticking: Task<Void, Never>?

    public init(
        settings: WorkSourceSettings = WorkSourceSettings(), runner: any ProcessRunner = SystemProcessRunner(),
        clock: any CroisquesseinClock = SystemClock(), home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.runner = runner
        self.clock = clock
        self.home = home
        self.settings = settings
        let source = WorkSource(settings: settings, runner: runner, clock: clock, home: home)
        self.source = source
        queue = Self.unread(settings)
    }

    /// Reads the queue now and every `queueInterval` after, once.
    public func start() {
        guard !started else { return }
        started = true
        resume()
    }

    /// Stops reading; a read in flight is cancelled, which ends its command.
    public func stop() {
        started = false
        ticking?.cancel()
        ticking = nil
        generation += 1 // what the cancelled read answers is not a reading of the queue
        reading?.cancel()
        reading = nil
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
    public var queueState: QueueState { queue }

    /// Waits for the read in flight, if any, to answer. Tests use it; nothing else needs to.
    public func settled() async {
        await reading?.value
    }

    /// The window's snapshot: the given store state, the last good queue, and the clock's now.
    /// It never waits on a queue command.
    public func snapshot(accounts: AccountsState, config: ConfigState, decisions: DecisionsState) -> CroisquesseinSnapshot {
        CroisquesseinSnapshot(accounts: accounts, queue: queue, now: clock.now, config: config, decisions: decisions)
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
