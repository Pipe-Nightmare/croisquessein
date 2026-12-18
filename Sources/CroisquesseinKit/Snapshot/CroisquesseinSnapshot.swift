import Foundation

/// Everything a view reads, as plain Codable state. Every view is built from a snapshot, so a
/// capture can draw it from a JSON file without a running engine.
///
/// A hub file (LANES.md): each slice adds its part of the state in its own file under
/// `Snapshot/` and one optional property here, so state files written before it still decode.
public struct CroisquesseinSnapshot: Codable, Equatable, Sendable {
    /// The newest snapshot format this build reads.
    public static let currentVersion = 1

    /// The snapshot format, `1` today. A state file from a newer format is refused.
    public var version: Int

    /// Every account and whether the runtime store opened (S-08). Absent from a state file: none.
    public var accounts: AccountsState
    /// The ranked queue and owed decisions from the work source (S-31). Absent: no work source set.
    public var queue: QueueState
    /// The moment the snapshot describes (S-32). Views compute ages and countdowns from it, never
    /// from the wall clock, so a capture of the same state draws the same pixels. ISO 8601 text in
    /// a state file. Absent: nil, and each view says what it falls back to.
    public var now: Date?
    /// Each tool's canary (S-13). Absent: no canary rendered or run.
    public var config: ConfigState
    /// Each account's usage windows (S-26). Absent: every window reads "no data".
    public var ledger: LedgerState
    /// The account's remote CI queue (S-69). Absent: no command set, every runner kind "no data".
    public var remoteCI: RemoteCIState
    /// The sessions Croisquessein has started (S-39, then S-35). Absent: none.
    public var sessions: SessionsState
    /// The decision log (S-36). Absent: no decision logged.
    public var decisions: DecisionsState
    /// Each account's rules and session limits, as its card shows them (S-57). Absent: the defaults.
    public var rules: AccountRulesState
    /// Each account's figures over 7 and 30 days, split by config commit (S-55). Absent: none worked out.
    public var metrics: MetricsState
    /// Effect checks for accepted improvements. Absent before the live metrics producer supplies them.
    public var improvements: ImprovementState?
    /// The gate or digest the window shows. S-88 connects this to the agent’s run.
    public var runCheckpoint: RunCheckpoint?
    /// Current requests for human attention (S-51). Absent: an empty inbox.
    public var inbox: InboxState
    /// The run control's presentation, when supplied by a capture.
    public var runControl: RunControlState?
    /// The background agent's run, when the state came from a live agent.
    public var hostedRun: HostedRunState?
    /// Queue journeys by Board item id (S-96). S-92 supplies these from the live service.
    public var journeys: [String: JourneyState]?
    /// When the Studio recorded each item's latest outcome, by item id (S-101). The remote Board
    /// orders its recent outcomes by it. ISO 8601 text in a state file. Absent: no recent outcomes.
    public var outcomeTimes: [String: Date]?
    /// Every stored attempt and what came of it (S-137), read from the store so a result outlives
    /// its queue row and a relaunch. Absent: nil, which views read as history unavailable.
    public var results: ResultHistory?
    /// Each item on its way to master and what the evidence says of it (S-138). Absent: nil, which
    /// views read as nothing followed.
    public var landing: LandingState?

    public init(
        version: Int = CroisquesseinSnapshot.currentVersion, accounts: AccountsState = AccountsState(),
        queue: QueueState = QueueState(), now: Date? = nil, config: ConfigState = ConfigState(),
        ledger: LedgerState = LedgerState(), remoteCI: RemoteCIState = RemoteCIState(),
        sessions: SessionsState = SessionsState(), decisions: DecisionsState = DecisionsState(),
        rules: AccountRulesState = AccountRulesState(), metrics: MetricsState = MetricsState(),
        runCheckpoint: RunCheckpoint? = nil, inbox: InboxState = InboxState(), runControl: RunControlState? = nil,
        journeys: [String: JourneyState]? = nil, improvements: ImprovementState? = nil, hostedRun: HostedRunState? = nil,
        outcomeTimes: [String: Date]? = nil, results: ResultHistory? = nil, landing: LandingState? = nil
    ) {
        self.version = version
        self.accounts = accounts
        self.queue = queue
        self.now = now
        self.config = config
        self.ledger = ledger
        self.remoteCI = remoteCI
        self.sessions = sessions
        self.decisions = decisions
        self.rules = rules
        self.metrics = metrics
        self.runCheckpoint = runCheckpoint
        self.inbox = inbox
        self.runControl = runControl
        self.hostedRun = hostedRun
        self.journeys = journeys
        self.improvements = improvements
        self.outcomeTimes = outcomeTimes
        self.results = results
        self.landing = landing
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case accounts
        case queue
        case now
        case config
        case ledger
        case remoteCI
        case sessions
        case decisions
        case rules
        case metrics
        case runCheckpoint
        case inbox
        case runControl
        case hostedRun
        case journeys
        case improvements
        case outcomeTimes
        case results
        case landing
    }

    /// `version` is required; every other part is optional, so older state files still decode.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        accounts = try container.decodeIfPresent(AccountsState.self, forKey: .accounts) ?? AccountsState()
        queue = try container.decodeIfPresent(QueueState.self, forKey: .queue) ?? QueueState()
        now = try container.decodeIfPresent(String.self, forKey: .now).map {
            try ISO8601Text.date($0, key: CodingKeys.now, in: container)
        }
        config = try container.decodeIfPresent(ConfigState.self, forKey: .config) ?? ConfigState()
        ledger = try container.decodeIfPresent(LedgerState.self, forKey: .ledger) ?? LedgerState()
        remoteCI = try container.decodeIfPresent(RemoteCIState.self, forKey: .remoteCI) ?? RemoteCIState()
        sessions = try container.decodeIfPresent(SessionsState.self, forKey: .sessions) ?? SessionsState()
        decisions = try container.decodeIfPresent(DecisionsState.self, forKey: .decisions) ?? DecisionsState()
        rules = try container.decodeIfPresent(AccountRulesState.self, forKey: .rules) ?? AccountRulesState()
        metrics = try container.decodeIfPresent(MetricsState.self, forKey: .metrics) ?? MetricsState()
        runCheckpoint = try container.decodeIfPresent(RunCheckpoint.self, forKey: .runCheckpoint)
        inbox = try container.decodeIfPresent(InboxState.self, forKey: .inbox) ?? InboxState()
        runControl = try container.decodeIfPresent(RunControlState.self, forKey: .runControl)
        hostedRun = try container.decodeIfPresent(HostedRunState.self, forKey: .hostedRun)
        journeys = try container.decodeIfPresent([String: JourneyState].self, forKey: .journeys)
        improvements = try container.decodeIfPresent(ImprovementState.self, forKey: .improvements)
        outcomeTimes = try container.decodeIfPresent([String: String].self, forKey: .outcomeTimes)?.mapValues {
            try ISO8601Text.date($0, key: CodingKeys.outcomeTimes, in: container)
        }
        results = try container.decodeIfPresent(ResultHistory.self, forKey: .results)
        landing = try container.decodeIfPresent(LandingState.self, forKey: .landing)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(accounts, forKey: .accounts)
        try container.encode(queue, forKey: .queue)
        try container.encodeIfPresent(now.map(ISO8601Text.text), forKey: .now)
        try container.encode(config, forKey: .config)
        try container.encode(ledger, forKey: .ledger)
        try container.encode(remoteCI, forKey: .remoteCI)
        try container.encode(sessions, forKey: .sessions)
        try container.encode(decisions, forKey: .decisions)
        try container.encode(rules, forKey: .rules)
        try container.encode(metrics, forKey: .metrics)
        try container.encodeIfPresent(runCheckpoint, forKey: .runCheckpoint)
        if !inbox.entries.isEmpty { try container.encode(inbox, forKey: .inbox) }
        try container.encodeIfPresent(runControl, forKey: .runControl)
        try container.encodeIfPresent(hostedRun, forKey: .hostedRun)
        try container.encodeIfPresent(journeys, forKey: .journeys)
        try container.encodeIfPresent(improvements, forKey: .improvements)
        try container.encodeIfPresent(outcomeTimes?.mapValues(ISO8601Text.text), forKey: .outcomeTimes)
        try container.encodeIfPresent(results, forKey: .results)
        try container.encodeIfPresent(landing, forKey: .landing)
    }

    /// The state before any work source is set: nothing to show yet.
    public static let empty = CroisquesseinSnapshot()

    /// Decodes a state file, refusing a newer format. A failure names the field it failed on.
    public static func decode(from data: Data) throws(SnapshotDecodingError) -> CroisquesseinSnapshot {
        let snapshot: CroisquesseinSnapshot
        do {
            snapshot = try JSONDecoder().decode(CroisquesseinSnapshot.self, from: data)
        } catch let error as DecodingError {
            throw SnapshotDecodingError(error)
        } catch {
            throw SnapshotDecodingError(field: nil, reason: String(describing: error))
        }
        guard snapshot.version <= currentVersion else {
            throw SnapshotDecodingError(
                field: "version",
                reason: "is \(snapshot.version), newer than the \(currentVersion) this build reads")
        }
        return snapshot
    }
}

/// Why a state file did not decode, naming the field as a dotted path (`accounts[1].name`).
public struct SnapshotDecodingError: Error, Equatable, CustomStringConvertible {
    /// The failing field's path, or nil when the file is not JSON at all.
    public let field: String?
    public let reason: String

    public init(field: String?, reason: String) {
        self.field = field
        self.reason = reason
    }

    init(_ error: DecodingError) {
        switch error {
        case let .keyNotFound(key, context):
            self.init(field: Self.path(context.codingPath + [key]), reason: "is missing")
        case let .typeMismatch(type, context):
            self.init(field: Self.path(context.codingPath), reason: "is not a \(type)")
        case let .valueNotFound(type, context):
            self.init(field: Self.path(context.codingPath), reason: "is null, expected a \(type)")
        case let .dataCorrupted(context):
            let field = context.codingPath.isEmpty ? nil : Self.path(context.codingPath)
            let underlying = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            self.init(field: field, reason: underlying ?? context.debugDescription)
        @unknown default:
            self.init(field: nil, reason: String(describing: error))
        }
    }

    public var description: String {
        if let field { return "field '\(field)' \(reason)" }
        return "not a snapshot: \(reason)"
    }

    private static func path(_ keys: [any CodingKey]) -> String {
        guard !keys.isEmpty else { return "(root)" }
        var path = ""
        for key in keys {
            if let index = key.intValue {
                path += "[\(index)]"
            } else {
                path += path.isEmpty ? key.stringValue : ".\(key.stringValue)"
            }
        }
        return path
    }
}

// MARK: Overview (S-161)

extension CroisquesseinSnapshot {
    /// The morning summary this snapshot's own records give (S-161), for the latest scheduled time
    /// `minute` past midnight at or before `now`, covering the day before it. The same arithmetic
    /// as the notification (`MorningSummary`), over the records the window already holds: stored
    /// attempts and their outcomes, the decision log's parks, the Inbox, each account's cooldown and
    /// the sessions on the page. Nil without a moment, with a minute outside the day, or while the
    /// store's attempts cannot be read, so a missing history never reads as nothing landed.
    public func morningSummary(minute: Int, calendar: Calendar = .autoupdatingCurrent) -> MorningSummary? {
        guard let now, (0..<1440).contains(minute), let results, results.failure == nil,
              let cutoff = Self.scheduled(minute, atOrBefore: now, calendar: calendar),
              let since = calendar.date(byAdding: .day, value: -1, to: cutoff) else { return nil }
        let outcomes = results.results.compactMap { result -> OutcomeAction? in
            guard let step = result.step else { return nil }
            return OutcomeAction(
                item: result.item, outcome: result.reported, exit: result.exit, step: step, reason: result.reason ?? "",
                branch: result.branch, decision: result.decision, repository: result.repository, at: result.endedAt)
        }
        let parks = decisions.decisions.filter { $0.kind == .park }.map { logged in
            Decision(at: logged.at, run: logged.run, item: logged.item, repository: logged.repository, kind: logged.kind,
                     account: logged.account, reason: logged.reason)
        }
        var cooldowns: [Provider: Cooldown] = [:]
        for account in ledger.accounts {
            if let cooldown = account.cooldown { cooldowns[account.provider] = cooldown }
        }
        let ended = sessions.sessions.compactMap { session -> SessionRecord? in
            guard let startedAt = session.startedAt, let endedAt = session.endedAt else { return nil }
            return SessionRecord(
                item: session.item, account: session.provider, startedAt: startedAt, endedAt: endedAt, exit: .completed,
                worktree: session.worktree ?? "", tokens: TokenCounts(output: session.tokens ?? 0))
        }
        let input = MorningSummaryInput(
            outcomes: outcomes, decisions: parks, inbox: inbox, cooldowns: cooldowns, sessions: ended)
        return MorningSummary(since: since, cutoff: cutoff, input: input)
    }

    /// `minute` past midnight on the day of `now`, or on the day before when that is still ahead.
    static func scheduled(_ minute: Int, atOrBefore now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        func at(_ day: Date) -> Date? {
            calendar.nextDate(
                after: day.addingTimeInterval(-1),
                matching: DateComponents(hour: minute / 60, minute: minute % 60, second: 0),
                matchingPolicy: .nextTime, repeatedTimePolicy: .first)
        }
        guard let todays = at(today) else { return nil }
        if todays <= now { return todays }
        return calendar.date(byAdding: .day, value: -1, to: today).flatMap(at)
    }
}
