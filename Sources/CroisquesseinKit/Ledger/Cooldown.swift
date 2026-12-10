import Foundation

extension UsageWindowKind {
    /// How long the window runs: five hours, or seven days.
    public var length: TimeInterval {
        switch self {
        case .fiveHour: 5 * 3600
        case .weekly: 7 * 86_400
        }
    }
}

/// An out-of-quota error a session hit (SPEC.md, Usage ledger and session rules): the one signal
/// every CLI shares, so it overrides an estimate or a report for its window.
public struct LimitError: Equatable, Sendable {
    public var provider: Provider
    /// When the error was seen.
    public var at: Date
    /// The reset the CLI stated, or nil when it stated none.
    public var resetsAt: Date?
    /// The window the error names, or nil when it names none.
    public var window: UsageWindowKind?

    public init(provider: Provider, at: Date, resetsAt: Date? = nil, window: UsageWindowKind? = nil) {
        self.provider = provider
        self.at = at
        self.resetsAt = resetsAt
        self.window = window
    }

    /// The limit error a session ended with, or nil when it did not end at a limit. The reset is
    /// the one `classifyExit` found; the window is the first one a limit notice names.
    public init?(provider: Provider, at: Date, exit: ExitClass, events: [SessionEvent]) {
        guard case .limitReached(let resetsAt) = exit else { return nil }
        let window = events.lazy.compactMap { event -> UsageWindowKind? in
            if case .limit(let notice) = event { return Self.window(named: notice.text) }
            return nil
        }.first
        self.init(provider: provider, at: at, resetsAt: resetsAt, window: window)
    }

    /// The window a limit message names: Claude Code's "session limit" is the five-hour window and
    /// its "weekly limit" the weekly one (https://code.claude.com/docs/en/errors, read
    /// 2026-12-10). Codex's "usage limit" and Claude Code's model limits name none.
    public static func window(named text: String) -> UsageWindowKind? {
        let text = text.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
        if text.contains("session limit") { return .fiveHour }
        if text.contains("weekly limit") { return .weekly }
        return nil
    }
}

/// An account cooling after a limit error: its window reads full, *inferred*, until `until`; then
/// one usage probe decides whether it takes work again (SPEC.md, Usage ledger and session rules).
public struct Cooldown: Codable, Equatable, Sendable {
    /// Where `until` came from.
    public enum Basis: String, Codable, Sendable {
        /// The reset the limit error stated.
        case stated
        /// The window's last reported reset, as the error stated none.
        case lastReported = "last reported reset"
        /// The error's time plus the window's length, as nothing gave a reset.
        case windowLength = "window length"
        /// A probe at the reset still showed the limit; this is its next reset.
        case probe
    }

    public var window: UsageWindowKind
    /// When the account started cooling: the limit error, or the probe that renewed it.
    public var since: Date
    public var until: Date
    public var basis: Basis

    public init(window: UsageWindowKind, since: Date, until: Date, basis: Basis) {
        self.window = window
        self.since = UsageUnits.rounded(since)
        self.until = UsageUnits.rounded(until)
        self.basis = basis
    }

    /// The window as the ledger shows it while cooling: full until the reset.
    public var figure: UsageWindow {
        UsageWindow(kind: window, usedPercent: 100, resetsAt: until)
    }

    /// The cooldown `error` starts. The window is the one the error names; otherwise the reported
    /// window whose reset is within 30 minutes of the stated one; otherwise the fullest reported
    /// window; otherwise the five-hour window. The reset is the stated one; otherwise the window's
    /// last reported reset, when it is after the error; otherwise the error's time plus the
    /// window's length. `history` is the account's reported snapshots, oldest first.
    public static func start(_ error: LimitError, history: [UsageSnapshot]) -> Cooldown {
        let window = error.window ?? Self.window(for: error, latest: history.last)
        if let stated = error.resetsAt {
            return Cooldown(window: window, since: error.at, until: stated, basis: .stated)
        }
        let lastReported = history.reversed().lazy.compactMap { $0.window(window)?.resetsAt }.first
        if let lastReported, lastReported > error.at {
            return Cooldown(window: window, since: error.at, until: lastReported, basis: .lastReported)
        }
        return Cooldown(window: window, since: error.at, until: error.at + window.length, basis: .windowLength)
    }

    private static func window(for error: LimitError, latest: UsageSnapshot?) -> UsageWindowKind {
        let windows = latest?.windows ?? []
        if let stated = error.resetsAt {
            let near = windows.compactMap { window in
                window.resetsAt.map { (kind: window.kind, gap: abs($0.timeIntervalSince(stated))) }
            }.filter { $0.gap <= 30 * 60 }.min { $0.gap < $1.gap }
            if let near { return near.kind }
        }
        if let fullest = windows.max(by: { $0.usedPercent < $1.usedPercent }) { return fullest.kind }
        return .fiveHour
    }

    /// What the probe run at `now`, after the reset, leaves: nil when the account may work again,
    /// or a new cooldown until the next reset when the probe still shows the limit. Only a figure
    /// seen at or after the reset can show the limit still holds; with none, the reset has passed
    /// and the account works again (a new limit error would cool it again).
    public func probed(_ read: UsageRead, at now: Date) -> Cooldown? {
        guard let snapshot = read.snapshot, snapshot.observedAt >= until,
              let figure = snapshot.window(window), figure.usedPercent >= 100 else { return nil }
        let next = figure.resetsAt.flatMap { $0 > now ? $0 : nil } ?? now + window.length
        return Cooldown(window: window, since: now, until: next, basis: .probe)
    }

    private enum CodingKeys: String, CodingKey {
        case window, since, until, basis
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            window: try container.decode(UsageWindowKind.self, forKey: .window),
            since: try ISO8601Text.date(try container.decode(String.self, forKey: .since), key: CodingKeys.since, in: container),
            until: try ISO8601Text.date(try container.decode(String.self, forKey: .until), key: CodingKeys.until, in: container),
            basis: try container.decode(Basis.self, forKey: .basis))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(window, forKey: .window)
        try container.encode(ISO8601Text.text(since), forKey: .since)
        try container.encode(ISO8601Text.text(until), forKey: .until)
        try container.encode(basis, forKey: .basis)
    }
}

/// One step in an account's cooldown, kept in order so the decision log and the export show it.
public struct CooldownEvent: Codable, Equatable, Sendable, CustomStringConvertible {
    public enum Kind: String, Codable, Sendable {
        /// A limit error, or a probe still showing the limit, cooled the account.
        case cooling
        /// The reset passed and the probe allowed the account to work again.
        case backAtWork = "back at work"
    }

    public var at: Date
    public var kind: Kind
    public var window: UsageWindowKind
    /// The cooldown's end, while cooling.
    public var until: Date?
    /// Why: the cooldown's basis, or what the probe found.
    public var reason: String

    public init(at: Date, kind: Kind, window: UsageWindowKind, until: Date? = nil, reason: String) {
        self.at = UsageUnits.rounded(at)
        self.kind = kind
        self.window = window
        self.until = until.map(UsageUnits.rounded)
        self.reason = reason
    }

    public var description: String {
        let until = until.map { " until \(ISO8601Text.text($0))" } ?? ""
        let state = kind == .cooling ? "100% inferred, cooling" : kind.rawValue
        return "\(ISO8601Text.text(at)) \(window.rawValue) \(state)\(until): \(reason)"
    }

    private enum CodingKeys: String, CodingKey {
        case at, kind, window, until, reason
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            at: try ISO8601Text.date(try container.decode(String.self, forKey: .at), key: CodingKeys.at, in: container),
            kind: try container.decode(Kind.self, forKey: .kind),
            window: try container.decode(UsageWindowKind.self, forKey: .window),
            until: try container.decodeIfPresent(String.self, forKey: .until).map {
                try ISO8601Text.date($0, key: CodingKeys.until, in: container)
            },
            reason: try container.decode(String.self, forKey: .reason))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ISO8601Text.text(at), forKey: .at)
        try container.encode(kind, forKey: .kind)
        try container.encode(window, forKey: .window)
        try container.encodeIfPresent(until.map(ISO8601Text.text), forKey: .until)
        try container.encode(reason, forKey: .reason)
    }
}

/// Whether the ledger lets an account take new work. S-28 adds the reserve and weekly pacing.
public enum UsageEligibility: Equatable, Sendable, CustomStringConvertible {
    case eligible
    /// A limit error cooled the account; it takes no new work until the reset and its probe.
    case cooling(until: Date)

    public var description: String {
        switch self {
        case .eligible: "eligible"
        case .cooling(let until): "cooling until \(ISO8601Text.text(until))"
        }
    }
}
