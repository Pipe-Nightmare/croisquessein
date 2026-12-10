import Foundation

/// A window a provider limits an account's usage by (SPEC.md, Usage ledger and session rules).
/// Claude Code and Codex both have a rolling five-hour window and a weekly one.
public enum UsageWindowKind: String, Codable, CaseIterable, Sendable {
    case fiveHour = "five-hour"
    case weekly
}

/// One window's figure in a snapshot: how much of it is used and when it resets.
public struct UsageWindow: Equatable, Sendable {
    public var kind: UsageWindowKind
    /// Percent of the window used, kept to hundredths. Can pass 100: Codex documents it can.
    public var usedPercent: Double
    /// When the window resets, to the millisecond, or nil when the source states no reset.
    public var resetsAt: Date?

    public init(kind: UsageWindowKind, usedPercent: Double, resetsAt: Date? = nil) {
        self.kind = kind
        self.usedPercent = UsageUnits.percent(hundredths: UsageUnits.hundredths(usedPercent))
        self.resetsAt = resetsAt.map(UsageUnits.rounded)
    }
}

/// An account's usage as one source gave it at one time: each window it named, where the figures
/// came from, and when they were seen. A window the source did not name is absent, and reads
/// "no data" (`UsageWindowReading`).
public struct UsageSnapshot: Equatable, Sendable {
    /// Where a figure came from, in order of trust: *inferred* (a limit error was seen),
    /// *reported* (the CLI gave it) and *estimated* (tokens over a learned capacity).
    public enum Source: String, Codable, Sendable {
        case reported, estimated, inferred
    }

    public var provider: Provider
    public var source: Source
    /// When the figures were seen, to the millisecond. The newest snapshot wins.
    public var observedAt: Date
    /// At most one per window, in `UsageWindowKind` order.
    public var windows: [UsageWindow]

    public init(provider: Provider, source: Source, observedAt: Date, windows: [UsageWindow]) {
        self.provider = provider
        self.source = source
        self.observedAt = UsageUnits.rounded(observedAt)
        self.windows = UsageWindowKind.allCases.compactMap { kind in windows.first { $0.kind == kind } }
    }

    /// The figure for `kind`, or nil when this snapshot holds none.
    public func window(_ kind: UsageWindowKind) -> UsageWindow? {
        windows.first { $0.kind == kind }
    }
}

/// What reading a usage source once gave.
public enum UsageRead: Equatable, Sendable {
    /// A snapshot of every window the source named.
    case snapshot(UsageSnapshot)
    /// Nothing to read yet, and nothing wrong: no status file, no session logs, or a file
    /// holding no window. Says why.
    case nothing(String)
    /// The source could not be read or was not what it should be. Says why. Any earlier
    /// snapshot stays the account's figure.
    case failed(String)

    public var snapshot: UsageSnapshot? {
        if case .snapshot(let snapshot) = self { return snapshot }
        return nil
    }
}

/// Where one provider's usage figures come from: a file or folder the CLI writes, read without
/// running the CLI and without touching its login.
public protocol UsageSource: Sendable {
    var provider: Provider { get }
    func read() async -> UsageRead
}

/// The units the ledger keeps: times to the millisecond and percentages to the hundredth, so a
/// figure read back from the store equals the one stored.
enum UsageUnits {
    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func date(milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    static func rounded(_ date: Date) -> Date {
        self.date(milliseconds: milliseconds(date))
    }

    static func hundredths(_ percent: Double) -> Int64 {
        Int64((percent * 100).rounded())
    }

    static func percent(hundredths: Int64) -> Double {
        Double(hundredths) / 100
    }
}

// MARK: - State files

extension UsageWindow: Codable {
    private enum CodingKeys: String, CodingKey {
        case window, usedPercent, resetsAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try container.decode(UsageWindowKind.self, forKey: .window),
            usedPercent: try container.decode(Double.self, forKey: .usedPercent),
            resetsAt: try container.decodeIfPresent(String.self, forKey: .resetsAt).map {
                try ISO8601Text.date($0, key: CodingKeys.resetsAt, in: container)
            })
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .window)
        try container.encode(usedPercent, forKey: .usedPercent)
        try container.encodeIfPresent(resetsAt.map(ISO8601Text.text), forKey: .resetsAt)
    }
}

extension UsageSnapshot: Codable {
    private enum CodingKeys: String, CodingKey {
        case provider, source, observedAt, windows
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            provider: try container.decode(Provider.self, forKey: .provider),
            source: try container.decode(Source.self, forKey: .source),
            observedAt: try ISO8601Text.date(
                try container.decode(String.self, forKey: .observedAt), key: CodingKeys.observedAt, in: container),
            windows: try container.decodeIfPresent([UsageWindow].self, forKey: .windows) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(provider, forKey: .provider)
        try container.encode(source, forKey: .source)
        try container.encode(ISO8601Text.text(observedAt), forKey: .observedAt)
        try container.encode(windows, forKey: .windows)
    }
}
