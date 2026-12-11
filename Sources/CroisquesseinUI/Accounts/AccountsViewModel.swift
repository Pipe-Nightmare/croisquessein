import CroisquesseinKit
import Foundation

/// A session Croisquessein has on an account, as the Accounts cards count it. The sessions state
/// arrives with S-35, which passes its sessions in; until then the cards are given none
/// ([D-35](DECISIONS.md)).
public struct AccountSession: Equatable, Sendable {
    public let provider: Provider
    /// True while the session's process is live: not stopped, parked or finished.
    public let isRunning: Bool

    public init(provider: Provider, isRunning: Bool) {
        self.provider = provider
        self.isRunning = isRunning
    }
}

/// The named point on an account's card that other views aim at: S-34 drops items on it and
/// S-38's hand-off travels between two of them. The name depends on the account alone, so it is
/// the same in every state.
public struct AccountAnchor: Hashable, Sendable, CustomStringConvertible {
    public let provider: Provider

    public init(provider: Provider) {
        self.provider = provider
    }

    /// `account.claude-code`, `account.codex`: also the card's accessibility identifier.
    public var name: String { "account.\(provider.rawValue)" }
    public var description: String { name }
}

/// One usage window as a card draws it: its figure and source word, or "no data", and how long
/// until it resets.
public struct AccountWindowFigure: Identifiable, Equatable, Sendable {
    public let kind: UsageWindowKind
    /// Percent used; nil when the window has no figure. Can pass 100.
    public let usedPercent: Double?
    /// Nil with no figure.
    public let source: UsageSnapshot.Source?
    public let resetsAt: Date?
    /// Seconds from the snapshot's "now" to the reset, never below 0. Nil without a reset or a "now".
    public let countdown: TimeInterval?

    public var id: String { kind.rawValue }
    public var hasData: Bool { usedPercent != nil }

    /// The source word's key in the `Accounts` table: `accounts.source.reported`, or
    /// `accounts.source.none` for "no data".
    public var sourceKey: String { "accounts.source.\(source?.rawValue ?? "none")" }

    /// How full the window's bar is, 0 to 1. A figure over 100% draws a full bar.
    public var fill: Double { min(max((usedPercent ?? 0) / 100, 0), 1) }
}

/// A cooling account: the cooling role, symbol and word, and when it returns to work.
public struct AccountCooling: Equatable, Sendable {
    public let window: UsageWindowKind
    public let until: Date
    /// Seconds from the snapshot's "now" to `until`, never below 0; nil without a "now".
    public let remaining: TimeInterval?
    public let status: StatusRole = .cooling
}

/// A tool's canary as its card shows it (S-13). Never colour alone: each carries a role, a symbol
/// and a word in the `Accounts` table.
public enum AccountConfigStatus: Equatable, Sendable {
    /// The last canary passed.
    case configured
    /// The last canary failed, or the render could not write the tool's target: no work.
    case unconfigured(reason: String?)
    /// No canary has passed since the last render: no work until one does.
    case due
    /// No canary has been rendered or run for this tool yet.
    case notRun

    init(_ tool: ToolConfig?) {
        switch tool?.status {
        case .configured: self = .configured
        case .unconfigured: self = .unconfigured(reason: tool?.reason)
        case .due: self = .due
        case nil: self = .notRun
        }
    }

    public var wordKey: String {
        switch self {
        case .configured: "accounts.config.configured"
        case .unconfigured: "accounts.config.unconfigured"
        case .due: "accounts.config.due"
        case .notRun: "accounts.config.notRun"
        }
    }

    public var role: PaletteRole {
        switch self {
        case .configured: StatusRole.landed.role
        case .unconfigured: StatusRole.failed.role
        case .due: StatusRole.waiting.role
        case .notRun: Palette.textSecondary
        }
    }

    public var symbol: String {
        switch self {
        case .configured: "checkmark.seal.fill"
        case .unconfigured: "xmark.seal.fill"
        case .due: "hourglass"
        case .notRun: "questionmark.circle"
        }
    }

    /// Whether the tool gets work. Only a passed canary lets it; S-28 refuses the rest.
    public var getsWork: Bool { self == .configured }
}

/// One account's card.
public struct AccountCardModel: Identifiable, Equatable, Sendable {
    public let provider: Provider
    /// The account's S-04 hue.
    public let hue: PaletteRole
    public let anchor: AccountAnchor
    /// Every window, in `UsageWindowKind` order.
    public let windows: [AccountWindowFigure]
    /// Set while the account cools after a limit error.
    public let cooling: AccountCooling?
    public let config: AccountConfigStatus
    /// Running sessions on this account.
    public let workersInUse: Int

    public var id: String { provider.rawValue }
    public var name: String { provider.displayName }

    public func window(_ kind: UsageWindowKind) -> AccountWindowFigure? {
        windows.first { $0.kind == kind }
    }

    /// The S-04 hue of `provider`.
    public static func hue(_ provider: Provider) -> PaletteRole {
        switch provider {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        }
    }
}

/// The Accounts view, composed from the snapshot's ledger and config state: one card per
/// account, in `Provider.allCases` order. Every countdown is taken from the snapshot's "now",
/// never the clock, so a capture of the same state draws the same pixels; without a "now" there is
/// no countdown and the cards show the reset's time instead.
public struct AccountsViewModel: Equatable, Sendable {
    public let cards: [AccountCardModel]
    public let now: Date?

    public init(snapshot: CroisquesseinSnapshot, sessions: [AccountSession] = []) {
        self.init(ledger: snapshot.ledger, config: snapshot.config, now: snapshot.now, sessions: sessions)
    }

    public init(ledger: LedgerState, config: ConfigState, now: Date?, sessions: [AccountSession] = []) {
        self.now = now
        cards = Provider.allCases.map { provider in
            let usage = ledger.account(provider) ?? AccountUsage(provider: provider)
            let windows = usage.windows.map { reading in
                AccountWindowFigure(
                    kind: reading.kind, usedPercent: reading.usedPercent, source: reading.source,
                    resetsAt: reading.resetsAt, countdown: Self.remaining(until: reading.resetsAt, now: now))
            }
            let cooling = usage.cooldown.map {
                AccountCooling(window: $0.window, until: $0.until, remaining: Self.remaining(until: $0.until, now: now))
            }
            return AccountCardModel(
                provider: provider, hue: AccountCardModel.hue(provider), anchor: AccountAnchor(provider: provider),
                windows: windows, cooling: cooling, config: AccountConfigStatus(config.tool(provider)),
                workersInUse: sessions.filter { $0.provider == provider && $0.isRunning }.count)
        }
    }

    public func card(_ provider: Provider) -> AccountCardModel? {
        cards.first { $0.provider == provider }
    }

    static func remaining(until date: Date?, now: Date?) -> TimeInterval? {
        guard let date, let now else { return nil }
        // The ledger keeps times to the millisecond; so does the countdown, so it is exact.
        return max(0, (date.timeIntervalSince(now) * 1000).rounded() / 1000)
    }
}

/// Strings in the `Accounts` table, `Resources/Accounts.xcstrings`.
public enum AccountsStrings {
    public static let table = "Accounts"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "Five-hour", "Weekly".
    public static func windowName(_ kind: UsageWindowKind, bundle: Bundle? = nil) -> String {
        string("accounts.window.\(kind.rawValue)", bundle: bundle)
    }

    /// "reported", "estimated", "inferred", or "no data".
    public static func source(_ figure: AccountWindowFigure, bundle: Bundle? = nil) -> String {
        string(figure.sourceKey, bundle: bundle)
    }

    /// "62%", in the locale's own form ("62 %" in French).
    public static func percent(_ used: Double, locale: Locale = .current) -> String {
        (used / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// A countdown in whole minutes, rounded up so it never reads zero before the moment comes,
    /// at most two units: "2 hours", "3 days, 4 hours".
    public static func countdown(_ remaining: TimeInterval, locale: Locale = .current) -> String {
        let minutes = Int64((max(0, remaining) / 60).rounded(.up))
        return Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2).locale(locale))
    }

    /// A moment as a card names it: the time of day, with the weekday when it is not today
    /// (or when there is no "now" to say what today is).
    public static func moment(
        _ date: Date, now: Date?, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                                     timeZone: timeZone)
        if let now, calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(style)
        }
        style = style.weekday(.abbreviated)
        return date.formatted(style)
    }

    /// "Resets in 2 hours"; without a "now", "Resets Thu 17:00"; with no reset, "No reset stated".
    public static func reset(
        _ figure: AccountWindowFigure, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        if let countdown = figure.countdown {
            return String(format: string("accounts.resetsIn", bundle: bundle), locale: locale,
                          self.countdown(countdown, locale: locale))
        }
        if let resetsAt = figure.resetsAt {
            return String(format: string("accounts.resetsAt", bundle: bundle), locale: locale,
                          moment(resetsAt, now: now, locale: locale, timeZone: timeZone))
        }
        return string("accounts.resetUnknown", bundle: bundle)
    }

    /// "Back at 17:00, in 2 hours"; without a "now", "Back at Thu 17:00".
    public static func returns(
        _ cooling: AccountCooling, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        let at = moment(cooling.until, now: now, locale: locale, timeZone: timeZone)
        guard let remaining = cooling.remaining else {
            return String(format: string("accounts.cooling.backAt", bundle: bundle), locale: locale, at)
        }
        return String(format: string("accounts.cooling.back", bundle: bundle), locale: locale, at,
                      countdown(remaining, locale: locale))
    }

    /// "1 worker in use", with each locale's plural forms.
    public static func workers(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("accounts.workers", bundle: bundle), locale: locale, count)
    }

    /// "Configured", "Unconfigured", "Canary due", "No canary yet".
    public static func config(_ status: AccountConfigStatus, bundle: Bundle? = nil) -> String {
        string(status.wordKey, bundle: bundle)
    }
}
