import Foundation

/// Each account's figures over 7 and 30 days, and the same figures split by config commit (S-55;
/// SPEC.md, Metrics and config versioning), as `MetricsQuery` worked them out from stored records.
/// Plain values, so the Metrics view (S-56) draws them from a state file.
public struct MetricsState: Codable, Equatable, Sendable {
    /// The fewest items a set of figures needs before it shows a rate; below it, every rate and the
    /// tokens per completed item read "too few items".
    public var minimumItems: Int
    /// One entry per account, in `Provider.allCases` order. Empty: no figures worked out yet.
    public var accounts: [AccountMetrics]
    /// Separately counted lifecycles. No stage data in older snapshots.
    public var itemPeriods: [ItemPeriod]
    public var workerCosts: [WorkerCosts]

    public init(minimumItems: Int = MetricsQuery.minimumCount, accounts: [AccountMetrics] = [],
                itemPeriods: [ItemPeriod] = [], workerCosts: [WorkerCosts] = []) {
        self.workerCosts = workerCosts
        self.minimumItems = minimumItems
        self.accounts = accounts
        self.itemPeriods = itemPeriods
    }

    /// `provider`'s figures, or nil when none were worked out.
    public func account(_ provider: Provider) -> AccountMetrics? {
        accounts.first { $0.account == provider }
    }

    /// The worker-stage lifecycle counts for the period of `days` days, or nil when none were worked
    /// out (S-160). Kept apart from the account totals, which count sessions.
    public func itemPeriod(days: Int) -> ItemPeriod? {
        itemPeriods.first { $0.days == days }
    }

    /// The worker-stage costs for the period of `days` days, or nil when none were worked out (S-160).
    public func workerCosts(days: Int) -> WorkerCosts? {
        workerCosts.first { $0.days == days }
    }

    private enum CodingKeys: String, CodingKey {
        case minimumItems, accounts, itemPeriods, workerCosts
    }

    /// Every field is optional, so a state file without figures still decodes.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        minimumItems = try container.decodeIfPresent(Int.self, forKey: .minimumItems) ?? MetricsQuery.minimumCount
        workerCosts = try container.decodeIfPresent([WorkerCosts].self, forKey: .workerCosts) ?? []
        itemPeriods = try container.decodeIfPresent([ItemPeriod].self, forKey: .itemPeriods) ?? []
        accounts = try container.decodeIfPresent([AccountMetrics].self, forKey: .accounts) ?? []
    }
}

/// One account's figures, one entry per period.
public struct AccountMetrics: Codable, Equatable, Sendable {
    public var account: Provider
    /// The 7-day period, then the 30-day one.
    public var periods: [PeriodMetrics]

    public init(account: Provider, periods: [PeriodMetrics]) {
        self.account = account
        self.periods = periods
    }

    /// The period of `days` days, or nil when it was not worked out.
    public func period(days: Int) -> PeriodMetrics? {
        periods.first { $0.days == days }
    }
}

/// An account's figures over the `days` days up to the moment they were worked out, and split by
/// the config commit each session ran under.
public struct PeriodMetrics: Codable, Equatable, Sendable {
    public var days: Int
    public var figures: MetricsFigures
    /// One entry per commit any of the account's sessions in the period ran under, in the order
    /// the commits were first seen. A session before the first render reads `no commit`.
    public var commits: [CommitMetrics]

    public init(days: Int, figures: MetricsFigures, commits: [CommitMetrics]) {
        self.days = days
        self.figures = figures
        self.commits = commits
    }

    /// The figures for `commit`, or nil when no session of the period ran under it.
    public func commit(_ commit: String) -> MetricsFigures? {
        commits.first { $0.commit == commit }?.figures
    }

    /// The configuration `commit` is compared with (S-160): of the commits this account's sessions
    /// ran under in this same period, the one first used most recently before `commit` was. Nil for
    /// the earliest, and for a commit with no first use (`no commit`), which has no place in the
    /// configuration history. A comparison never reaches into another account or period.
    public func commit(before commit: String) -> CommitMetrics? {
        guard let since = commits.first(where: { $0.commit == commit })?.firstSeenAt else { return nil }
        return commits
            .compactMap { entry in entry.firstSeenAt.flatMap { $0 < since ? (entry, $0) : nil } }
            .max { $0.1 < $1.1 }?.0
    }
}

/// The figures for the sessions that ran under one config commit.
public struct CommitMetrics: Codable, Equatable, Sendable {
    /// The commit as a session records it: its sha, with ` (dirty)` when the source had changes.
    public var commit: String
    /// The first observed use across all accounts, including sessions before this period.
    public var firstSeenAt: Date?
    public var figures: MetricsFigures

    public init(commit: String, figures: MetricsFigures, firstSeenAt: Date? = nil) {
        self.commit = commit
        self.firstSeenAt = firstSeenAt
        self.figures = figures
    }

    private enum CodingKeys: String, CodingKey {
        case commit, firstSeenAt, figures
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        commit = try container.decode(String.self, forKey: .commit)
        firstSeenAt = try container.decodeIfPresent(String.self, forKey: .firstSeenAt).map {
            try ISO8601Text.date($0, key: CodingKeys.firstSeenAt, in: container)
        }
        figures = try container.decode(MetricsFigures.self, forKey: .figures)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(commit, forKey: .commit)
        try container.encodeIfPresent(firstSeenAt.map(ISO8601Text.text), forKey: .firstSeenAt)
        try container.encode(figures, forKey: .figures)
    }
}

/// One set of figures: SPEC.md's list, with the counts behind each rate.
public struct MetricsFigures: Codable, Equatable, Sendable {
    /// Sessions that ended in the period.
    public var sessions: Int
    /// Items those sessions worked on.
    public var items: Int
    /// Whether `items` is under the minimum, so no rate is shown.
    public var tooFewItems: Bool
    /// Items completed in the period, by tier 1, 2 and 3; an untiered item counts as tier 2.
    public var completed: [TierCount]
    /// Items whose first session ran here and closed them with no other session.
    public var firstAttempt: MetricsRatio
    /// Items moved up a tier, or parked at tier 3, after a failure here, out of `items`.
    public var escalation: MetricsRatio
    /// Items handed off from this account, out of `items`.
    public var handoff: MetricsRatio
    /// Every token the period's sessions reported.
    public var tokens: Int
    /// `tokens` over the items completed, to the nearest token: nil when too few items or none
    /// completed.
    public var tokensPerCompletedItem: Int?
    /// Seconds the account spent cooling inside the period (S-27).
    public var cooldownSeconds: Int
    /// Sessions a runaway rule stopped (S-23, S-24).
    public var runawayStops: Int

    public init(
        sessions: Int, items: Int, tooFewItems: Bool, completed: [TierCount], firstAttempt: MetricsRatio,
        escalation: MetricsRatio, handoff: MetricsRatio, tokens: Int, tokensPerCompletedItem: Int?,
        cooldownSeconds: Int, runawayStops: Int
    ) {
        self.sessions = sessions
        self.items = items
        self.tooFewItems = tooFewItems
        self.completed = completed
        self.firstAttempt = firstAttempt
        self.escalation = escalation
        self.handoff = handoff
        self.tokens = tokens
        self.tokensPerCompletedItem = tokensPerCompletedItem
        self.cooldownSeconds = cooldownSeconds
        self.runawayStops = runawayStops
    }

    /// Every item completed in the period, of any tier.
    public var completedItems: Int { completed.reduce(0) { $0 + $1.items } }

    /// The items completed at `tier`.
    public func completed(tier: Int) -> Int {
        completed.first { $0.tier == tier }?.items ?? 0
    }
}

/// How many items of a tier were completed.
public struct TierCount: Codable, Equatable, Sendable {
    public var tier: Int
    public var items: Int

    public init(tier: Int, items: Int) {
        self.tier = tier
        self.items = items
    }
}

/// A rate with the counts behind it: `count` of `of`, and the rate itself unless there were too
/// few items or nothing to count.
public struct MetricsRatio: Codable, Equatable, Sendable, CustomStringConvertible {
    public var count: Int
    public var of: Int
    /// `count / of`, or nil when the figures have too few items or `of` is 0.
    public var rate: Double?
    /// `75% (3 of 4)`, `too few items`, or `none` when there was nothing to count.
    public var text: String

    public init(count: Int, of: Int, tooFewItems: Bool) {
        self.count = count
        self.of = of
        if tooFewItems {
            rate = nil
            text = MetricsRatio.tooFew
        } else if of == 0 {
            rate = nil
            text = "none"
        } else {
            let rate = Double(count) / Double(of)
            self.rate = rate
            text = "\(Int((rate * 100).rounded()))% (\(count) of \(of))"
        }
    }

    /// What a rate reads when its figures have too few items.
    public static let tooFew = "too few items"

    public var description: String { text }
}

/// Rates follow the item's first substantive launch. Deliveries follow closure.
public struct ItemPeriod: Codable, Equatable, Sendable {
    public let days: Int
    public let firstPass, repair, cheapEscalation, firstFinish: MetricsRatio
    /// Launch counts follow execution time. Selection is separate from observation.
    public let fastLaunch: MetricsRatio
    public let fallbacks, unconfirmed: Int
    public let pending, failed, unknown, delivered: Int
}
