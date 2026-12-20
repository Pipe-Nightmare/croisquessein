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
    /// S-152: the label the usage adapter verified, or nil, when the card names the provider and
    /// says its identity is unknown.
    public var identity: String?
    /// S-152: whether the account can take the next item, and every reason it cannot.
    public var readiness = AccountReadiness(reasons: [])
    /// S-177: the card's headline: whether the account takes new work, why not, and the remedy.
    public var availability = AccountAvailability(
        readiness: AccountReadiness(reasons: []), usage: .read(at: nil), cooling: nil, account: nil, now: nil)
    /// S-152: how the usage figures were read, or why there are none.
    public var usage: AccountUsageStatus = .read(at: nil)
    /// S-152: the earliest reset still ahead, and the time left until it from the snapshot's "now".
    public var nextReset: Date?
    public var nextResetRemaining: TimeInterval?
    /// S-152: each window's capacity profile, in window order.
    public var profile: [AccountProfileLine] = []

    public var id: String { provider.rawValue }

    /// The reserve as a share of a window's bar, 0 to 1: where the bar's reserve mark sits.
    public var reserveMark: Double { min(max(Double(rule.reservePercent) / 100, 0), 1) }
    public var name: String { provider.displayName }

    public func window(_ kind: RemoteAccountsState.Window) -> AccountWindowFigure? {
        windows.first { $0.kind == kind }
    }

    /// S-152: true when a window reads "no data" while the ledger is open, so the card says that a
    /// missing reading is not zero.
    public var explainsMissing: Bool {
        if case .unavailable = usage { return false }
        return windows.contains { !$0.hasData }
    }

    /// S-152: the setup check is offered whenever the tool does not get work for its config.
    public var offersSetup: Bool { !config.getsWork }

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
    /// S-153: stores the order automatic selection tries the accounts in, from Accounts → Rules.
    func setAccountOrder(_ order: AccountOrder) async
    /// S-153: stores where each account's usage figures are read from, from Accounts → Rules.
    func setUsageSources(_ sources: UsageSettings) async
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

    public func setAccountOrder(_ order: AccountOrder) async {
        do {
            try await store.setAccountOrder(order)
        } catch {
            log(AccountLog.failedRules("set the account order", error))
        }
    }

    public func setUsageSources(_ sources: UsageSettings) async {
        do {
            try await store.setUsageSettings(sources)
        } catch {
            log(AccountLog.failedRules("set the usage sources", error))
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
            // S-152: why it can or cannot take the next item, its identity, usage, reset and profile.
            let usage = ledger.account(provider)
            card.identity = usage?.label
            card.readiness = AccountReadiness(
                paused: card.paused, cooling: card.cooling, config: card.config,
                refusals: usage?.eligibility.refusals ?? [], storeReadable: accounts.store == .open)
            card.usage = AccountUsageStatus(ledger: ledger, account: usage)
            // S-177: one headline from the same reasons, with the remedy for the first of them.
            card.availability = AccountAvailability(
                readiness: card.readiness, usage: card.usage, cooling: card.cooling, account: usage, now: now)
            card.nextReset = usage?.nextReset
            card.nextResetRemaining = AccountCapacity.remaining(until: usage?.nextReset, now: now)
            card.profile = UsageWindowKind.allCases.map { kind in
                AccountProfileLine(kind: kind, window: usage?.capacity.first { $0.window == kind })
            }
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

// MARK: Who can take work (S-188)

/// S-188: which accounts can take new work, read once from the Accounts cards so Overview's count,
/// the cards and a review's explanation agree. This is account capacity only: whether one item can
/// start is that item's own check and its review, so a count here never promises a start.
public struct AccountTakers: Equatable, Sendable {
    /// One account the service knows, with its card's availability.
    public struct Account: Equatable, Sendable, Identifiable {
        public let provider: Provider
        public let availability: AccountAvailability
        /// Whether the ledger holds a usage entry for it. Without one it is unread, never available (B-41).
        public let hasUsage: Bool
        public var id: Provider { provider }

        /// Counted available: nothing refuses it and its usage is in the ledger.
        public var takesWork: Bool { availability.takesWork && hasUsage }
        /// Its usage is not known: the ledger is closed, or nothing refuses it and no usage was read.
        public var usageUnknown: Bool {
            availability.verdict == .unknown || availability.verdict == .availableUsageUnknown
                || (!hasUsage && availability.verdict != .blocked)
        }
    }

    /// How many accounts can take new work, or that it is not known.
    public enum Capacity: Equatable, Sendable {
        /// This many take new work, at least one.
        case some(Int)
        /// Every account refuses new work.
        case none
        /// None is known to take work and not every one refuses: a closed ledger or no usage read.
        case unknown
    }

    /// The accounts the service knows, in `Provider.allCases` order.
    public let accounts: [Account]

    public init(accounts: [Account]) {
        self.accounts = accounts
    }

    /// From `snapshot`'s accounts; `cards` are its Accounts cards when the caller has them already.
    public init(snapshot: CroisquesseinSnapshot, cards: [AccountCardModel]? = nil) {
        let known = Set(snapshot.accounts.accounts.map(\.provider))
        let usage = Set(snapshot.ledger.accounts.map(\.provider))
        accounts = (cards ?? AccountsViewModel(snapshot: snapshot).cards).filter { known.contains($0.provider) }.map {
            Account(provider: $0.provider, availability: $0.availability, hasUsage: usage.contains($0.provider))
        }
    }

    /// Accounts that can take new work now: Overview's "available".
    public var available: Int { accounts.filter(\.takesWork).count }

    public var capacity: Capacity {
        if available > 0 { return .some(available) }
        if !accounts.isEmpty, accounts.allSatisfy({ $0.availability.verdict == .blocked }) { return .none }
        return .unknown
    }

    /// While no account can take work, each one that refuses it, with its reason, remedy and route.
    public var blockers: [StartCheck.Blocker] {
        guard available == 0 else { return [] }
        return accounts.filter { $0.availability.verdict == .blocked }.map { .account($0.provider, $0.availability) }
    }

    /// Where a count of none leads: straight to the first setup check that has not passed, else to
    /// the card of the first account that cannot take work. Nil while one can, when Accounts opens.
    public var route: SettingRoute? {
        guard available == 0 else { return nil }
        if let failed = accounts.first(where: { $0.availability.lead == .unconfigured }) {
            return StartCheck.Blocker.account(failed.provider, failed.availability).route
        }
        return accounts.first { !$0.takesWork }.map {
            SettingRoute(view: OverviewModel.accountsView, item: AccountAnchor(provider: $0.provider).name)
        }
    }

    /// The first account whose usage is not known, which a review offers to recover: open the ledger
    /// or read its usage. Its remedy names no reset, since none is known.
    public var recovery: Account? { accounts.first(where: \.usageUnknown) }

    public func account(_ provider: Provider) -> Account? {
        accounts.first { $0.provider == provider }
    }
}

// MARK: Readiness (S-152)

/// One reason an account cannot take the next item. The same reasons explain an account card
/// and, in Projects, a ready item no account can start: paused, cooling, setup, then usage.
public enum AccountReadinessReason: Equatable, Sendable {
    /// Paused by the user: new work waits, running work carries on.
    case paused
    /// Cooling after a limit error, for `remaining` seconds when the snapshot says.
    case cooling(remaining: TimeInterval?)
    /// Its setup check failed, is due, or has never passed: it gets no work.
    case unconfigured
    /// A window's usage is above the account's reserve.
    case reserve(window: UsageWindowKind, usedPercent: Double, reservePercent: Int)
    /// The weekly window's share used is ahead of the share of the week gone.
    case pacing(usedPercent: Double, pacePercent: Double)
    /// Its pause or setup check could not be read, so it is refused rather than guessed.
    case unreadable
}

/// Whether an account can take the next item, and every reason it cannot, in the order the
/// dispatcher weighs them. Only new work is refused: none of these stops a running session.
public struct AccountReadiness: Equatable, Sendable {
    public let reasons: [AccountReadinessReason]

    public init(reasons: [AccountReadinessReason]) {
        self.reasons = reasons
    }

    /// From the card's pause, cooldown and setup check, and the ledger's last usage judgement:
    /// its reserve, pacing and unreadable refusals. The ledger's cooling refusal is the card's
    /// cooldown, so it is not counted twice. A setup check that has not passed blocks work, as
    /// the dispatcher's canary does.
    ///
    /// S-177: in the chooser's own precedence (`Ledger.accountEligibility`): a store it cannot
    /// read first, then the pause, the setup check, and the usage refusals in the ledger's order
    /// (cooling, the reserve on each window, pacing). A store that is not open leaves the pause
    /// and setup check unknown, so the account is refused as unreadable rather than guessed free.
    public init(
        paused: Bool, cooling: AccountCooling?, config: AccountConfigStatus, refusals: [WorkRefusal],
        storeReadable: Bool = true
    ) {
        var reasons: [AccountReadinessReason] = []
        if !storeReadable || refusals.contains(where: { if case .unreadable = $0 { true } else { false } }) {
            reasons.append(.unreadable)
        }
        if paused { reasons.append(.paused) }
        if !config.getsWork { reasons.append(.unconfigured) }
        if let cooling { reasons.append(.cooling(remaining: cooling.remaining)) }
        for refusal in refusals {
            switch refusal {
            case .reserve(let window, let used, let reserve):
                reasons.append(.reserve(window: window, usedPercent: used, reservePercent: reserve))
            case .pacing(let used, let pace):
                reasons.append(.pacing(usedPercent: used, pacePercent: pace))
            case .paused, .unconfigured, .canaryDue, .cooling, .unreadable:
                break // the card's own pause, setup check and cooldown say these; unreadable leads
            }
        }
        self.reasons = reasons
    }

    /// True when nothing holds the account back from the next item.
    public var canTakeNext: Bool { reasons.isEmpty }
    /// The first reason, the one Projects shows for the account.
    public var first: AccountReadinessReason? { reasons.first }
}

// MARK: Availability (S-177)

/// S-177: the one headline an account card leads with: whether the account takes new work, the
/// reason that holds it back first in the chooser's precedence, and the remedy for that reason,
/// with every other reason kept below. Missing information is never read as available: a ledger
/// that could not be opened leaves availability unknown, and an account the chooser would let
/// take work with no usage read says its usage is unknown beside that permission.
public struct AccountAvailability: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        /// Nothing refuses it and its usage was read.
        case available
        /// Nothing refuses it, so the chooser lets it take work, but no usage is known, so its
        /// reserve and pacing go unchecked.
        case availableUsageUnknown
        /// At least one reason refuses it new work.
        case blocked
        /// Nothing known refuses it, but the usage ledger could not be opened: not assumed free.
        case unknown
    }

    /// What frees the leading reason, or what to know about an unrefused account.
    public enum Remedy: Equatable, Sendable {
        /// Available with its usage read: nothing to do.
        case none
        /// Available, but its reserve cannot be checked until usage is read.
        case readUsage
        /// The ledger is closed; nothing is assumed until it opens.
        case openLedger
        /// Its pause or setup check could not be read; refused until the store can be.
        case readStore
        /// Paused: Resume.
        case resume
        /// Its setup check has not passed: open and run it.
        case runSetup
        /// Cooling: back at the cooldown's end, when it is known.
        case cooling(AccountCooling?)
        /// Above the reserve: the blocking window's reset, when one is ahead, or a higher reserve.
        case reserve(at: Date?, remaining: TimeInterval?)
        /// Ahead of weekly pace: the moment the week catches up, when known, or pacing off.
        case pacing(at: Date?, remaining: TimeInterval?)
    }

    public let verdict: Verdict
    /// The reason the chooser weighs first; nil when nothing refuses it.
    public let lead: AccountReadinessReason?
    /// Every other reason, in the chooser's order, kept below the headline.
    public let others: [AccountReadinessReason]
    public let remedy: Remedy

    /// From the card's readiness, its usage status and cooldown, and the ledger's account, whose
    /// windows say when a reserve or pacing refusal clears (S-30's `ResetSchedule.release`).
    public init(
        readiness: AccountReadiness, usage: AccountUsageStatus, cooling: AccountCooling?, account: AccountUsage?,
        now: Date?
    ) {
        lead = readiness.first
        others = Array(readiness.reasons.dropFirst())
        guard let lead else {
            switch usage {
            case .unavailable:
                verdict = .unknown
                remedy = .openLedger
            case .noReading, .failed(_, keptFigures: false):
                verdict = .availableUsageUnknown
                remedy = .readUsage
            case .read, .failed(_, keptFigures: true):
                verdict = .available
                remedy = .none
            }
            return
        }
        verdict = .blocked
        func release(_ refusal: WorkRefusal) -> (at: Date?, remaining: TimeInterval?) {
            let at = account.flatMap { ResetSchedule.release(Eligibility([refusal]), usage: $0, at: now ?? .distantPast) }
            return (at, AccountsViewModel.remaining(until: at, now: now))
        }
        switch lead {
        case .unreadable: remedy = .readStore
        case .paused: remedy = .resume
        case .unconfigured: remedy = .runSetup
        case .cooling: remedy = .cooling(cooling)
        case .reserve(let window, let used, let reserve):
            let clears = release(.reserve(window: window, usedPercent: used, reservePercent: reserve))
            remedy = .reserve(at: clears.at, remaining: clears.remaining)
        case .pacing(let used, let pace):
            let clears = release(.pacing(usedPercent: used, pacePercent: pace))
            remedy = .pacing(at: clears.at, remaining: clears.remaining)
        }
    }

    init(verdict: Verdict, lead: AccountReadinessReason?, others: [AccountReadinessReason], remedy: Remedy) {
        self.verdict = verdict
        self.lead = lead
        self.others = others
        self.remedy = remedy
    }

    /// True only when nothing refuses it: an unknown ledger is not permission.
    public var takesWork: Bool { verdict == .available || verdict == .availableUsageUnknown }

    /// The headline's status: symbol and role, never colour alone.
    public var status: (symbol: String, role: PaletteRole) {
        switch verdict {
        case .available: (StatusRole.landed.symbol, StatusRole.landed.role)
        case .availableUsageUnknown: ("checkmark.circle.badge.questionmark", StatusRole.attention.role)
        case .blocked:
            if case .cooling? = lead {
                (StatusRole.cooling.symbol, StatusRole.cooling.role)
            } else {
                (StatusRole.waiting.symbol, StatusRole.waiting.role)
            }
        case .unknown: ("questionmark.circle.fill", StatusRole.attention.role)
        }
    }
}

/// S-177's strings, in the SETUP lane's `PolishSetup` table.
public enum AccountAvailabilityStrings {
    public static let keys = [
        "accounts.availability.available", "accounts.availability.usageUnknown", "accounts.availability.unknown",
        "accounts.availability.unreadable", "accounts.availability.paused", "accounts.availability.unconfigured",
        "accounts.availability.cooling", "accounts.availability.reserve", "accounts.availability.pacing",
        "accounts.availability.also",
        "accounts.remedy.readUsage", "accounts.remedy.openLedger", "accounts.remedy.readStore",
        "accounts.remedy.resume", "accounts.remedy.runSetup", "accounts.remedy.cooling.unknown",
        "accounts.remedy.reserve", "accounts.remedy.reserve.at", "accounts.remedy.reserve.unknown",
        "accounts.remedy.pacing", "accounts.remedy.pacing.at", "accounts.remedy.pacing.unknown",
    ]

    static func text(_ key: String, bundle: Bundle?) -> String {
        PolishSetupStrings.text(key, bundle: bundle)
    }

    /// "Available for new work", "Paused: takes no new work", "Availability unknown".
    public static func headline(_ availability: AccountAvailability, bundle: Bundle? = nil) -> String {
        switch availability.verdict {
        case .available: return text("accounts.availability.available", bundle: bundle)
        case .availableUsageUnknown: return text("accounts.availability.usageUnknown", bundle: bundle)
        case .unknown: return text("accounts.availability.unknown", bundle: bundle)
        case .blocked: break
        }
        switch availability.lead {
        case .unreadable, nil: return text("accounts.availability.unreadable", bundle: bundle)
        case .paused: return text("accounts.availability.paused", bundle: bundle)
        case .unconfigured: return text("accounts.availability.unconfigured", bundle: bundle)
        case .cooling: return text("accounts.availability.cooling", bundle: bundle)
        case .reserve: return text("accounts.availability.reserve", bundle: bundle)
        case .pacing: return text("accounts.availability.pacing", bundle: bundle)
        }
    }

    /// The remedy beside the headline: "Press Resume to give it new work", "Back at 11:30, in 2
    /// hours", "Frees Sun 18:00, in 3 days, 8 hours, or raise the reserve in Set rules"; nil when
    /// an available account needs nothing.
    public static func remedy(
        _ availability: AccountAvailability, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String? {
        func timed(_ key: String, _ at: Date?, _ remaining: TimeInterval?) -> String {
            guard let at else { return text("\(key).unknown", bundle: bundle) }
            let moment = AccountsStrings.moment(at, now: now, locale: locale, timeZone: timeZone)
            guard let remaining else { return String(format: text("\(key).at", bundle: bundle), locale: locale, moment) }
            return String(format: text(key, bundle: bundle), locale: locale, moment,
                          AccountsStrings.countdown(remaining, locale: locale))
        }
        switch availability.remedy {
        case .none: return nil
        case .readUsage: return text("accounts.remedy.readUsage", bundle: bundle)
        case .openLedger: return text("accounts.remedy.openLedger", bundle: bundle)
        case .readStore: return text("accounts.remedy.readStore", bundle: bundle)
        case .resume: return text("accounts.remedy.resume", bundle: bundle)
        case .runSetup: return text("accounts.remedy.runSetup", bundle: bundle)
        case .cooling(let cooling?):
            return AccountsStrings.returns(cooling, now: now, bundle: bundle, locale: locale, timeZone: timeZone)
        case .cooling(nil): return text("accounts.remedy.cooling.unknown", bundle: bundle)
        case .reserve(let at, let remaining): return timed("accounts.remedy.reserve", at, remaining)
        case .pacing(let at, let remaining): return timed("accounts.remedy.pacing", at, remaining)
        }
    }

    /// "Also holding it back", above the reasons after the first.
    public static func also(bundle: Bundle? = nil) -> String {
        text("accounts.availability.also", bundle: bundle)
    }

    /// What VoiceOver reads for the headline: the headline, its remedy, then each other reason.
    public static func spoken(
        _ card: AccountCardModel, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        let availability = card.availability
        var parts = [headline(availability, bundle: bundle)]
        if let lead = availability.lead {
            parts.append(WorkspaceStrings.reason(lead, workers: card.workersInUse, bundle: bundle, locale: locale))
        }
        if let remedy = remedy(availability, now: now, bundle: bundle, locale: locale, timeZone: timeZone) {
            parts.append(remedy)
        }
        if !availability.others.isEmpty {
            parts.append(also(bundle: bundle))
            parts += availability.others.map {
                WorkspaceStrings.reason($0, workers: card.workersInUse, bundle: bundle, locale: locale)
            }
        }
        parts.append(WorkspaceStrings.nextReset(card, now: now, bundle: bundle, locale: locale, timeZone: timeZone))
        return parts.joined(separator: ". ")
    }
}

/// How an account's usage figures were read (S-152): a missing reading is never zero, and a
/// failed or unavailable one says why.
public enum AccountUsageStatus: Equatable, Sendable {
    /// Read without failing, at the time the ledger last read it, when it says.
    case read(at: Date?)
    /// Nothing to read yet, with the adapter's reason ("no status file at …").
    case noReading(String?)
    /// The latest read failed. `keptFigures` says whether the last good figures are still shown.
    case failed(String, keptFigures: Bool)
    /// No ledger could be opened, so no account has usage.
    case unavailable(String)

    init(ledger: LedgerState, account: AccountUsage?) {
        if let reason = ledger.unavailable {
            self = .unavailable(reason)
        } else if let failure = account?.failure {
            self = .failed(failure.reason, keptFigures: account?.windows.contains(where: \.hasData) ?? false)
        } else if let account, account.windows.contains(where: \.hasData) {
            self = .read(at: account.readAt)
        } else {
            self = .noReading(account?.note)
        }
    }
}

/// One window's capacity profile: the tokens it holds and what that rests on, or none known,
/// and the tokens Croisquessein's sessions spent in it.
public struct AccountProfileLine: Identifiable, Equatable, Sendable {
    public let kind: UsageWindowKind
    /// Nil when no capacity is learned or guessed.
    public let capacity: Int?
    public let basis: Capacity.Basis?
    public let spent: Int

    public init(kind: UsageWindowKind, window: CapacityWindow?) {
        self.kind = kind
        capacity = window?.capacity?.tokens
        basis = window?.capacity?.basis
        spent = window?.tokens ?? 0
    }

    public var id: String { kind.rawValue }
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

// MARK: Links (S-152)

/// Where one account blocker leads: its Accounts card, or its setup check in Configuration when
/// the setup check is why it gets no work. Projects keeps its row, so returning finds it in place.
public enum AccountLink: Equatable, Sendable {
    case account(Provider)
    case setup(Provider)

    public init(_ block: ItemTraceModel.AccountBlock) {
        self = block.reason == .unconfigured ? .setup(block.provider) : .account(block.provider)
    }

    public var provider: Provider {
        switch self {
        case .account(let provider), .setup(let provider): provider
        }
    }

    public var symbol: String {
        switch self {
        case .account: "gauge.with.dots.needle.67percent"
        case .setup: "wrench.and.screwdriver"
        }
    }

    /// The destination and selection it opens: Accounts at the card's anchor, or Configuration at
    /// the tool's check.
    public var destination: (view: String, item: String) {
        switch self {
        case .account(let provider): ("accounts", AccountAnchor(provider: provider).name)
        case .setup(let provider): (Navigation.configuration, provider.rawValue)
        }
    }

    @MainActor public func open(in navigation: Navigation?) {
        let destination = destination
        navigation?.show(destination.view, item: destination.item)
    }
}

// MARK: Strings (S-152)

extension WorkspaceStrings {
    /// S-152's keys in the `Workspace` table: the account cards' readiness, identity, usage, reset,
    /// profile and setup, Projects' added reasons and links, and the remote builds section.
    public static let accountKeys = [
        "workspace.accounts.reserve", "workspace.accounts.pacing", "workspace.accounts.unreadable",
        "workspace.accounts.link.account", "workspace.accounts.link.setup",
        "workspace.account.window.five-hour", "workspace.account.window.weekly",
        "workspace.account.identity.verified", "workspace.account.identity.unknown",
        "workspace.account.next.ready", "workspace.account.next.skipped",
        "workspace.account.reason.paused", "workspace.account.reason.cooling", "workspace.account.reason.cooling.unknown",
        "workspace.account.reason.unconfigured", "workspace.account.reason.reserve", "workspace.account.reason.pacing",
        "workspace.account.reason.unreadable",
        "workspace.account.usage.read", "workspace.account.usage.readUnknown", "workspace.account.usage.none",
        "workspace.account.usage.failed", "workspace.account.usage.failedKept", "workspace.account.usage.unavailable",
        "workspace.account.usage.missing",
        "workspace.account.nextReset", "workspace.account.nextReset.at", "workspace.account.nextReset.none",
        "workspace.account.profile", "workspace.account.profile.capacity", "workspace.account.profile.none",
        "workspace.account.profile.basis.configured guess", "workspace.account.profile.basis.limit error",
        "workspace.account.profile.basis.reported figure", "workspace.account.profile.spent",
        "workspace.account.rules.pacing", "workspace.account.on", "workspace.account.off",
        "workspace.account.setup", "workspace.account.setup.label",
        "workspace.remote.title", "workspace.remote.waiting", "workspace.remote.capacity",
        "workspace.remote.setup", "workspace.remote.setup.detail",
    ]

    /// A window's name inside a sentence: "five-hour", "weekly".
    public static func windowName(_ kind: UsageWindowKind, bundle: Bundle? = nil) -> String {
        text("workspace.account.window.\(kind.rawValue)", bundle: bundle)
    }

    /// Where a blocker link goes, for VoiceOver: "Opens Codex in Accounts".
    public static func accountLink(_ link: AccountLink, bundle: Bundle? = nil) -> String {
        switch link {
        case .account(let provider):
            String(format: text("workspace.accounts.link.account", bundle: bundle), provider.displayName)
        case .setup(let provider):
            String(format: text("workspace.accounts.link.setup", bundle: bundle), provider.displayName)
        }
    }

    /// "Verified as Studio team", or "Codex account, identity not reported".
    public static func identity(_ card: AccountCardModel, bundle: Bundle? = nil) -> String {
        if let label = card.identity {
            return String(format: text("workspace.account.identity.verified", bundle: bundle), label)
        }
        return String(format: text("workspace.account.identity.unknown", bundle: bundle), card.name)
    }

    /// "Can take the next item" or "Skipped for the next item".
    public static func readiness(_ readiness: AccountReadiness, bundle: Bundle? = nil) -> String {
        text(readiness.canTakeNext ? "workspace.account.next.ready" : "workspace.account.next.skipped", bundle: bundle)
    }

    /// One reason on the account's own card, where its name is already said: "Above the 85%
    /// reserve: weekly window at 91%". A pause counts the running work that carries on.
    public static func reason(
        _ reason: AccountReadinessReason, workers: Int = 0, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        switch reason {
        case .paused:
            return String(format: text("workspace.account.reason.paused", bundle: bundle), locale: locale, workers)
        case .cooling(let remaining?):
            return String(format: text("workspace.account.reason.cooling", bundle: bundle), locale: locale,
                          AccountsStrings.countdown(remaining, locale: locale))
        case .cooling(nil):
            return text("workspace.account.reason.cooling.unknown", bundle: bundle)
        case .unconfigured:
            return text("workspace.account.reason.unconfigured", bundle: bundle)
        case .reserve(let window, let used, let reserve):
            return String(format: text("workspace.account.reason.reserve", bundle: bundle), locale: locale,
                          AccountsStrings.percent(Double(reserve), locale: locale), windowName(window, bundle: bundle),
                          AccountsStrings.percent(used, locale: locale))
        case .pacing(let used, let pace):
            return String(format: text("workspace.account.reason.pacing", bundle: bundle), locale: locale,
                          AccountsStrings.percent(used, locale: locale), AccountsStrings.percent(pace, locale: locale))
        case .unreadable:
            return text("workspace.account.reason.unreadable", bundle: bundle)
        }
    }

    /// How the usage was read: "Usage read at 09:25", "No usage reading yet", "The last usage
    /// read failed; the last good figures stay", "Usage unavailable: the ledger could not be opened".
    public static func usage(
        _ status: AccountUsageStatus, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        switch status {
        case .read(let at?):
            return String(format: text("workspace.account.usage.read", bundle: bundle),
                          AccountsStrings.moment(at, now: now, locale: locale, timeZone: timeZone))
        case .read(nil): return text("workspace.account.usage.readUnknown", bundle: bundle)
        case .noReading: return text("workspace.account.usage.none", bundle: bundle)
        case .failed(_, let kept):
            return text(kept ? "workspace.account.usage.failedKept" : "workspace.account.usage.failed", bundle: bundle)
        case .unavailable: return text("workspace.account.usage.unavailable", bundle: bundle)
        }
    }

    /// The source's own words under the usage line, never translated: the adapter's note, the
    /// read's failure or why the ledger is closed. Nil when there is nothing to add.
    public static func usageDetail(_ status: AccountUsageStatus) -> String? {
        switch status {
        case .read: nil
        case .noReading(let note): note
        case .failed(let reason, _), .unavailable(let reason): reason
        }
    }

    /// "A window with no data has no reading. It is not zero."
    public static func missing(bundle: Bundle? = nil) -> String {
        text("workspace.account.usage.missing", bundle: bundle)
    }

    /// "Next reset 13:00, in 3 hours, 30 minutes", "Next reset Thu 13:00" or "No reset known".
    public static func nextReset(
        _ card: AccountCardModel, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        guard let reset = card.nextReset else { return text("workspace.account.nextReset.none", bundle: bundle) }
        let at = AccountsStrings.moment(reset, now: now, locale: locale, timeZone: timeZone)
        guard let remaining = card.nextResetRemaining else {
            return String(format: text("workspace.account.nextReset.at", bundle: bundle), locale: locale, at)
        }
        return String(format: text("workspace.account.nextReset", bundle: bundle), locale: locale, at,
                      AccountsStrings.countdown(remaining, locale: locale))
    }

    /// "Five-hour: 1,200,000 tokens, learned from a reported figure", or "Weekly: no capacity known".
    public static func profile(_ line: AccountProfileLine, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        let window = AccountsStrings.windowName(RemoteAccountsState.Window(rawValue: line.kind.rawValue) ?? .fiveHour,
                                                bundle: bundle)
        guard let capacity = line.capacity, let basis = line.basis else {
            return String(format: text("workspace.account.profile.none", bundle: bundle), window)
        }
        return String(format: text("workspace.account.profile.capacity", bundle: bundle), locale: locale, window,
                      capacity.formatted(.number.locale(locale)),
                      text("workspace.account.profile.basis.\(basis.rawValue)", bundle: bundle))
    }

    /// "12,400 tokens spent in this window", with each locale's plural forms.
    public static func spent(_ line: AccountProfileLine, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.account.profile.spent", bundle: bundle), locale: locale, line.spent)
    }

    /// "On" or "Off".
    public static func toggle(_ on: Bool, bundle: Bundle? = nil) -> String {
        text(on ? "workspace.account.on" : "workspace.account.off", bundle: bundle)
    }

    /// "Nothing waiting", "1 job waiting", "4 jobs waiting".
    public static func remoteWaiting(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.remote.waiting", bundle: bundle), locale: locale, count)
    }

    /// "Holds new work above 4 waiting", with each locale's plural forms.
    public static func remoteCapacity(_ threshold: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.remote.capacity", bundle: bundle), locale: locale, threshold)
    }
}
