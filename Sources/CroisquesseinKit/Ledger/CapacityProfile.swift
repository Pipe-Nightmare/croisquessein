import Foundation

/// How many tokens one account's window holds before its limit (SPEC.md, Capacity profiles):
/// the user's configured guess until evidence teaches a better one, with where it came from and
/// when, so a view can say where an estimate came from.
public struct Capacity: Codable, Equatable, Sendable {
    /// What the figure rests on.
    public enum Basis: String, Codable, Sendable {
        /// Settings → Account rules' guess for the window.
        case guess = "configured guess"
        /// A limit error: the tokens spent in the window when it hit.
        case limit = "limit error"
        /// A reported percentage, with the tokens spent in its window.
        case reported = "reported figure"
    }

    public var window: UsageWindowKind
    public var tokens: Int
    public var basis: Basis
    /// The evidence in words, the same in every locale: `a limit error at <time> after <n> tokens
    /// since <time>`, `reported <p>% with <n> tokens since <time>`, or `the configured guess`.
    public var evidence: String
    /// When it was learned; nil for the guess.
    public var learnedAt: Date?
    /// The reset of the window the evidence came from, when one was known. Once it passes, the
    /// window's tokens are counted from it.
    public var resetsAt: Date?

    public init(
        window: UsageWindowKind, tokens: Int, basis: Basis, evidence: String, learnedAt: Date? = nil,
        resetsAt: Date? = nil
    ) {
        self.window = window
        self.tokens = tokens
        self.basis = basis
        self.evidence = evidence
        self.learnedAt = learnedAt.map(UsageUnits.rounded)
        self.resetsAt = resetsAt.map(UsageUnits.rounded)
    }

    /// The guess for `kind` under `rule`, or nil when none is set.
    public static func guess(_ kind: UsageWindowKind, rule: AccountRule) -> Capacity? {
        guard let tokens = rule.capacityGuess(kind), tokens > 0 else { return nil }
        return Capacity(window: kind, tokens: tokens, basis: .guess, evidence: "the configured guess")
    }

    private enum CodingKeys: String, CodingKey {
        case window, tokens, basis, evidence, learnedAt, resetsAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            window: try container.decode(UsageWindowKind.self, forKey: .window),
            tokens: try container.decode(Int.self, forKey: .tokens),
            basis: try container.decode(Basis.self, forKey: .basis),
            evidence: try container.decode(String.self, forKey: .evidence),
            learnedAt: try container.decodeIfPresent(String.self, forKey: .learnedAt).map {
                try ISO8601Text.date($0, key: CodingKeys.learnedAt, in: container)
            },
            resetsAt: try container.decodeIfPresent(String.self, forKey: .resetsAt).map {
                try ISO8601Text.date($0, key: CodingKeys.resetsAt, in: container)
            })
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(window, forKey: .window)
        try container.encode(tokens, forKey: .tokens)
        try container.encode(basis, forKey: .basis)
        try container.encode(evidence, forKey: .evidence)
        try container.encodeIfPresent(learnedAt.map(ISO8601Text.text), forKey: .learnedAt)
        try container.encodeIfPresent(resetsAt.map(ISO8601Text.text), forKey: .resetsAt)
    }
}

/// One window of an account's capacity profile, as the ledger last judged it: where its token
/// count starts, the tokens Croisquessein's sessions spent in it, the items completed in it by
/// tier, the capacity it is measured against, and the estimate that gives.
public struct CapacityWindow: Codable, Equatable, Sendable {
    public var window: UsageWindowKind
    /// Where the window's count starts: its last known reset, or the start of the window that
    /// ends at its next known reset, or its length before now when no reset is known.
    public var since: Date
    /// Every token (input, output, cache writes and cache reads) of the account's sessions that
    /// ended in the window.
    public var tokens: Int
    /// Items with a session that completed in the window, by tier (`tier 1`, `untiered`).
    public var completed: [String: Int]
    /// The learned capacity, or the guess, or nil when neither is known.
    public var capacity: Capacity?
    /// `tokens` over `capacity`, whether or not a better figure is shown instead; nil without a
    /// capacity.
    public var estimatedPercent: Double?

    public init(
        window: UsageWindowKind, since: Date, tokens: Int = 0, completed: [String: Int] = [:],
        capacity: Capacity? = nil, estimatedPercent: Double? = nil
    ) {
        self.window = window
        self.since = UsageUnits.rounded(since)
        self.tokens = tokens
        self.completed = completed
        self.capacity = capacity
        self.estimatedPercent = estimatedPercent.map { UsageUnits.percent(hundredths: UsageUnits.hundredths($0)) }
    }

    /// Whether there is anything to show: a capacity, a token or a completed item.
    public var isEmpty: Bool { capacity == nil && tokens == 0 && completed.isEmpty }

    private enum CodingKeys: String, CodingKey {
        case window, since, tokens, completed, capacity, estimatedPercent
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            window: try container.decode(UsageWindowKind.self, forKey: .window),
            since: try ISO8601Text.date(try container.decode(String.self, forKey: .since), key: CodingKeys.since, in: container),
            tokens: try container.decodeIfPresent(Int.self, forKey: .tokens) ?? 0,
            completed: try container.decodeIfPresent([String: Int].self, forKey: .completed) ?? [:],
            capacity: try container.decodeIfPresent(Capacity.self, forKey: .capacity),
            estimatedPercent: try container.decodeIfPresent(Double.self, forKey: .estimatedPercent))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(window, forKey: .window)
        try container.encode(ISO8601Text.text(since), forKey: .since)
        try container.encode(tokens, forKey: .tokens)
        if !completed.isEmpty { try container.encode(completed, forKey: .completed) }
        try container.encodeIfPresent(capacity, forKey: .capacity)
        try container.encodeIfPresent(estimatedPercent, forKey: .estimatedPercent)
    }
}

/// Capacity profiles (S-29, SPEC.md, Usage ledger and session rules): per account and window,
/// the tokens Croisquessein's sessions spent and the items they completed, and the *estimated*
/// usage that gives over the account's capacity. An estimate is shown only for a window with
/// nothing better: no cooldown (*inferred*) and no reported figure whose reset is still ahead.
///
/// Capacity is learned from evidence only. A limit error fixes it at the tokens spent in the
/// window when it hit; a reported percentage above zero, with tokens spent in its window,
/// calibrates it to those tokens over that share. The newest evidence wins. With none, the
/// configured guess is used, and with no guess the window has no estimate.
public enum CapacityProfile {
    /// The account's profile at `now`: one window per kind, and the estimated snapshot of the
    /// windows with nothing better, or nil when none has one. `sessions` may hold any account's;
    /// `tiers` names each item's tier, and an item it does not name is `untiered`.
    public static func assess(
        _ account: AccountUsage, rule: AccountRule, learned: [UsageWindowKind: Capacity],
        sessions: [SessionRecord], tiers: [String: QueueItem.Tier] = [:], at now: Date
    ) -> (windows: [CapacityWindow], estimate: UsageSnapshot?) {
        var windows: [CapacityWindow] = []
        var estimated: [UsageWindow] = []
        for kind in UsageWindowKind.allCases {
            let resets = knownResets(kind, account: account, learned: learned[kind])
            let start = windowStart(kind, resets: resets, at: now)
            let spent = sessions.filter { $0.account == account.provider && $0.endedAt > start.since && $0.endedAt <= now }
            let tokens = spent.reduce(0) { $0 + $1.tokens.total }
            var completed: [String: Set<String>] = [:]
            for session in spent where session.exit == .completed {
                completed[(tiers[session.item] ?? .untiered).description, default: []].insert(session.item)
            }
            let capacity = learned[kind] ?? Capacity.guess(kind, rule: rule)
            let percent = capacity.flatMap { $0.tokens > 0 ? Double(tokens) * 100 / Double($0.tokens) : nil }
            windows.append(CapacityWindow(
                window: kind, since: start.since, tokens: tokens, completed: completed.mapValues(\.count),
                capacity: capacity, estimatedPercent: percent))
            if let percent, !hasBetter(kind, account: account, at: now) {
                estimated.append(UsageWindow(
                    kind: kind, usedPercent: percent, resetsAt: start.anchored ? start.since + kind.length : nil))
            }
        }
        let estimate = estimated.isEmpty
            ? nil : UsageSnapshot(provider: account.provider, source: .estimated, observedAt: now, windows: estimated)
        return (windows, estimate)
    }

    /// The capacity a limit error at `at` teaches for `window`: the tokens spent in the window up
    /// to the error, the window ending at `resetsAt` (the cooldown's end). Nil when no token was
    /// spent, as a limit after nothing Croisquessein ran says nothing about capacity.
    public static func learned(
        fromLimitIn window: UsageWindowKind, at: Date, resetsAt: Date, account: AccountUsage,
        learned: Capacity?, sessions: [SessionRecord]
    ) -> Capacity? {
        let resets = knownResets(window, account: account, learned: learned) + [resetsAt]
        let start = windowStart(window, resets: resets, at: at).since
        let tokens = spent(sessions, by: account.provider, after: start, upTo: at)
        guard tokens > 0 else { return nil }
        return Capacity(
            window: window, tokens: tokens, basis: .limit,
            evidence: "a limit error at \(ISO8601Text.text(at)) after \(tokens) tokens since \(ISO8601Text.text(start))",
            learnedAt: at, resetsAt: resetsAt)
    }

    /// The capacity a reported figure for `window.kind` calibrates: the tokens spent in its window
    /// over the share reported. Nil for a figure of 0% or less, one whose reset has passed, or one
    /// with no token spent in its window.
    public static func learned(
        fromReported window: UsageWindow, observedAt: Date, account: AccountUsage, learned: Capacity?,
        sessions: [SessionRecord]
    ) -> Capacity? {
        guard window.usedPercent > 0, window.resetsAt.map({ $0 > observedAt }) ?? true else { return nil }
        let resets = knownResets(window.kind, account: account, learned: learned) + [window.resetsAt].compactMap { $0 }
        let start = windowStart(window.kind, resets: resets, at: observedAt).since
        let tokens = spent(sessions, by: account.provider, after: start, upTo: observedAt)
        guard tokens > 0 else { return nil }
        let capacity = Int((Double(tokens) * 100 / window.usedPercent).rounded())
        return Capacity(
            window: window.kind, tokens: capacity, basis: .reported,
            evidence: "reported \(Ledger.percent(window.usedPercent)) with \(tokens) tokens since \(ISO8601Text.text(start))",
            learnedAt: observedAt, resetsAt: window.resetsAt)
    }

    /// Where `kind`'s window starts at `now`, given every reset known for it: the latest reset
    /// that has passed, or the start of the window ending at a reset still ahead, whichever is
    /// later, and never more than the window's length ago. `anchored` says a reset fixed it.
    static func windowStart(_ kind: UsageWindowKind, resets: [Date], at now: Date) -> (since: Date, anchored: Bool) {
        var since = now - kind.length
        var anchored = false
        for reset in resets {
            let start = reset <= now ? reset : reset - kind.length
            if start <= now, start >= since {
                since = start
                anchored = true
            }
        }
        return (since, anchored)
    }

    /// Every reset known for `kind`: the snapshot's, the cooldown's, each logged cooling's and the
    /// learned capacity's.
    static func knownResets(_ kind: UsageWindowKind, account: AccountUsage, learned: Capacity?) -> [Date] {
        var resets: [Date] = []
        if let reset = account.snapshot?.window(kind)?.resetsAt { resets.append(reset) }
        if let cooldown = account.cooldown, cooldown.window == kind { resets.append(cooldown.until) }
        for event in account.cooldownLog where event.kind == .cooling && event.window == kind {
            if let until = event.until { resets.append(until) }
        }
        if let reset = learned?.resetsAt { resets.append(reset) }
        return resets
    }

    /// Whether `kind` has a figure better than an estimate: a cooldown, or a reported figure whose
    /// reset is still ahead (or states none).
    static func hasBetter(_ kind: UsageWindowKind, account: AccountUsage, at now: Date) -> Bool {
        if account.cooldown?.window == kind { return true }
        guard let snapshot = account.snapshot, snapshot.source != .estimated, let figure = snapshot.window(kind)
        else { return false }
        return figure.resetsAt.map { $0 > now } ?? true
    }

    private static func spent(_ sessions: [SessionRecord], by provider: Provider, after start: Date, upTo end: Date) -> Int {
        sessions.filter { $0.account == provider && $0.endedAt > start && $0.endedAt <= end }
            .reduce(0) { $0 + $1.tokens.total }
    }
}

// MARK: - Store

extension Store {
    /// Stores a learned capacity for `provider` (S-29). Every learned value is kept, with its
    /// evidence and time; the newest per window is the account's capacity.
    public func recordCapacity(_ capacity: Capacity, for provider: Provider) throws {
        try open().query(
            """
            INSERT INTO capacities (provider, window, tokens, basis, evidence, learned_at, resets_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(provider.rawValue), .text(capacity.window.rawValue), .integer(Int64(capacity.tokens)),
                .text(capacity.basis.rawValue), .text(capacity.evidence),
                .integer(UsageUnits.milliseconds(capacity.learnedAt ?? Date(timeIntervalSince1970: 0))),
                capacity.resetsAt.map { .integer(UsageUnits.milliseconds($0)) } ?? .null,
            ])
    }

    /// Every learned capacity of `provider`, oldest first.
    public func capacityHistory(for provider: Provider) throws -> [Capacity] {
        let rows = try open().query(
            """
            SELECT window, tokens, basis, evidence, learned_at, resets_at FROM capacities
            WHERE provider = ? ORDER BY learned_at, id
            """,
            [.text(provider.rawValue)])
        return rows.compactMap { row in
            guard row.count == 6, case .text(let windowName) = row[0], let window = UsageWindowKind(rawValue: windowName),
                  case .integer(let tokens) = row[1], case .text(let basisName) = row[2],
                  let basis = Capacity.Basis(rawValue: basisName), case .text(let evidence) = row[3],
                  case .integer(let learned) = row[4]
            else { return nil }
            var reset: Date?
            if case .integer(let milliseconds) = row[5] { reset = UsageUnits.date(milliseconds: milliseconds) }
            return Capacity(
                window: window, tokens: Int(tokens), basis: basis, evidence: evidence,
                learnedAt: UsageUnits.date(milliseconds: learned), resetsAt: reset)
        }
    }

    /// The newest learned capacity of each of `provider`'s windows.
    public func learnedCapacities(for provider: Provider) throws -> [UsageWindowKind: Capacity] {
        var latest: [UsageWindowKind: Capacity] = [:]
        for capacity in try capacityHistory(for: provider) { latest[capacity.window] = capacity }
        return latest
    }

    /// `provider`'s sessions that ended after `start`, oldest first: the token records capacity is
    /// counted from (S-21).
    public func sessions(of provider: Provider, endedAfter start: Date) throws -> [SessionRecord] {
        let rows = try open().query(
            "SELECT record FROM sessions WHERE provider = ? AND ended_at >= ? ORDER BY started_at, id",
            [.text(provider.rawValue), .integer(Int64(start.timeIntervalSince1970.rounded(.down)))])
        return try rows.compactMap { row in
            guard case .text(let text) = row.first else { return nil }
            let record = try SessionRecord.decoded(Data(text.utf8))
            return record.endedAt > start ? record : nil
        }
    }
}
