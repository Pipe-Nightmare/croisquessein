import Foundation
import os

/// Settings → Runaway detection (S-23): the no-progress quiet period, how often one tool call may
/// repeat in a row, and the lease status command. SPEC.md gives the two thresholds; the command
/// is empty, so none is set, until the user names one. S-24 adds the burn-rate multiple (SPEC's
/// three times) and each account's session limits, unset until the user sets them.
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
    /// How many times its account's normal token rate a session may spend before it is stopped (S-24).
    public var burnMultiple: Double
    /// Each account's session limits, by provider raw value (S-24). An account not listed has none set.
    public var accounts: [String: SessionLimits]

    public init(
        noProgressMinutes: Double = RunawaySettings.defaultNoProgressMinutes,
        repeatLimit: Int = RunawaySettings.defaultRepeatLimit, leaseStatusCommand: String = "",
        burnMultiple: Double = BurnRateRule.defaultMultiple, accounts: [String: SessionLimits] = [:]
    ) {
        self.noProgressMinutes = noProgressMinutes
        self.repeatLimit = repeatLimit
        self.leaseStatusCommand = leaseStatusCommand
        self.burnMultiple = burnMultiple
        self.accounts = accounts
    }

    /// `provider`'s session limits; all unset when none were set.
    public func limits(for provider: Provider) -> SessionLimits {
        accounts[provider.rawValue] ?? SessionLimits()
    }

    /// Sets `provider`'s session limits.
    public mutating func setLimits(_ limits: SessionLimits, for provider: Provider) {
        accounts[provider.rawValue] = limits
    }

    private enum CodingKeys: String, CodingKey {
        case noProgressMinutes, repeatLimit, leaseStatusCommand, burnMultiple, accounts
    }

    /// Each field is optional, so a stored value missing one keeps its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        noProgressMinutes = try container.decodeIfPresent(Double.self, forKey: .noProgressMinutes)
            ?? Self.defaultNoProgressMinutes
        repeatLimit = try container.decodeIfPresent(Int.self, forKey: .repeatLimit) ?? Self.defaultRepeatLimit
        leaseStatusCommand = try container.decodeIfPresent(String.self, forKey: .leaseStatusCommand) ?? ""
        burnMultiple = try container.decodeIfPresent(Double.self, forKey: .burnMultiple) ?? BurnRateRule.defaultMultiple
        accounts = try container.decodeIfPresent([String: SessionLimits].self, forKey: .accounts) ?? [:]
    }

    /// The quiet period in seconds, never under a minute.
    public var quiet: TimeInterval { max(1, noProgressMinutes) * 60 }

    /// The lease status command's adapter, or nil when none is set.
    public func leaseAdapter(runner: any ProcessRunner, clock: any CroisquesseinClock, home: URL) -> CommandLeaseStatusAdapter? {
        guard !leaseStatusCommand.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return CommandLeaseStatusAdapter(template: leaseStatusCommand, runner: runner, clock: clock, home: home)
    }

    /// The fewest quiet minutes Settings takes (S-81).
    public static let minimumNoProgressMinutes: Double = 1
    /// The lowest repeat limit Settings takes (S-81).
    public static let minimumRepeatLimit = 1

    /// Each field outside its range (S-81), in field order; empty when all are in range. A burn
    /// multiple must be more than 1, since a session spending at its normal rate is not a runaway.
    public var refusals: [RunawaySettingsRefusal] {
        var refusals: [RunawaySettingsRefusal] = []
        if !(noProgressMinutes.isFinite && noProgressMinutes >= Self.minimumNoProgressMinutes) {
            refusals.append(.noProgressMinutes)
        }
        if repeatLimit < Self.minimumRepeatLimit { refusals.append(.repeatLimit) }
        if !(burnMultiple.isFinite && burnMultiple > 1) { refusals.append(.burnMultiple) }
        return refusals
    }

    /// These settings with `other`'s four rule fields and each account's limits kept as they are:
    /// how Settings → Runaway detection is stored, since each account's limits belong to its card.
    public func takingRules(of other: RunawaySettings) -> RunawaySettings {
        var settings = other
        settings.accounts = accounts
        return settings
    }
}

/// A Settings → Runaway detection value outside its range, refused with the reason (S-81).
public enum RunawaySettingsRefusal: String, Codable, CaseIterable, Equatable, Sendable {
    case noProgressMinutes, repeatLimit, burnMultiple

    /// The reason in plain words, as the background service answers a refused request.
    public var reason: String {
        switch self {
        case .noProgressMinutes: "the quiet period must be at least 1 minute"
        case .repeatLimit: "the repeat limit must be at least 1"
        case .burnMultiple: "the burn multiple must be more than 1"
        }
    }
}

/// A runaway rule that fired: its name, what it saw, and when.
public struct RunawayStop: Codable, Equatable, Sendable {
    /// `repetition` or `no progress` (S-23); `burn rate`, `child agents`, `maximum length` or
    /// `maximum turns` (S-24).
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
    /// The session's tokens a minute since it started (S-24).
    public var tokensPerMinute: Double? = nil
    /// The agent CLIs below the session, when a child-agent maximum is set and they could be read (S-24).
    public var childAgents: Int? = nil
    /// Seconds the session has run, time waiting on a lease subtracted (S-24).
    public var activeSeconds: Double? = nil
}

/// One runaway rule and how it reads for a session's account: its threshold, "learning" or "not set".
public struct RunawayRuleStatus: Codable, Equatable, Sendable {
    public var rule: String
    public var status: String

    public init(rule: String, status: String) {
        self.rule = rule
        self.status = status
    }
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
    /// Every rule as it read for the session's account (S-24).
    public var rules: [RunawayRuleStatus]
}

/// Runaway detection for one session (SPEC.md, Safety → Runaway detection). It reads the
/// session's events through the repetition and turn rules as they come, and every `interval`
/// checks the worktree's content (S-20's snapshot tree), the tokens spent and the lease status
/// through the no-progress rule, the token rate through the burn-rate rule, the agent CLIs below
/// the session through the child-agent rule and the time run, lease waits subtracted, through the
/// maximum-length rule (S-24). When a rule fires the session is cleanly stopped (S-18) through its adapter,
/// captured on exit (S-21) with the lease it held or waited on and the rule named, snapshotted,
/// logged and parked, never requeued.
public struct RunawayMonitor: Sendable {
    /// How often no-progress is checked. A minute keeps a stop within a minute of the quiet
    /// period's end without reading the lease command more often than a person would.
    public static let checkInterval: Duration = .seconds(60)

    public let capture: ExitCapture
    public let settings: RunawaySettings
    public let lease: (any LeaseStatusAdapter)?
    /// Reads the agent CLIs below a session for the child-agent rule (S-24); only run when the
    /// account has a child-agent maximum.
    public let processes: ProcessTree
    public let interval: Duration
    /// Where each stop is logged. By default the unified log.
    public let log: @Sendable (String) -> Void

    public init(
        capture: ExitCapture, settings: RunawaySettings = RunawaySettings(), lease: (any LeaseStatusAdapter)? = nil,
        processes: ProcessTree = ProcessTree(), interval: Duration = RunawayMonitor.checkInterval,
        log: (@Sendable (String) -> Void)? = nil
    ) {
        self.capture = capture
        self.settings = settings
        self.lease = lease
        self.processes = processes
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
            await monitor.capture.refreshProcessIdentity(session)
            let start = clock.now
            let limits = monitor.settings.limits(for: adapter.provider)
            let history = (try? await monitor.capture.store.sessions(of: adapter.provider, endedAfter: .distantPast)) ?? []
            watch.configure(
                start: start,
                burn: BurnRateRule(baseline: BurnRateRule.baseline(from: history), multiple: monitor.settings.burnMultiple),
                children: ChildAgentRule(maximum: limits.maxChildAgents), ceiling: SessionCeilingRule(limits: limits))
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
                    var agents: [ProcessEntry]?
                    if limits.maxChildAgents != nil,
                       case .success(let descendants) = await monitor.processes.descendants(ofGroup: session.processGroup) {
                        agents = ChildAgentRule.agents(in: descendants)
                    }
                    if Task.isCancelled { return }
                    let tokens = max(session.usage?.counts.total ?? 0, watch.eventTokens)
                    let (check, fired) = watch.check(
                        at: clock.now, content: content, tokens: tokens, lease: status, agents: agents)
                    continuation.yield(.check(check))
                    if let fired {
                        if watch.requestStop(fired) { continuation.yield(.fired(fired)) }
                        return
                    }
                }
            }
            var events: [SessionEvent] = []
            for await event in session.events {
                if events.isEmpty { await monitor.capture.refreshProcessIdentity(session) }
                events.append(event)
                if let fired = watch.observe(event, at: clock.now), watch.requestStop(fired) {
                    continuation.yield(.fired(fired))
                }
                if case .message = event { continuation.yield(.message) }
            }
            watch.endEvents()
            checker.cancel()
            await checker.value
            let report = await watch.stopReport()
            let fired = watch.fired
            let record = try await monitor.capture.capture(
                item: item, account: adapter.provider, worktree: worktree, baseCommit: baseCommit, events: events,
                lines: session.transcript?.lines ?? [],
                exit: RunawaySupervision.exitClass(events, adapter: adapter, stopRequested: watch.stopping, fired: fired),
                startedAt: startedAt, lease: watch.lease, runaway: fired,
                tokenChecks: watch.checks.map { TokenCheck(at: $0.at, tokens: $0.tokens) })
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
                record: record, stop: fired, stopReport: report, parked: parked, checks: watch.checks, events: events,
                rules: watch.rules(noProgress: monitor.settings))
        }
    }

    /// How the session's exit is recorded. A session a rule stopped is `killed`, whatever the CLI
    /// printed first: Claude Code in print mode reports a successful turn while a background
    /// command still runs, and exits 0 when interrupted, which the classifier alone reads as
    /// `completed` (B-14). Any other end is the adapter's own classification.
    static func exitClass(
        _ events: [SessionEvent], adapter: any AgentAdapter, stopRequested: Bool, fired: RunawayStop?
    ) -> ExitClass {
        if fired != nil { return .killed }
        return adapter.classifyExit(events, stopRequested: stopRequested)
    }

    /// The content tree and lease from the latest interval check, as read by the live session.
    var liveReading: LiveReading? { watch.liveReading }

    struct LiveReading: Sendable {
        var content: String?
        var lease: LeaseStatus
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
        var start: Date?
        var burn: BurnRateRule?
        var children = ChildAgentRule(maximum: nil)
        var ceiling = SessionCeilingRule(limits: SessionLimits())
        var turns = 0
        var lastCheck: Date?
        var leaseWaiting: TimeInterval = 0
        var content: String?
        var eventTokens = 0
        var lease = LeaseRecord()
        var checks: [RunawayCheck] = []
        var liveReading: RunawaySupervision.LiveReading?
        var eventsEnded = false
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
    var liveReading: RunawaySupervision.LiveReading? { state.withLock { $0.liveReading } }

    func endEvents() { state.withLock { $0.eventsEnded = true } }

    /// Sets the rules read from the account's history and limits (S-24), before any event is read.
    func configure(start: Date, burn: BurnRateRule, children: ChildAgentRule, ceiling: SessionCeilingRule) {
        state.withLock { state in
            state.start = start
            state.lastCheck = start
            state.burn = burn
            state.children = children
            state.ceiling = ceiling
        }
    }

    /// Every rule as it reads for the session's account.
    func rules(noProgress settings: RunawaySettings) -> [RunawayRuleStatus] {
        state.withLock { state in
            [
                RunawayRuleStatus(rule: RepetitionRule.name, status: "more than \(state.repetition.limit) in a row"),
                RunawayRuleStatus(
                    rule: NoProgressRule.name, status: "\(BurnRateRule.format(settings.quiet / 60)) quiet minutes"),
                RunawayRuleStatus(rule: BurnRateRule.name, status: state.burn?.status ?? "not read"),
                RunawayRuleStatus(rule: ChildAgentRule.name, status: state.children.status),
                RunawayRuleStatus(rule: SessionCeilingRule.lengthName, status: state.ceiling.lengthStatus),
                RunawayRuleStatus(rule: SessionCeilingRule.turnsName, status: state.ceiling.turnsStatus),
            ]
        }
    }

    /// Starts no-progress from the worktree's content at the start.
    func begin(_ rule: NoProgressRule, content: String?) {
        state.withLock { state in
            state.noProgress = rule
            state.content = content
        }
    }

    /// Takes one event through the repetition and turn rules, and keeps any token report.
    func observe(_ event: SessionEvent, at time: Date) -> RunawayStop? {
        state.withLock { state in
            if case .tokens(let counts) = event { state.eventTokens += counts.total }
            let repeated = state.repetition.observe(event, at: time)
            guard case .toolCall = event else { return repeated }
            state.turns += 1
            return repeated ?? state.ceiling.check(at: time, turns: state.turns)
        }
    }

    /// Takes one check through the no-progress, burn-rate, child-agent and maximum-length rules,
    /// and keeps the strongest lease use seen. The interval since the last check counts as lease
    /// waiting when this reading shows a lease waited on. `agents` is nil when they were not read.
    func check(
        at now: Date, content: String?, tokens: Int, lease: LeaseStatus, agents: [ProcessEntry]? = nil
    ) -> (RunawayCheck, RunawayStop?) {
        state.withLock { state in
            let leases: [Lease] = if case .read(let read) = lease { read } else { [] }
            if lease.use > state.lease.use {
                state.lease = LeaseRecord(use: lease.use, leases: leases, at: now)
            }
            let start = state.start ?? now
            if leases.contains(where: { $0.state == .waiting }) {
                state.leaseWaiting += now.timeIntervalSince(state.lastCheck ?? start)
            }
            state.lastCheck = now
            let elapsed = now.timeIntervalSince(start)
            let changed = content.map { $0 != state.content }
            if let content { state.content = content }
            // Every check reaches the burn rule, so its start-up mark is set at the first one due.
            let burned = state.burn?.check(at: now, start: start, tokens: tokens)
            let fired = state.noProgress?.check(at: now, content: content, tokens: tokens, lease: lease)
                ?? burned
                ?? agents.flatMap { state.children.check(at: now, agents: $0) }
                ?? state.ceiling.check(at: now, elapsed: elapsed, leaseWaiting: state.leaseWaiting)
            let check = RunawayCheck(
                at: now, contentChanged: changed, tokens: tokens, lease: lease.description,
                quietSeconds: state.noProgress?.quietFor(at: now) ?? 0, fired: fired?.rule,
                tokensPerMinute: BurnRateRule.rate(at: now, start: start, tokens: tokens),
                childAgents: agents?.count, activeSeconds: max(0, elapsed - state.leaseWaiting))
            state.checks.append(check)
            state.liveReading = RunawaySupervision.LiveReading(content: content, lease: lease)
            return (check, fired)
        }
    }

    /// Starts the one clean stop, for `fired` or, when nil, for a reason outside the rules.
    /// False when a stop was already under way.
    func requestStop(_ fired: RunawayStop?) -> Bool {
        let stop = stop
        return state.withLock { state in
            guard !state.stopping, !state.eventsEnded else { return false }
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

    /// Update the shared supervision rules while retaining the account cards' limits.
    func updateRunawayRules(_ settings: RunawaySettings) throws {
        try setRunawaySettings(runawaySettings().takingRules(of: settings))
    }

    public func setRunawaySettings(_ settings: RunawaySettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: RunawaySettings.settingKey)
    }
}
