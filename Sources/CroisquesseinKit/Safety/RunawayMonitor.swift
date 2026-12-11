import Foundation
import os

/// Settings → Runaway detection (S-23): the no-progress quiet period, how often one tool call may
/// repeat in a row, and the lease status command. SPEC.md gives the two thresholds; the command
/// is empty, so none is set, until the user names one.
public struct RunawaySettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under, as JSON.
    public static let settingKey = "runaway.settings"
    /// SPEC.md: 15 minutes.
    public static let defaultNoProgressMinutes: Double = NoProgressRule.defaultQuiet / 60
    /// SPEC.md: more than five times in a row.
    public static let defaultRepeatLimit = RepetitionRule.defaultLimit

    /// Minutes of unchanged content, with tokens spent and no lease in use, before a stop.
    public var noProgressMinutes: Double
    /// The most times one tool call may come in a row; one more stops the session.
    public var repeatLimit: Int
    /// The lease status command template, `{worktree}` standing for the session's worktree
    /// (`docs/ADAPTERS.md#lease-status`). Empty means none is set: no lease to wait on.
    public var leaseStatusCommand: String

    public init(
        noProgressMinutes: Double = RunawaySettings.defaultNoProgressMinutes,
        repeatLimit: Int = RunawaySettings.defaultRepeatLimit, leaseStatusCommand: String = ""
    ) {
        self.noProgressMinutes = noProgressMinutes
        self.repeatLimit = repeatLimit
        self.leaseStatusCommand = leaseStatusCommand
    }

    private enum CodingKeys: String, CodingKey {
        case noProgressMinutes, repeatLimit, leaseStatusCommand
    }

    /// Each field is optional, so a stored value missing one keeps its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        noProgressMinutes = try container.decodeIfPresent(Double.self, forKey: .noProgressMinutes)
            ?? Self.defaultNoProgressMinutes
        repeatLimit = try container.decodeIfPresent(Int.self, forKey: .repeatLimit) ?? Self.defaultRepeatLimit
        leaseStatusCommand = try container.decodeIfPresent(String.self, forKey: .leaseStatusCommand) ?? ""
    }

    /// The quiet period in seconds, never under a minute.
    public var quiet: TimeInterval { max(1, noProgressMinutes) * 60 }

    /// The lease status command's adapter, or nil when none is set.
    public func leaseAdapter(runner: any ProcessRunner, clock: any CroisquesseinClock, home: URL) -> CommandLeaseStatusAdapter? {
        guard !leaseStatusCommand.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return CommandLeaseStatusAdapter(template: leaseStatusCommand, runner: runner, clock: clock, home: home)
    }
}

/// A runaway rule that fired: its name, what it saw, and when.
public struct RunawayStop: Codable, Equatable, Sendable {
    /// `repetition` or `no progress` (S-23); S-24 adds its own.
    public var rule: String
    public var at: Date
    public var detail: String

    public init(rule: String, at: Date, detail: String) {
        self.rule = rule
        self.at = at
        self.detail = detail
    }
}

/// The lease a session held or waited on: the strongest use any check saw, with that reading's
/// leases and time.
public struct LeaseRecord: Codable, Equatable, Sendable {
    public var use: LeaseUse
    /// The leases the reading that showed `use` reported; empty for `none` and `not read`.
    public var leases: [Lease]
    /// When that reading was taken; nil when no check found more than `not read`.
    public var at: Date?

    public init(use: LeaseUse = .notRead, leases: [Lease] = [], at: Date? = nil) {
        self.use = use
        self.leases = leases
        self.at = at
    }
}

/// One no-progress check, as a scenario exports it.
public struct RunawayCheck: Codable, Equatable, Sendable {
    public var at: Date
    /// Whether the worktree's content differed from the last check's; nil when it could not be read.
    public var contentChanged: Bool?
    /// The session's token total at the check.
    public var tokens: Int
    /// The lease status as read: `none`, `waited on`, `held`, `not set` or `failed: <reason>`.
    public var lease: String
    /// Seconds since the quiet period began, after this check.
    public var quietSeconds: Double
    /// The rule that fired at this check, if one did.
    public var fired: String?
}

/// What a supervised session's watcher reports as it goes, for a scenario or test to step with.
public enum RunawayProgress: Equatable, Sendable {
    /// The session wrote a message; every event before it has been through the rules.
    case message
    /// The next check waits for the clock to reach this time.
    case waiting(until: Date)
    case check(RunawayCheck)
    /// A rule fired and the session is being stopped.
    case fired(RunawayStop)
    /// The session has ended, been captured and, if a rule stopped it, parked. Always last.
    case ended
}

/// How a supervised session ended.
public struct RunawayOutcome: Sendable {
    /// The session's capture on exit, lease use and rule included.
    public var record: SessionRecord
    /// The rule that stopped it, or nil when none did.
    public var stop: RunawayStop?
    /// The clean stop's report, when it was stopped by a rule or by `RunawaySupervision.stop()`.
    public var stopReport: StopReport?
    /// The park, when a rule stopped it.
    public var parked: ParkedItem?
    public var checks: [RunawayCheck]
    public var events: [SessionEvent]
}

/// Runaway detection for one session (SPEC.md, Safety → Runaway detection). It reads the
/// session's events through the repetition rule as they come, and every `interval` checks the
/// worktree's content (S-20's snapshot tree), the tokens spent and the lease status through the
/// no-progress rule. When a rule fires the session is cleanly stopped (S-18) through its adapter,
/// captured on exit (S-21) with the lease it held or waited on and the rule named, snapshotted,
/// logged and parked, never requeued.
public struct RunawayMonitor: Sendable {
    /// How often no-progress is checked. A minute keeps a stop within a minute of the quiet
    /// period's end without reading the lease command more often than a person would.
    public static let checkInterval: Duration = .seconds(60)

    public let capture: ExitCapture
    public let settings: RunawaySettings
    public let lease: (any LeaseStatusAdapter)?
    public let interval: Duration
    /// Where each stop is logged. By default the unified log.
    public let log: @Sendable (String) -> Void

    public init(
        capture: ExitCapture, settings: RunawaySettings = RunawaySettings(), lease: (any LeaseStatusAdapter)? = nil,
        interval: Duration = RunawayMonitor.checkInterval, log: (@Sendable (String) -> Void)? = nil
    ) {
        self.capture = capture
        self.settings = settings
        self.lease = lease
        self.interval = interval
        self.log = log ?? { message in RunawayMonitor.logger.notice("\(message, privacy: .public)") }
    }

    private static let logger = Logger(subsystem: "com.pipe-nightmare.croisquessein", category: "runaway")

    /// Starts watching `session`, launched in `worktree` by `adapter`. The supervision reads the
    /// session's events itself, so nothing else may.
    public func supervise(
        _ session: AgentSession, adapter: any AgentAdapter, worktree: URL, baseCommit: String?, startedAt: Date
    ) -> RunawaySupervision {
        RunawaySupervision(
            monitor: self, session: session, adapter: adapter, worktree: worktree, baseCommit: baseCommit,
            startedAt: startedAt)
    }

    /// The worktree's content: its snapshot tree after taking an interval snapshot, which adds a
    /// commit only when something changed, or its `HEAD`'s tree before the first. Nil when it
    /// cannot be read.
    func content(item: String, worktree: URL) async -> String? {
        let git = capture.git
        let snapshotter = Snapshotter(git: git, clock: capture.clock)
        do {
            _ = try await snapshotter.snapshot(item, worktree: worktree, reason: .interval)
            let head = try await git.commit("HEAD", in: worktree)
            guard let tip = try await snapshotter.latest(item, in: worktree) ?? head else { return nil }
            return try await git.run(["rev-parse", "\(tip)^{tree}"], in: worktree).first
        } catch {
            return nil
        }
    }
}

/// One session under runaway detection. `progress` has one reader; `outcome()` waits for the end.
public final class RunawaySupervision: Sendable {
    public let progress: AsyncStream<RunawayProgress>
    private let watch: Watch
    private let task: Task<RunawayOutcome, any Error>

    fileprivate init(
        monitor: RunawayMonitor, session: AgentSession, adapter: any AgentAdapter, worktree: URL, baseCommit: String?,
        startedAt: Date
    ) {
        let (progress, continuation) = AsyncStream.makeStream(of: RunawayProgress.self)
        let watch = Watch(
            repetition: RepetitionRule(limit: monitor.settings.repeatLimit),
            stop: { await adapter.stop(session) })
        self.progress = progress
        self.watch = watch
        task = Task {
            defer {
                continuation.yield(.ended)
                continuation.finish()
            }
            let clock = monitor.capture.clock
            let item = session.item
            let start = clock.now
            let checker = Task {
                let baseline = await monitor.content(item: item, worktree: worktree)
                watch.begin(NoProgressRule(quiet: monitor.settings.quiet, start: start, content: baseline), content: baseline)
                var next = start
                while !Task.isCancelled, !watch.stopping {
                    next = next.addingTimeInterval(monitor.interval.timeInterval)
                    continuation.yield(.waiting(until: next))
                    do { try await clock.sleep(until: next) } catch { return }
                    if Task.isCancelled || watch.stopping { return }
                    let content = await monitor.content(item: item, worktree: worktree)
                    let status = await monitor.lease?.status(worktree: worktree) ?? .notSet
                    if Task.isCancelled { return }
                    let tokens = max(session.usage?.counts.total ?? 0, watch.eventTokens)
                    let (check, fired) = watch.check(at: clock.now, content: content, tokens: tokens, lease: status)
                    continuation.yield(.check(check))
                    if let fired {
                        if watch.requestStop(fired) { continuation.yield(.fired(fired)) }
                        return
                    }
                }
            }
            var events: [SessionEvent] = []
            for await event in session.events {
                events.append(event)
                if let fired = watch.observe(event, at: clock.now), watch.requestStop(fired) {
                    continuation.yield(.fired(fired))
                }
                if case .message = event { continuation.yield(.message) }
            }
            checker.cancel()
            await checker.value
            let report = await watch.stopReport()
            let fired = watch.fired
            let record = try await monitor.capture.capture(
                item: item, account: adapter.provider, worktree: worktree, baseCommit: baseCommit, events: events,
                lines: session.transcript?.lines ?? [], exit: adapter.classifyExit(events, stopRequested: watch.stopping),
                startedAt: startedAt, lease: watch.lease, runaway: fired)
            var parked: ParkedItem?
            if let fired {
                let snapshot = try? await Snapshotter(git: monitor.capture.git, clock: clock).latest(item, in: worktree)
                let park = ParkedItem(
                    item: item, reason: fired.rule, detail: fired.detail, account: adapter.provider, snapshot: snapshot,
                    folder: record.folder, parkedAt: clock.now)
                try await monitor.capture.store.park(park)
                monitor.log("stopped \(item) on \(adapter.provider.rawValue) and parked it: \(fired.rule), \(fired.detail)")
                parked = park
            }
            return RunawayOutcome(
                record: record, stop: fired, stopReport: report, parked: parked, checks: watch.checks, events: events)
        }
    }

    /// Stops the session cleanly for a reason that is not a runaway rule, such as a scenario's
    /// watch ending; it is captured but not parked. Returns the stop's report, or nil when a stop
    /// was already under way.
    @discardableResult
    public func stop() async -> StopReport? {
        guard watch.requestStop(nil) else { return nil }
        return await watch.stopReport()
    }

    /// Waits until the session has ended, been captured and, if a rule stopped it, parked.
    public func outcome() async throws -> RunawayOutcome {
        try await task.value
    }
}

/// The rules' state, shared by the event reader, the checker and `stop()`.
private final class Watch: Sendable {
    private struct State {
        var repetition: RepetitionRule
        var noProgress: NoProgressRule?
        var content: String?
        var eventTokens = 0
        var lease = LeaseRecord()
        var checks: [RunawayCheck] = []
        var fired: RunawayStop?
        var stopping = false
        var stopTask: Task<StopReport, Never>?
    }

    private let state: OSAllocatedUnfairLock<State>
    private let stop: @Sendable () async -> StopReport

    init(repetition: RepetitionRule, stop: @escaping @Sendable () async -> StopReport) {
        state = OSAllocatedUnfairLock(initialState: State(repetition: repetition))
        self.stop = stop
    }

    var stopping: Bool { state.withLock { $0.stopping } }
    var fired: RunawayStop? { state.withLock { $0.fired } }
    var lease: LeaseRecord { state.withLock { $0.lease } }
    var checks: [RunawayCheck] { state.withLock { $0.checks } }
    var eventTokens: Int { state.withLock { $0.eventTokens } }

    /// Starts no-progress from the worktree's content at the start.
    func begin(_ rule: NoProgressRule, content: String?) {
        state.withLock { state in
            state.noProgress = rule
            state.content = content
        }
    }

    /// Takes one event through the repetition rule, and keeps any token report.
    func observe(_ event: SessionEvent, at time: Date) -> RunawayStop? {
        state.withLock { state in
            if case .tokens(let counts) = event { state.eventTokens += counts.total }
            return state.repetition.observe(event, at: time)
        }
    }

    /// Takes one no-progress check, and keeps the strongest lease use seen.
    func check(at now: Date, content: String?, tokens: Int, lease: LeaseStatus) -> (RunawayCheck, RunawayStop?) {
        state.withLock { state in
            if lease.use > state.lease.use {
                let leases: [Lease] = if case .read(let read) = lease { read } else { [] }
                state.lease = LeaseRecord(use: lease.use, leases: leases, at: now)
            }
            let changed = content.map { $0 != state.content }
            if let content { state.content = content }
            let fired = state.noProgress?.check(at: now, content: content, tokens: tokens, lease: lease)
            let check = RunawayCheck(
                at: now, contentChanged: changed, tokens: tokens, lease: lease.description,
                quietSeconds: state.noProgress?.quietFor(at: now) ?? 0, fired: fired?.rule)
            state.checks.append(check)
            return (check, fired)
        }
    }

    /// Starts the one clean stop, for `fired` or, when nil, for a reason outside the rules.
    /// False when a stop was already under way.
    func requestStop(_ fired: RunawayStop?) -> Bool {
        let stop = stop
        return state.withLock { state in
            guard !state.stopping else { return false }
            state.stopping = true
            state.fired = fired
            state.stopTask = Task { await stop() }
            return true
        }
    }

    /// The stop's report once it has finished, or nil when nothing stopped the session.
    func stopReport() async -> StopReport? {
        let task = state.withLock { $0.stopTask }
        return await task?.value
    }
}

// MARK: - Store

extension Store {
    /// Settings → Runaway detection, or SPEC.md's defaults until the user sets it.
    public func runawaySettings() throws -> RunawaySettings {
        guard let text = try setting(RunawaySettings.settingKey) else { return RunawaySettings() }
        return try JSONDecoder().decode(RunawaySettings.self, from: Data(text.utf8))
    }

    public func setRunawaySettings(_ settings: RunawaySettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: RunawaySettings.settingKey)
    }
}
