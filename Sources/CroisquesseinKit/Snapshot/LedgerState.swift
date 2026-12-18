import Foundation

/// Each account's usage windows, as the ledger last read them (S-26). Views read only this: the
/// Accounts card (S-33) shows each window's figure with its source, or "no data".
public struct LedgerState: Codable, Equatable, Sendable {
    /// One per provider, in `Provider.allCases` order.
    public var accounts: [AccountUsage]
    /// The best account now (S-37): the account Dispatch would pick for the next eligible item, or
    /// nil when nothing is eligible or no account may take it.
    public var bestAccount: Provider?
    /// Why no ledger could be opened over the store (S-152), so every account's usage is
    /// unavailable rather than merely unread; nil while one is open or before one is asked for.
    public var unavailable: String?

    public init(
        accounts: [AccountUsage] = Provider.allCases.map { AccountUsage(provider: $0) }, bestAccount: Provider? = nil,
        unavailable: String? = nil
    ) {
        self.accounts = accounts
        self.bestAccount = bestAccount
        self.unavailable = unavailable
    }

    public func account(_ provider: Provider) -> AccountUsage? {
        accounts.first { $0.provider == provider }
    }

    private enum CodingKeys: String, CodingKey {
        case accounts, bestAccount, unavailable
    }

    /// Absent `accounts`: every provider with no data, so a state file names only what it shows.
    /// Absent `bestAccount`: none. Absent `unavailable`: the ledger is open.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            accounts: try container.decodeIfPresent([AccountUsage].self, forKey: .accounts)
                ?? Provider.allCases.map { AccountUsage(provider: $0) },
            bestAccount: try container.decodeIfPresent(Provider.self, forKey: .bestAccount),
            unavailable: try container.decodeIfPresent(String.self, forKey: .unavailable))
    }
}

/// One account's usage: the newest good snapshot, how the last read went, any cooldown after a
/// limit error (S-27), each window's reading (the cooldown's full inferred window over the
/// snapshot's figure for it, or the estimate where nothing better exists), whether its usage lets
/// it take new work (S-28), and its capacity profile (S-29).
public struct AccountUsage: Codable, Equatable, Sendable {
    public var provider: Provider
    /// The newest good snapshot. A failed read never clears it.
    public var snapshot: UsageSnapshot?
    /// When the source was last read without failing.
    public var readAt: Date?
    /// Why the last read gave no snapshot when nothing was wrong (no status file yet), or nil.
    public var note: String?
    /// The latest read's failure, or nil when it did not fail.
    public var failure: UsageFailure?
    /// The cooldown a limit error started, until its probe returns the account to work.
    public var cooldown: Cooldown?
    /// Every cooling and return to work since the ledger opened, oldest first.
    public var cooldownLog: [CooldownEvent]
    /// Whether the account's usage lets it take new work (cooling, reserve, weekly pacing), as the
    /// ledger last judged it under the account rules (S-28). Its pause and canary are not here.
    public var eligibility: Eligibility
    /// The earliest reset still ahead among the windows, the cooled one's included, when the ledger
    /// last judged the account (S-30); nil when none is known.
    public var nextReset: Date?
    /// The estimated figures (S-29): tokens over capacity, for only the windows with no cooldown and
    /// no reported figure whose reset is still ahead, as the ledger last judged them. Never stored.
    public var estimate: UsageSnapshot?
    /// Each window's capacity profile, as the ledger last judged it: its tokens, items completed by
    /// tier, capacity with its evidence, and estimate (S-29). Empty windows are left out.
    public var capacity: [CapacityWindow]
    /// The account's label as its usage adapter verified it (S-152), such as the login's display
    /// name; nil when the adapter supplies none, which no shipped source does yet. Views then name
    /// the provider and say its identity is unknown, never guess one.
    public var label: String?

    /// `eligibility` defaults to what the cooldown alone gives: cooling while there is one.
    public init(
        provider: Provider, snapshot: UsageSnapshot? = nil, readAt: Date? = nil, note: String? = nil,
        failure: UsageFailure? = nil, cooldown: Cooldown? = nil, cooldownLog: [CooldownEvent] = [],
        eligibility: Eligibility? = nil, nextReset: Date? = nil, estimate: UsageSnapshot? = nil,
        capacity: [CapacityWindow] = [], label: String? = nil
    ) {
        self.provider = provider
        self.label = Self.verified(label)
        self.snapshot = snapshot
        self.readAt = readAt
        self.note = note
        self.failure = failure
        self.cooldown = cooldown
        self.cooldownLog = cooldownLog
        self.eligibility = eligibility ?? cooldown.map { .cooling(until: $0.until) } ?? .eligible
        self.nextReset = nextReset
        self.estimate = estimate
        self.capacity = capacity
    }

    /// Every window, in `UsageWindowKind` order, each with its figure or "no data": the cooldown's,
    /// then the estimate's (which the ledger gives only where nothing better exists), then the
    /// snapshot's.
    public var windows: [UsageWindowReading] {
        UsageWindowKind.allCases.map { kind in
            if let cooldown, cooldown.window == kind {
                return UsageWindowReading(kind: kind, figure: cooldown.figure, source: .inferred, observedAt: cooldown.since)
            }
            if let estimate, let figure = estimate.window(kind) {
                return UsageWindowReading(kind: kind, figure: figure, source: .estimated, observedAt: estimate.observedAt)
            }
            return UsageWindowReading(
                kind: kind, figure: snapshot?.window(kind),
                source: snapshot?.source, observedAt: snapshot?.observedAt)
        }
    }

    public func window(_ kind: UsageWindowKind) -> UsageWindowReading {
        windows.first { $0.kind == kind } ?? UsageWindowReading(kind: kind)
    }

    private enum CodingKeys: String, CodingKey {
        case provider, snapshot, readAt, note, failure, windows, cooldown, cooldownLog, eligibility, refusals, nextReset
        case estimate, capacity, label
    }

    /// A label worth showing: trimmed, and nil when that leaves nothing.
    static func verified(_ label: String?) -> String? {
        guard let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// `windows` and `eligibility` are written for a reader of the file and never read: the
    /// windows are derived again, and the eligibility is read from `refusals` (absent: none, or
    /// cooling while there is a cooldown).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try container.decode(Provider.self, forKey: .provider)
        snapshot = try container.decodeIfPresent(UsageSnapshot.self, forKey: .snapshot)
        readAt = try container.decodeIfPresent(String.self, forKey: .readAt).map {
            try ISO8601Text.date($0, key: CodingKeys.readAt, in: container)
        }
        note = try container.decodeIfPresent(String.self, forKey: .note)
        failure = try container.decodeIfPresent(UsageFailure.self, forKey: .failure)
        cooldown = try container.decodeIfPresent(Cooldown.self, forKey: .cooldown)
        cooldownLog = try container.decodeIfPresent([CooldownEvent].self, forKey: .cooldownLog) ?? []
        eligibility = try container.decodeIfPresent([WorkRefusal].self, forKey: .refusals).map(Eligibility.init)
            ?? cooldown.map { .cooling(until: $0.until) } ?? .eligible
        nextReset = try container.decodeIfPresent(String.self, forKey: .nextReset).map {
            try ISO8601Text.date($0, key: CodingKeys.nextReset, in: container)
        }
        estimate = try container.decodeIfPresent(UsageSnapshot.self, forKey: .estimate)
        capacity = try container.decodeIfPresent([CapacityWindow].self, forKey: .capacity) ?? []
        // Optional metadata: a malformed label (not a string, or blank) reads as none rather than
        // refusing the account's usage with it.
        label = Self.verified((try? container.decodeIfPresent(String.self, forKey: .label)) ?? nil)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(provider, forKey: .provider)
        try container.encode(windows, forKey: .windows)
        try container.encode(eligibility.description, forKey: .eligibility)
        if !eligibility.refusals.isEmpty { try container.encode(eligibility.refusals, forKey: .refusals) }
        try container.encodeIfPresent(nextReset.map(ISO8601Text.text), forKey: .nextReset)
        try container.encodeIfPresent(snapshot, forKey: .snapshot)
        try container.encodeIfPresent(readAt.map(ISO8601Text.text), forKey: .readAt)
        try container.encodeIfPresent(note, forKey: .note)
        try container.encodeIfPresent(failure, forKey: .failure)
        try container.encodeIfPresent(cooldown, forKey: .cooldown)
        if !cooldownLog.isEmpty { try container.encode(cooldownLog, forKey: .cooldownLog) }
        try container.encodeIfPresent(estimate, forKey: .estimate)
        if !capacity.isEmpty { try container.encode(capacity, forKey: .capacity) }
        try container.encodeIfPresent(label, forKey: .label)
    }
}

/// One window as a view shows it: its percentage, reset and source, or "no data".
public struct UsageWindowReading: Codable, Equatable, Sendable {
    /// What a window with no figure reads.
    public static let noData = "no data"

    public var kind: UsageWindowKind
    public var usedPercent: Double?
    public var resetsAt: Date?
    /// Where the figure came from; nil with no figure.
    public var source: UsageSnapshot.Source?
    /// When the figure was seen; nil with no figure.
    public var observedAt: Date?

    public init(kind: UsageWindowKind, figure: UsageWindow? = nil, source: UsageSnapshot.Source? = nil, observedAt: Date? = nil) {
        self.kind = kind
        usedPercent = figure?.usedPercent
        resetsAt = figure?.resetsAt
        self.source = figure == nil ? nil : source
        self.observedAt = figure == nil ? nil : observedAt
    }

    public var hasData: Bool { usedPercent != nil }

    /// The source's name (`reported`, `estimated`, `inferred`), or "no data".
    public var sourceName: String { source?.rawValue ?? Self.noData }

    private enum CodingKeys: String, CodingKey {
        case window, usedPercent, resetsAt, source, observedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(UsageWindowKind.self, forKey: .window)
        usedPercent = try container.decodeIfPresent(Double.self, forKey: .usedPercent)
        resetsAt = try container.decodeIfPresent(String.self, forKey: .resetsAt).map {
            try ISO8601Text.date($0, key: CodingKeys.resetsAt, in: container)
        }
        let sourceName = try container.decodeIfPresent(String.self, forKey: .source)
        source = sourceName.flatMap(UsageSnapshot.Source.init(rawValue:))
        observedAt = try container.decodeIfPresent(String.self, forKey: .observedAt).map {
            try ISO8601Text.date($0, key: CodingKeys.observedAt, in: container)
        }
    }

    /// A window with no figure is written `"source": "no data"`, with nothing else.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .window)
        try container.encode(sourceName, forKey: .source)
        try container.encodeIfPresent(usedPercent, forKey: .usedPercent)
        try container.encodeIfPresent(resetsAt.map(ISO8601Text.text), forKey: .resetsAt)
        try container.encodeIfPresent(observedAt.map(ISO8601Text.text), forKey: .observedAt)
    }
}

/// Why reading an account's usage source failed, and when.
public struct UsageFailure: Codable, Equatable, Sendable, CustomStringConvertible {
    public var at: Date
    public var reason: String

    public init(at: Date, reason: String) {
        self.at = at
        self.reason = reason
    }

    public var description: String { reason }

    private enum CodingKeys: String, CodingKey {
        case at, reason
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        at = try ISO8601Text.date(try container.decode(String.self, forKey: .at), key: CodingKeys.at, in: container)
        reason = try container.decode(String.self, forKey: .reason)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ISO8601Text.text(at), forKey: .at)
        try container.encode(reason, forKey: .reason)
    }
}
