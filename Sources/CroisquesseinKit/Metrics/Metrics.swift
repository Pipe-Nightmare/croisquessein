import Foundation

/// The stored records the figures are worked out from (S-55), as plain values: each session
/// (S-21), each item's closing outcome (S-41), each hand-off (S-22), each escalation (S-48), the
/// tier each dispatch read (S-75's inputs) and each cooldown (S-27). Nothing here asks a model.
public struct MetricsRecords: Equatable, Sendable {
    public struct Session: Equatable, Sendable {
        public var item: String
        public var account: Provider
        public var startedAt: Date
        public var endedAt: Date
        /// Every token the session reported.
        public var tokens: Int
        /// The config commit it ran under, as `CommitMetrics.commit` names it.
        public var commit: String
        /// Whether a runaway rule stopped it.
        public var runaway: Bool
        var sourceSHA: String?
        var diffstat: String
        var failedOrCrashed: Bool
        var leaseHeldSeconds: Double?

        public init(
            item: String, account: Provider, startedAt: Date, endedAt: Date, tokens: Int, commit: String,
            runaway: Bool = false, sourceSHA: String? = nil, diffstat: String = "",
            failedOrCrashed: Bool = false, leaseHeldSeconds: Double? = nil
        ) {
            self.item = item
            self.account = account
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.tokens = tokens
            self.commit = commit
            self.runaway = runaway
            self.sourceSHA = sourceSHA
            self.diffstat = diffstat
            self.failedOrCrashed = failedOrCrashed
            self.leaseHeldSeconds = leaseHeldSeconds
        }
    }

    /// Something that happened to an item at a time: closed, handed off, escalated or dispatched.
    public struct Event: Equatable, Sendable {
        public var item: String
        public var at: Date
        /// For a hand-off, the account it left; for a dispatch, nil.
        public var account: Provider?
        /// For a dispatch, the tier it read; nil when untiered.
        public var tier: Int?

        public init(item: String, at: Date, account: Provider? = nil, tier: Int? = nil) {
            self.item = item
            self.at = at
            self.account = account
            self.tier = tier
        }
    }

    public struct Cooldown: Equatable, Sendable {
        public var account: Provider
        public var since: Date
        public var until: Date

        public init(account: Provider, since: Date, until: Date) {
            self.account = account
            self.since = since
            self.until = until
        }
    }

    var launches: [StageOutcomes.Launch] = []
    var stageActions: [OutcomeAction] = []
    var parents: [String: ParentUsage] = [:]
    var dispositions: [Decision] = []
    public var sessions: [Session]
    /// Each item's `closed` outcome step.
    public var closes: [Event]
    /// Each hand-off, with the account it left.
    public var handoffs: [Event]
    /// Each escalation: the failure that made an item's second at one tier.
    public var escalations: [Event]
    /// Each dispatch, with the tier it read.
    public var dispatches: [Event]
    public var cooldowns: [Cooldown]

    public init(
        sessions: [Session] = [], closes: [Event] = [], handoffs: [Event] = [], escalations: [Event] = [],
        dispatches: [Event] = [], cooldowns: [Cooldown] = []
    ) {
        self.sessions = sessions
        self.closes = closes
        self.handoffs = handoffs
        self.escalations = escalations
        self.dispatches = dispatches
        self.cooldowns = cooldowns
    }
}

/// Works out each account's figures from `MetricsRecords` (SPEC.md, Metrics and config versioning;
/// [D-54](../../../DECISIONS.md)). A period of `days` days is the time after `now` minus the days,
/// up to and including `now`; a session belongs to it when it ended in it, an event when it
/// happened in it.
///
/// Each item event is put down to the session it follows: the item's latest session that ended at
/// or before it, and so to that session's account and commit. A completion is put down to the
/// session that closed the item, at the tier its latest dispatch read by then (untiered, or never
/// dispatched, as tier 2, as S-48 reads it). A first attempt is an item's first session; it
/// succeeded when the item closed with no other session. A cooldown is put down to the account's
/// latest session that ended at or before it began. Rates count items, and a set of figures with
/// fewer items than the minimum shows "too few items" instead of any rate.
public struct Metrics: Sendable {
    public let records: MetricsRecords
    public let now: Date
    public let minimumItems: Int
    private let firstSeenByCommit: [String: Date]
    /// The periods worked out, in days.
    public static let periods = [7, 30]

    public init(records: MetricsRecords, now: Date, minimumItems: Int = MetricsQuery.minimumCount) {
        var sorted = records
        sorted.sessions.sort { ($0.endedAt, $0.startedAt) < ($1.endedAt, $1.startedAt) }
        self.records = sorted
        self.now = now
        self.minimumItems = minimumItems
        firstSeenByCommit = Dictionary(
            sorted.sessions.lazy.filter { $0.endedAt <= now }.map { ($0.commit, $0.startedAt) },
            uniquingKeysWith: min)
    }

    /// Every account's figures for every period, and per commit.
    public var state: MetricsState {
        let stages = StageOutcomes(records: records, now: now)
        return MetricsState(minimumItems: minimumItems, accounts: Provider.allCases.map { account in
            AccountMetrics(account: account, periods: Self.periods.map { period(account, days: $0) })
        }, itemPeriods: stages.items.isEmpty ? [] : Self.periods.map {
            stages.period(days: $0, now: now, minimum: minimumItems)
        }, workerCosts: stages.items.isEmpty ? [] : Self.periods.map {
            WorkerCosts(days: $0, now: now, stages: stages, records: records)
        })
    }

    /// `account`'s figures over `days` days, whole and per commit.
    public func period(_ account: Provider, days: Int) -> PeriodMetrics {
        let start = now - TimeInterval(days) * 86_400
        var commits: [String] = []
        for session in records.sessions where session.account == account && within(session.endedAt, from: start) {
            if !commits.contains(session.commit) { commits.append(session.commit) }
        }
        return PeriodMetrics(
            days: days, figures: figures(account, from: start, commit: nil),
            commits: commits.map { commit in
                CommitMetrics(
                    commit: commit, figures: figures(account, from: start, commit: commit),
                    firstSeenAt: firstSeenByCommit[commit])
            })
    }

    /// `account`'s figures from `start`, for its sessions under `commit`, or all of them when nil.
    public func figures(_ account: Provider, from start: Date, commit: String?) -> MetricsFigures {
        figures(account: account, from: start, commit: commit)
    }

    func figures(
        account: Provider? = nil, from start: Date, commit: String? = nil, startedAtOrAfter: Date? = nil
    ) -> MetricsFigures {
        func here(_ session: MetricsRecords.Session?) -> Bool {
            guard let session else { return false }
            return (account == nil || session.account == account) && (commit == nil || session.commit == commit)
                && (startedAtOrAfter.map { session.startedAt >= $0 } ?? true)
        }
        let sessions = records.sessions.filter { here($0) && within($0.endedAt, from: start) }
        let items = Set(sessions.map(\.item))
        let tooFew = items.count < minimumItems

        var completedByTier: [Int: Set<String>] = [:]
        for close in records.closes where within(close.at, from: start) {
            guard let closing = following(close), here(closing) else { continue }
            completedByTier[tier(of: close.item, at: closing.startedAt), default: []].insert(close.item)
        }
        let completed = (1...3).map { TierCount(tier: $0, items: completedByTier[$0]?.count ?? 0) }
        let completedItems = completed.reduce(0) { $0 + $1.items }

        var attempts = 0
        var firstTime = 0
        for item in Set(records.sessions.map(\.item)) {
            let all = records.sessions.filter { $0.item == item }
            guard let first = all.min(by: { ($0.startedAt, $0.endedAt) < ($1.startedAt, $1.endedAt) }),
                  here(first), within(first.endedAt, from: start) else { continue }
            attempts += 1
            let closed = records.closes.contains { $0.item == item }
            let handedOff = records.handoffs.contains { $0.item == item }
            let escalated = records.escalations.contains { $0.item == item }
            if all.count == 1, closed, !handedOff, !escalated { firstTime += 1 }
        }

        func itemsFollowing(_ events: [MetricsRecords.Event]) -> Int {
            Set(events.filter { within($0.at, from: start) && here(following($0)) }.map(\.item)).count
        }
        let handoffs = records.handoffs.filter { account == nil || $0.account == nil || $0.account == account }
        let tokens = sessions.reduce(0) { $0 + $1.tokens }

        var cooling: [(Date, Date)] = []
        for cooldown in records.cooldowns where cooldown.account == account {
            let before = records.sessions.last { $0.account == account && $0.endedAt <= cooldown.since }
            if commit != nil, !here(before) { continue }
            let from = max(cooldown.since, start)
            let to = min(cooldown.until, now)
            if from < to { cooling.append((from, to)) }
        }

        return MetricsFigures(
            sessions: sessions.count, items: items.count, tooFewItems: tooFew, completed: completed,
            firstAttempt: MetricsRatio(count: firstTime, of: attempts, tooFewItems: tooFew),
            escalation: MetricsRatio(count: itemsFollowing(records.escalations), of: items.count, tooFewItems: tooFew),
            handoff: MetricsRatio(count: itemsFollowing(handoffs), of: items.count, tooFewItems: tooFew),
            tokens: tokens,
            tokensPerCompletedItem: tooFew || completedItems == 0
                ? nil : Int((Double(tokens) / Double(completedItems)).rounded()),
            cooldownSeconds: Int(Self.covered(cooling)), runawayStops: sessions.filter(\.runaway).count)
    }

    /// Whether `date` is in the period from `start` to now: after `start`, up to and including now.
    private func within(_ date: Date, from start: Date) -> Bool {
        date > start && date <= now
    }

    /// The item's latest session that ended at or before `event`.
    private func following(_ event: MetricsRecords.Event) -> MetricsRecords.Session? {
        records.sessions.last { $0.item == event.item && $0.endedAt <= event.at }
    }

    /// The tier `item`'s latest dispatch at or before `date` read, 1 to 3; tier 2 when untiered or
    /// never dispatched.
    private func tier(of item: String, at date: Date) -> Int {
        let latest = records.dispatches.filter { $0.item == item && $0.at <= date }.max { $0.at < $1.at }
        return min(max(latest?.tier ?? 2, 1), 3)
    }

    /// The seconds the intervals cover together, an overlap counted once.
    static func covered(_ intervals: [(Date, Date)]) -> TimeInterval {
        var total: TimeInterval = 0
        var current: (Date, Date)?
        for interval in intervals.sorted(by: { $0.0 < $1.0 }) {
            if let open = current, interval.0 <= open.1 {
                current = (open.0, max(open.1, interval.1))
            } else {
                if let open = current { total += open.1.timeIntervalSince(open.0) }
                current = interval
            }
        }
        if let open = current { total += open.1.timeIntervalSince(open.0) }
        return total
    }
}
