import CroisquesseinKit
import CroisquesseinRemote
import Foundation

/// A session Croisquessein has on an account, as the Accounts cards count it. The sessions state
/// arrives with S-35, which passes its sessions in; until then the cards are given none
/// ([D-36](DECISIONS.md)).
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
    /// Every window, in `RemoteAccountsState.Window` order.
    public let windows: [AccountWindowFigure]
    /// Set while the account cools after a limit error.
    public let cooling: AccountCooling?
    public let config: AccountConfigStatus
    /// Running sessions on this account.
    public let workersInUse: Int
    /// A paused account gets no new work; its running sessions carry on (S-57).
    public var paused: Bool = false
    /// The reserve, pacing and capacity guesses its rules sheet edits (S-28, S-29).
    public var rule = AccountRule()
    /// Its session limits (S-24), each "not set" until set.
    public var limits = SessionLimits()
    /// Whether Run canary may ask now, and when it next may (S-13).
    public var canary = AccountCanaryButton(nextAllowed: nil, now: nil)

    public var id: String { provider.rawValue }

    /// The reserve as a share of a window's bar, 0 to 1: where the bar's reserve mark sits.
    public var reserveMark: Double { min(max(Double(rule.reservePercent) / 100, 0), 1) }
    public var name: String { provider.displayName }

    public func window(_ kind: RemoteAccountsState.Window) -> AccountWindowFigure? {
        windows.first { $0.kind == kind }
    }

    /// What a remote client's card shows of this one: the shared part of every card.
    public var capacity: AccountCapacity {
        AccountCapacity(provider: RemoteSessionsState.Account(rawValue: provider.rawValue) ?? .claudeCode,
                        windows: windows, cooling: cooling, paused: paused, workersInUse: workersInUse)
    }

    /// The S-04 hue of `provider`.
    public static func hue(_ provider: Provider) -> PaletteRole {
        switch provider {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        }
    }
}

/// The card's Run canary button. S-13 asks a tool's canary at most once in 30 minutes, so inside
/// that limit the button is disabled and says when the next one is allowed.
public struct AccountCanaryButton: Equatable, Sendable {
    /// The earliest the next canary may start; nil when none has run.
    public let nextAllowed: Date?
    /// Seconds from the snapshot's "now" to `nextAllowed`, never below 0; nil without either.
    public let remaining: TimeInterval?
    /// False inside the 30-minute limit. Without a "now" the limit cannot be judged here, so the
    /// button is enabled and S-13's checker keeps the limit, launching nothing inside it.
    public let isEnabled: Bool

    public init(nextAllowed: Date?, now: Date?) {
        self.nextAllowed = nextAllowed
        remaining = AccountsViewModel.remaining(until: nextAllowed, now: now)
        if let nextAllowed, let now {
            isEnabled = now >= nextAllowed
        } else {
            isEnabled = true
        }
    }
}

/// What an account card asks of the engine (S-57). The window passes it in; a capture and a
/// window with no background service pass none, and the buttons are drawn but cannot be pressed
/// ([D-35](DECISIONS.md)).
public protocol AccountActions: Sendable {
    /// Pauses or resumes the account. A pause refuses new work only; it stops no running session.
    func setPaused(_ paused: Bool, for provider: Provider) async
    /// Stores the account's rules and session limits. They take effect at the next eligibility
    /// decision and the next session's checks; a running session is not stopped.
    func setRules(_ rule: AccountRule, limits: SessionLimits, for provider: Provider) async
    /// Asks the tool's canary now: S-13's `CanaryChecker.check(_:)`, which launches nothing inside
    /// its 30-minute limit.
    func runCanary(_ provider: Provider) async
}

/// The card's actions on the engine's own parts: the store, which Settings → Account rules (S-28)
/// writes through the run service too, so both edit one stored value, and the canary checker.
/// Every press is logged; a write that fails leaves the stored value as it was and is logged.
public struct AccountEngineActions: AccountActions {
    public let store: Store
    public let checker: CanaryChecker?
    public let log: @Sendable (String) -> Void

    public init(store: Store, checker: CanaryChecker?, log: @escaping @Sendable (String) -> Void = AccountLog.log) {
        self.store = store
        self.checker = checker
        self.log = log
    }

    public func setPaused(_ paused: Bool, for provider: Provider) async {
        do {
            try await store.setPaused(paused, for: provider)
            log(AccountLog.paused(paused, provider))
        } catch {
            log(AccountLog.failed(paused ? "pause" : "resume", provider, error))
        }
    }

    public func setRules(_ rule: AccountRule, limits: SessionLimits, for provider: Provider) async {
        do {
            let before = try await store.updateAccountRule(rule, limits: limits, for: provider)
            log(AccountLog.rules(provider, from: before, to: (rule, limits)))
        } catch {
            log(AccountLog.failed("set the rules of", provider, error))
        }
    }

    public func runCanary(_ provider: Provider) async {
        guard let checker else { return }
        do {
            log(AccountLog.canary(provider, try await checker.check(provider)))
        } catch {
            log(AccountLog.failed("run the canary of", provider, error))
        }
    }
}

/// The Accounts view, composed from the snapshot's ledger and config state: one card per
/// account, in `Provider.allCases` order. Every countdown is taken from the snapshot's "now",
/// never the clock, so a capture of the same state draws the same pixels; without a "now" there is
/// no countdown and the cards show the reset's time instead.
public struct AccountsViewModel: Equatable, Sendable {
    public let cards: [AccountCardModel]
    /// The remote CI card beside the accounts (S-71). It is not an account: no hue, no drops.
    public let remoteCI: RemoteCICardModel
    public let now: Date?
    /// The account whose rules sheet a capture draws open (S-57); nil in the window.
    public let sheet: Provider?

    public init(
        snapshot: CroisquesseinSnapshot, sessions: [AccountSession] = [],
        remoteCIThreshold: Int? = nil
    ) {
        self.init(
            ledger: snapshot.ledger, config: snapshot.config, now: snapshot.now, sessions: sessions,
            remoteCI: snapshot.remoteCI,
            remoteCIThreshold: remoteCIThreshold ?? snapshot.remoteCI.threshold ?? RemoteCISettings.defaultThreshold,
            accounts: snapshot.accounts,
            rules: snapshot.rules)
    }

    public init(
        ledger: LedgerState, config: ConfigState, now: Date?, sessions: [AccountSession] = [],
        remoteCI: RemoteCIState = RemoteCIState(), remoteCIThreshold: Int = RemoteCICardModel.defaultThreshold,
        accounts: AccountsState = AccountsState(), rules: AccountRulesState = AccountRulesState()
    ) {
        self.now = now
        sheet = rules.sheet
        self.remoteCI = RemoteCICardModel(state: remoteCI, now: now, threshold: remoteCIThreshold)
        // The same projection the Studio sends remote clients (S-103), plus what stays on this Mac.
        let projected = RemoteAccountsState.accounts(
            ledger: ledger, accounts: accounts, running: sessions.filter(\.isRunning).map(\.provider))
        cards = zip(Provider.allCases, projected).map { provider, account in
            let capacity = AccountCapacity(account, now: now)
            var card = AccountCardModel(
                provider: provider, hue: AccountCardModel.hue(provider), anchor: AccountAnchor(provider: provider),
                windows: capacity.windows, cooling: capacity.cooling, config: AccountConfigStatus(config.tool(provider)),
                workersInUse: capacity.workersInUse)
            card.paused = capacity.paused
            card.rule = rules.usage[provider]
            card.limits = rules.limits(for: provider)
            card.canary = AccountCanaryButton(nextAllowed: config.tool(provider)?.nextAllowed, now: now)
            return card
        }
    }

    public func card(_ provider: Provider) -> AccountCardModel? {
        cards.first { $0.provider == provider }
    }

    /// What an item may be dropped on (S-34): every account card's anchor, and never the remote
    /// CI card, which has none.
    public var dropTargets: [AccountAnchor] { cards.map(\.anchor) }

    static func remaining(until date: Date?, now: Date?) -> TimeInterval? {
        AccountCapacity.remaining(until: date, now: now)
    }
}

/// A runner kind whose queue is over the threshold: S-04's waiting role and symbol, and the word
/// "Saturated". Never colour alone.
public struct RemoteCISaturation: Equatable, Sendable {
    public let status: StatusRole = .waiting
    public let wordKey = "accounts.remoteCI.saturated"
    public var role: PaletteRole { status.role }
    public var symbol: String { status.symbol }
}

/// One runner kind as the remote CI card draws it.
public struct RemoteCIKindModel: Identifiable, Equatable, Sendable {
    public let name: String
    public let running: Int
    public let queued: Int
    /// The oldest queued job's wait when the reading was taken; nil with nothing queued.
    public let oldestWait: TimeInterval?
    /// Set while more jobs are queued than the threshold; nil for a kind under it, idle included.
    public let saturation: RemoteCISaturation?

    public var id: String { name }
}

/// Remote CI's running and queued jobs per runner kind, from S-69's `RemoteCIState`, with where
/// they came from and how old they are, or "no data". It reads like an account card but is not
/// one: it has no hue, no anchor and no actions.
public struct RemoteCICardModel: Equatable, Sendable {
    public static let defaultThreshold = RemoteCISettings.defaultThreshold

    /// How current the figures are.
    public enum Freshness: Equatable, Sendable {
        /// The last read succeeded; its age at the snapshot's "now", nil without one.
        case fresh(age: TimeInterval?)
        /// The command has failed since the kept reading: its age and the failure.
        case stale(age: TimeInterval?, failure: String)
        /// There are no figures at all, and why. Never zero.
        case noData(NoData)
    }

    public enum NoData: Equatable, Sendable {
        /// No remote CI command is set.
        case notSet
        /// Set, and not read yet.
        case notRead
        /// The command has never given a good answer.
        case failed(String)
    }

    public let freshness: Freshness
    /// When the kept reading was taken; nil with no data.
    public let observedAt: Date?
    /// In the command's order; empty with no data.
    public let kinds: [RemoteCIKindModel]
    public let threshold: Int

    public init(state: RemoteCIState, now: Date?, threshold: Int = RemoteCICardModel.defaultThreshold) {
        self.threshold = threshold
        let readings = state.runnerKinds(at: now)
        kinds = readings.compactMap { reading in
            guard let queued = reading.queued else { return nil }
            return RemoteCIKindModel(
                name: reading.name, running: reading.running ?? 0, queued: queued, oldestWait: reading.oldestWait,
                saturation: queued > threshold ? RemoteCISaturation() : nil)
        }
        observedAt = state.reading?.observedAt
        let age = now.flatMap { state.age(at: $0) }
        let failure = state.read.failure?.description ?? ""
        if state.reading != nil {
            freshness = state.read.status == .stale ? .stale(age: age, failure: failure) : .fresh(age: age)
        } else {
            switch state.read.status {
            case .notSet: freshness = .noData(.notSet)
            case .failed, .stale: freshness = .noData(.failed(failure))
            case .notRead, .fresh: freshness = .noData(.notRead)
            }
        }
    }

    public var hasData: Bool {
        if case .noData = freshness { return false }
        return true
    }

    /// The kind called `name`, if the reading lists it.
    public func kind(_ name: String) -> RemoteCIKindModel? {
        kinds.first { $0.name == name }
    }
}

/// Strings in the `Accounts` table, `Resources/Accounts.xcstrings`.
public enum AccountsStrings {
    public static let table = "Accounts"

    /// A key this table lacks is read from the shared `AccountCapacity` table, in the same locale.
    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        let value = (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        guard value == key else { return value }
        return AccountCapacityStrings.string(key, bundle: capacity(bundle))
    }

    /// The shared table's bundle for the locale `bundle` holds: a remote client shares the card's
    /// figures, cooldown, pause and workers words (S-103). Nil stays nil, the current locale.
    static func capacity(_ bundle: Bundle?) -> Bundle? {
        guard let bundle, bundle.bundleURL.pathExtension == "lproj" else { return nil }
        let locale = bundle.bundleURL.deletingPathExtension().lastPathComponent
        return AccountCapacityStrings.resources.url(forResource: locale, withExtension: "lproj").flatMap(Bundle.init(url:))
    }

    /// "Five-hour", "Weekly".
    public static func windowName(_ kind: RemoteAccountsState.Window, bundle: Bundle? = nil) -> String {
        AccountCapacityStrings.windowName(kind, bundle: capacity(bundle))
    }

    /// "reported", "estimated", "inferred", or "no data".
    public static func source(_ figure: AccountWindowFigure, bundle: Bundle? = nil) -> String {
        AccountCapacityStrings.source(figure, bundle: capacity(bundle))
    }

    /// "62%", in the locale's own form ("62 %" in French).
    public static func percent(_ used: Double, locale: Locale = .current) -> String {
        AccountCapacityStrings.percent(used, locale: locale)
    }

    /// A countdown in whole minutes, rounded up, at most two units: "2 hours", "3 days, 4 hours".
    public static func countdown(_ remaining: TimeInterval, locale: Locale = .current) -> String {
        AccountCapacityStrings.countdown(remaining, locale: locale)
    }

    /// A moment as a card names it: the time of day, with the weekday when it is not today.
    public static func moment(
        _ date: Date, now: Date?, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        AccountCapacityStrings.moment(date, now: now, locale: locale, timeZone: timeZone)
    }

    /// "Resets in 2 hours"; without a "now", "Resets Thu 17:00"; with no reset, "No reset stated".
    public static func reset(
        _ figure: AccountWindowFigure, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        AccountCapacityStrings.reset(figure, now: now, bundle: capacity(bundle), locale: locale, timeZone: timeZone)
    }

    /// "Back at 17:00, in 2 hours"; without a "now", "Back at Thu 17:00".
    public static func returns(
        _ cooling: AccountCooling, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        AccountCapacityStrings.returns(cooling, now: now, bundle: capacity(bundle), locale: locale, timeZone: timeZone)
    }

    /// "1 worker in use", with each locale's plural forms.
    public static func workers(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        AccountCapacityStrings.workers(count, bundle: capacity(bundle), locale: locale)
    }

    /// "Configured", "Unconfigured", "Canary due", "No canary yet".
    public static func config(_ status: AccountConfigStatus, bundle: Bundle? = nil) -> String {
        string(status.wordKey, bundle: bundle)
    }

    // MARK: Actions and rules (S-57)

    /// "Pause", or "Resume" on a paused account.
    public static func pauseTitle(_ card: AccountCardModel, bundle: Bundle? = nil) -> String {
        string(card.paused ? "accounts.action.resume" : "accounts.action.pause", bundle: bundle)
    }

    /// "Next canary at 14:30, in 12 minutes" while Run canary is disabled; nil while it may ask.
    public static func nextCanary(
        _ button: AccountCanaryButton, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String? {
        guard !button.isEnabled, let next = button.nextAllowed, let remaining = button.remaining else { return nil }
        return String(format: string("accounts.canary.next", bundle: bundle), locale: locale,
                      moment(next, now: now, locale: locale, timeZone: timeZone), countdown(remaining, locale: locale))
    }

    /// "not set": what every unset limit reads.
    public static func notSet(bundle: Bundle? = nil) -> String {
        string("accounts.rules.notSet", bundle: bundle)
    }

    /// The wall-clock maximum in whole minutes, at most two units: "1 hour, 30 minutes"; or "not set".
    public static func maxLength(_ limits: SessionLimits, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let minutes = limits.maxMinutes else { return notSet(bundle: bundle) }
        return Duration.seconds(Int64(max(0, minutes).rounded()) * 60).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2).locale(locale))
    }

    /// "200 turns", with each locale's plural forms; or "not set".
    public static func maxTurns(_ limits: SessionLimits, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let turns = limits.maxTurns else { return notSet(bundle: bundle) }
        return String(format: string("accounts.rules.turns", bundle: bundle), locale: locale, turns)
    }

    /// "at most 1"; or "not set".
    public static func childAgents(_ limits: SessionLimits, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let agents = limits.maxChildAgents else { return notSet(bundle: bundle) }
        return String(format: string("accounts.rules.atMost", bundle: bundle), locale: locale, agents)
    }

    /// "Codex rules".
    public static func sheetTitle(_ provider: Provider, bundle: Bundle? = nil) -> String {
        String(format: string("accounts.sheet.title", bundle: bundle), provider.displayName)
    }

    // MARK: Remote CI (S-71)

    /// "12 jobs queued", with each locale's plural forms.
    public static func jobsQueued(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("accounts.remoteCI.queued", bundle: bundle), locale: locale, count)
    }

    /// "1 job running", with each locale's plural forms.
    public static func jobsRunning(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("accounts.remoteCI.running", bundle: bundle), locale: locale, count)
    }

    /// "Oldest wait 25 minutes", or "Nothing waiting".
    public static func oldestWait(_ kind: RemoteCIKindModel, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let wait = kind.oldestWait else { return string("accounts.remoteCI.nothingWaiting", bundle: bundle) }
        return String(format: string("accounts.remoteCI.oldestWait", bundle: bundle), locale: locale,
                      age(wait, locale: locale))
    }

    /// "Saturated".
    public static func saturated(_ saturation: RemoteCISaturation, bundle: Bundle? = nil) -> String {
        string(saturation.wordKey, bundle: bundle)
    }

    /// The source tag: "reported", "stale" or "no data".
    public static func remoteCISource(_ card: RemoteCICardModel, bundle: Bundle? = nil) -> String {
        switch card.freshness {
        case .fresh: string("accounts.source.reported", bundle: bundle)
        case .stale: string("accounts.remoteCI.stale", bundle: bundle)
        case .noData: string("accounts.source.none", bundle: bundle)
        }
    }

    /// The line under the title: "Read 2 minutes ago", "Stale: read 2 hours, 48 minutes ago",
    /// "No remote CI command set", "Not read yet" or "The command has never answered". Without a
    /// "now", a reading's moment: "Read at 14:12".
    public static func remoteCIStatus(
        _ card: RemoteCICardModel, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        func read(_ key: String, _ age: TimeInterval?) -> String {
            if let age {
                return String(format: string(key, bundle: bundle), locale: locale, self.age(age, locale: locale))
            }
            let at = card.observedAt.map { moment($0, now: now, locale: locale, timeZone: timeZone) } ?? ""
            return String(format: string(key + "At", bundle: bundle), locale: locale, at)
        }
        switch card.freshness {
        case .fresh(let age): return read("accounts.remoteCI.read", age)
        case .stale(let age, _): return read("accounts.remoteCI.staleRead", age)
        case .noData(.notSet): return string("accounts.remoteCI.notSet", bundle: bundle)
        case .noData(.notRead): return string("accounts.remoteCI.notRead", bundle: bundle)
        case .noData(.failed): return string("accounts.remoteCI.failed", bundle: bundle)
        }
    }

    /// An age in whole minutes, at most two units: "2 hours, 48 minutes"; under a minute, "0 minutes".
    public static func age(_ seconds: TimeInterval, locale: Locale = .current) -> String {
        let minutes = Int64(max(0, seconds) / 60)
        let allowed: Set<Duration.UnitsFormatStyle.Unit> = minutes == 0 ? [.minutes] : [.days, .hours, .minutes]
        return Duration.seconds(minutes * 60).formatted(
            .units(allowed: allowed, width: .wide, maximumUnitCount: 2, zeroValueUnits: minutes == 0 ? .show(length: 1) : .hide)
                .locale(locale))
    }
}
