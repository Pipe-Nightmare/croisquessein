import CroisquesseinRemote
import Foundation

/// One usage window as a card draws it: its figure and source word, or "no data", and how long
/// until it resets. The same on the Studio's Mac and on a remote client.
public struct AccountWindowFigure: Identifiable, Equatable, Sendable {
    public let kind: RemoteAccountsState.Window
    /// Percent used; nil when the window has no figure. Can pass 100.
    public let usedPercent: Double?
    /// Nil with no figure.
    public let source: RemoteAccountsState.Source?
    public let resetsAt: Date?
    /// Seconds from the reading's "now" to the reset, never below 0. Nil without a reset or a "now".
    public let countdown: TimeInterval?

    public init(kind: RemoteAccountsState.Window, usedPercent: Double?, source: RemoteAccountsState.Source?,
                resetsAt: Date?, countdown: TimeInterval?) {
        self.kind = kind
        self.usedPercent = usedPercent
        self.source = source
        self.resetsAt = resetsAt
        self.countdown = countdown
    }

    /// `figure` with its countdown from `now`, the Studio's clock.
    public init(_ figure: RemoteAccountsState.Figure, now: Date?) {
        self.init(kind: figure.window, usedPercent: figure.usedPercent, source: figure.source,
                  resetsAt: figure.resetsAt, countdown: AccountCapacity.remaining(until: figure.resetsAt, now: now))
    }

    public var id: String { kind.rawValue }
    public var hasData: Bool { usedPercent != nil }

    /// The source word's key in the `AccountCapacity` table: `accounts.source.reported`, or
    /// `accounts.source.none` for "no data".
    public var sourceKey: String { "accounts.source.\(source?.rawValue ?? "none")" }

    /// How full the window's bar is, 0 to 1. A figure over 100% draws a full bar.
    public var fill: Double { min(max((usedPercent ?? 0) / 100, 0), 1) }
}

/// A cooling account: the cooling role, symbol and word, and when it returns to work.
public struct AccountCooling: Equatable, Sendable {
    public let window: RemoteAccountsState.Window
    public let until: Date
    /// Seconds from the reading's "now" to `until`, never below 0; nil without a "now".
    public let remaining: TimeInterval?
    public let status: StatusRole = .cooling

    public init(window: RemoteAccountsState.Window, until: Date, remaining: TimeInterval?) {
        self.window = window
        self.until = until
        self.remaining = remaining
    }

    public init(_ cooling: RemoteAccountsState.Cooling, now: Date?) {
        self.init(window: cooling.window, until: cooling.until,
                  remaining: AccountCapacity.remaining(until: cooling.until, now: now))
    }
}

/// What every account card shows, on the Studio's Mac and on a remote client: its hue and name,
/// each window's figure, the cooldown, the pause and the workers in use. The Mac's card adds its
/// config status, rules and actions; a remote card has none of them.
public struct AccountCapacity: Identifiable, Equatable, Sendable {
    public let provider: RemoteSessionsState.Account
    /// Every window, in `RemoteAccountsState.Window` order.
    public let windows: [AccountWindowFigure]
    /// Set while the account cools after a limit error.
    public let cooling: AccountCooling?
    /// A paused account gets no new work; its running sessions carry on (S-57).
    public let paused: Bool
    /// Running sessions on this account.
    public let workersInUse: Int

    public init(_ account: RemoteAccountsState.Account, now: Date?) {
        self.init(provider: account.provider, windows: account.windows.map { AccountWindowFigure($0, now: now) },
                  cooling: account.cooling.map { AccountCooling($0, now: now) }, paused: account.paused,
                  workersInUse: account.workers)
    }

    package init(provider: RemoteSessionsState.Account, windows: [AccountWindowFigure], cooling: AccountCooling?,
                 paused: Bool, workersInUse: Int) {
        self.provider = provider
        self.windows = windows
        self.cooling = cooling
        self.paused = paused
        self.workersInUse = workersInUse
    }

    public var id: String { provider.rawValue }
    public var name: String { provider.displayName }
    /// The account's S-04 hue.
    public var hue: PaletteRole { provider.hue }
    /// `account.claude-code`, `account.codex`: the card's accessibility identifier.
    public var anchorName: String { "account.\(provider.rawValue)" }
    /// True when no window has a figure: the account's usage is unavailable.
    public var isUnavailable: Bool { !windows.contains(where: \.hasData) }

    public func window(_ kind: RemoteAccountsState.Window) -> AccountWindowFigure? {
        windows.first { $0.kind == kind }
    }

    /// Seconds from `now` to `date`, never below 0, kept to the millisecond as the ledger keeps
    /// times. Nil without either.
    public static func remaining(until date: Date?, now: Date?) -> TimeInterval? {
        guard let date, let now else { return nil }
        return max(0, (date.timeIntervalSince(now) * 1000).rounded() / 1000)
    }
}

/// A remote client's Accounts: the Studio's cards in its order, counted from its clock. Pause and
/// resume can be asked for (S-104); rules, canaries and drops stay on the Studio.
public struct RemoteAccountsViewModel: Equatable, Sendable {
    public let cards: [AccountCapacity]
    /// The Studio's "now" when it read the state.
    public let now: Date?

    public init(remote: RemoteAccountsState) {
        now = remote.now
        cards = remote.accounts.map { AccountCapacity($0, now: remote.now) }
    }

    public func card(_ provider: RemoteSessionsState.Account) -> AccountCapacity? {
        cards.first { $0.provider == provider }
    }

    /// The empty pane's headline and detail.
    public static func emptyText(bundle: Bundle? = nil) -> (title: String, detail: String) {
        (AccountCapacityStrings.string("accounts.remote.empty", bundle: bundle),
         AccountCapacityStrings.string("accounts.remote.empty.detail", bundle: bundle))
    }
}

/// Strings in the `AccountCapacity` table, `Resources/AccountCapacity.xcstrings`: what an account
/// card says on the Studio's Mac and on a remote client alike.
public enum AccountCapacityStrings {
    package static let resources = Bundle.module
    public static let table = "AccountCapacity"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "Five-hour", "Weekly".
    public static func windowName(_ kind: RemoteAccountsState.Window, bundle: Bundle? = nil) -> String {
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

    /// "62% used", for VoiceOver on a bar that has no reserve mark.
    public static func used(_ figure: AccountWindowFigure, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let used = figure.usedPercent else { return string("accounts.source.none", bundle: bundle) }
        return String(format: string("accounts.used", bundle: bundle), locale: locale, percent(used, locale: locale))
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

    /// What a remote card's control does to an account now `paused` or not: "Resume new work" or
    /// "Pause new work" (S-104).
    public static func pauseAction(paused: Bool, bundle: Bundle? = nil) -> String {
        string(paused ? "accounts.remote.resume" : "accounts.remote.pause", bundle: bundle)
    }

    /// The same for VoiceOver, naming the account: "Pause new work on Codex".
    public static func pauseActionLabel(paused: Bool, account: String, bundle: Bundle? = nil,
                                        locale: Locale = .current) -> String {
        String(format: string(paused ? "accounts.remote.resume.label" : "accounts.remote.pause.label", bundle: bundle),
               locale: locale, account)
    }

    /// "1 worker in use", with each locale's plural forms.
    public static func workers(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("accounts.workers", bundle: bundle), locale: locale, count)
    }
}
