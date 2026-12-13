import Foundation

/// One account's rules for taking new work (SPEC.md, Usage ledger and session rules): the
/// reserve, whether weekly pacing applies, and the capacity guesses estimates start from (S-29).
public struct AccountRule: Codable, Equatable, Sendable {
    /// SPEC's default reserve: no new work above 85% of a window.
    public static let defaultReservePercent = 85

    /// New work is refused once a window's usage is above this percentage, so a running item can
    /// finish inside what is left.
    public var reservePercent: Int
    /// Whether weekly usage is spread across the week: new work is refused while the weekly
    /// window's share used is ahead of the share of the week gone.
    public var weeklyPacing: Bool
    /// The tokens the five-hour window is guessed to hold before its limit (S-29), until a limit
    /// error or a reported figure teaches better. Nil: no guess, and no estimate until then.
    public var fiveHourCapacityGuess: Int?
    /// The weekly window's guess, as `fiveHourCapacityGuess`.
    public var weeklyCapacityGuess: Int?

    public init(
        reservePercent: Int = AccountRule.defaultReservePercent, weeklyPacing: Bool = true,
        fiveHourCapacityGuess: Int? = nil, weeklyCapacityGuess: Int? = nil
    ) {
        self.reservePercent = reservePercent
        self.weeklyPacing = weeklyPacing
        self.fiveHourCapacityGuess = fiveHourCapacityGuess
        self.weeklyCapacityGuess = weeklyCapacityGuess
    }

    /// The capacity guess for `kind`, or nil when none is set.
    public func capacityGuess(_ kind: UsageWindowKind) -> Int? {
        switch kind {
        case .fiveHour: fiveHourCapacityGuess
        case .weekly: weeklyCapacityGuess
        }
    }

    /// Sets the guess for `kind`; nil, 0 or less clears it.
    public mutating func setCapacityGuess(_ tokens: Int?, for kind: UsageWindowKind) {
        let tokens = tokens.flatMap { $0 > 0 ? $0 : nil }
        switch kind {
        case .fiveHour: fiveHourCapacityGuess = tokens
        case .weekly: weeklyCapacityGuess = tokens
        }
    }

    /// Rules stored before a field existed read it as its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reservePercent = try container.decodeIfPresent(Int.self, forKey: .reservePercent) ?? Self.defaultReservePercent
        weeklyPacing = try container.decodeIfPresent(Bool.self, forKey: .weeklyPacing) ?? true
        fiveHourCapacityGuess = try container.decodeIfPresent(Int.self, forKey: .fiveHourCapacityGuess)
        weeklyCapacityGuess = try container.decodeIfPresent(Int.self, forKey: .weeklyCapacityGuess)
    }

    private enum CodingKeys: String, CodingKey {
        case reservePercent, weeklyPacing, fiveHourCapacityGuess, weeklyCapacityGuess
    }
}

/// Settings → Account rules: each account's rule, stored as JSON under `usage.rules` in the
/// `settings` table. An account with no stored rule has the defaults.
public struct AccountRules: Codable, Equatable, Sendable {
    /// The `settings` key the rules are stored under.
    public static let settingKey = "usage.rules"

    public var claudeCode: AccountRule
    public var codex: AccountRule

    public init(claudeCode: AccountRule = AccountRule(), codex: AccountRule = AccountRule()) {
        self.claudeCode = claudeCode
        self.codex = codex
    }

    public subscript(provider: Provider) -> AccountRule {
        get {
            switch provider {
            case .claudeCode: claudeCode
            case .codex: codex
            }
        }
        set {
            switch provider {
            case .claudeCode: claudeCode = newValue
            case .codex: codex = newValue
            }
        }
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ provider: Provider) { stringValue = provider.rawValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Keyed by provider, `{"claude-code": {...}, "codex": {...}}`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        self.init()
        for provider in Provider.allCases {
            if let rule = try container.decodeIfPresent(AccountRule.self, forKey: Key(provider)) { self[provider] = rule }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for provider in Provider.allCases {
            try container.encode(self[provider], forKey: Key(provider))
        }
    }
}

/// One reason an account may not take new work now.
public enum WorkRefusal: Equatable, Sendable, CustomStringConvertible {
    /// The user paused the account (S-08).
    case paused
    /// The tool's last canary failed, or its target could not be written (S-13).
    case unconfigured(String)
    /// No canary has passed since the last render (S-13).
    case canaryDue
    /// A limit error cooled the account until its reset and probe (S-27).
    case cooling(until: Date)
    /// A window's usage is above the account's reserve.
    case reserve(window: UsageWindowKind, usedPercent: Double, reservePercent: Int)
    /// The weekly window's share used is ahead of the share of the week gone.
    case pacing(usedPercent: Double, pacePercent: Double)
    /// The account's pause or canary could not be read, so it is refused rather than guessed.
    case unreadable(String)

    public var description: String {
        switch self {
        case .paused: "paused"
        case .unconfigured(let reason): "unconfigured: \(reason)"
        case .canaryDue: "canary due"
        case .cooling(let until): "cooling until \(ISO8601Text.text(until))"
        case .reserve(let window, let used, let reserve):
            "reserve: \(window.rawValue) window at \(Ledger.percent(used)) is above the \(reserve)% reserve"
        case .pacing(let used, let pace):
            "pacing: weekly window at \(Ledger.percent(used)) is ahead of its \(Int(pace.rounded()))% pace"
        case .unreadable(let reason): "unreadable: \(reason)"
        }
    }
}

extension WorkRefusal: Codable {
    private enum CodingKeys: String, CodingKey {
        case reason, detail, until, window, usedPercent, reservePercent, pacePercent
    }

    private enum Name: String, Codable {
        case paused, unconfigured, canaryDue = "canary due", cooling, reserve, pacing, unreadable
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Name.self, forKey: .reason) {
        case .paused: self = .paused
        case .unconfigured: self = .unconfigured(try container.decode(String.self, forKey: .detail))
        case .canaryDue: self = .canaryDue
        case .cooling:
            self = .cooling(until: try ISO8601Text.date(
                try container.decode(String.self, forKey: .until), key: CodingKeys.until, in: container))
        case .reserve:
            self = .reserve(
                window: try container.decode(UsageWindowKind.self, forKey: .window),
                usedPercent: try container.decode(Double.self, forKey: .usedPercent),
                reservePercent: try container.decode(Int.self, forKey: .reservePercent))
        case .pacing:
            self = .pacing(
                usedPercent: try container.decode(Double.self, forKey: .usedPercent),
                pacePercent: try container.decode(Double.self, forKey: .pacePercent))
        case .unreadable: self = .unreadable(try container.decode(String.self, forKey: .detail))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .paused: try container.encode(Name.paused, forKey: .reason)
        case .unconfigured(let reason):
            try container.encode(Name.unconfigured, forKey: .reason)
            try container.encode(reason, forKey: .detail)
        case .canaryDue: try container.encode(Name.canaryDue, forKey: .reason)
        case .cooling(let until):
            try container.encode(Name.cooling, forKey: .reason)
            try container.encode(ISO8601Text.text(until), forKey: .until)
        case .reserve(let window, let used, let reserve):
            try container.encode(Name.reserve, forKey: .reason)
            try container.encode(window, forKey: .window)
            try container.encode(used, forKey: .usedPercent)
            try container.encode(reserve, forKey: .reservePercent)
        case .pacing(let used, let pace):
            try container.encode(Name.pacing, forKey: .reason)
            try container.encode(used, forKey: .usedPercent)
            try container.encode(pace, forKey: .pacePercent)
        case .unreadable(let reason):
            try container.encode(Name.unreadable, forKey: .reason)
            try container.encode(reason, forKey: .detail)
        }
    }
}

/// May this account take new work now, and every reason it may not (SPEC.md, Usage ledger and
/// session rules). Only new work is refused: nothing here stops a running session, so one whose
/// account crosses the reserve keeps going.
public struct Eligibility: Equatable, Sendable, CustomStringConvertible {
    /// Every reason, in order: paused, unconfigured or canary due, cooling, reserve (five-hour,
    /// then weekly), pacing. Empty when the account may take work.
    public var refusals: [WorkRefusal]

    public init(_ refusals: [WorkRefusal] = []) {
        self.refusals = refusals
    }

    public static let eligible = Eligibility()

    /// Refused only because a limit error cooled the account until `until`.
    public static func cooling(until: Date) -> Eligibility {
        Eligibility([.cooling(until: until)])
    }

    public var mayTakeWork: Bool { refusals.isEmpty }

    /// `eligible`, or every reason, joined by "; ".
    public var description: String {
        refusals.isEmpty ? "eligible" : refusals.map(\.description).joined(separator: "; ")
    }

    /// What the account's usage allows at `now` under `rule`: cooling, then the reserve on each
    /// window, then weekly pacing.
    ///
    /// A cooled window is refused by its cooldown alone. A figure whose reset has passed is from
    /// the window before and judges nothing, so an account is never held at its reserve by a
    /// figure nobody has refreshed. A window with no figure refuses nothing. Pacing is linear:
    /// the weekly window started its length before its reset, and its pace is the share of that
    /// week gone at `now`; it needs the window's reset to know where the week is.
    public static func usage(_ account: AccountUsage, rule: AccountRule, at now: Date) -> Eligibility {
        var refusals: [WorkRefusal] = []
        if let cooldown = account.cooldown { refusals.append(.cooling(until: cooldown.until)) }
        let current = account.windows.filter { reading in
            guard reading.hasData, account.cooldown?.window != reading.kind else { return false }
            return reading.resetsAt.map { $0 > now } ?? true
        }
        for reading in current {
            if let used = reading.usedPercent, used > Double(rule.reservePercent) {
                refusals.append(.reserve(window: reading.kind, usedPercent: used, reservePercent: rule.reservePercent))
            }
        }
        if rule.weeklyPacing, let weekly = current.first(where: { $0.kind == .weekly }),
           let used = weekly.usedPercent, let resetsAt = weekly.resetsAt {
            let length = UsageWindowKind.weekly.length
            // Multiplied before dividing, so a whole-second moment gives the exact pace S-30 releases at.
            let pace = min(max(now.timeIntervalSince(resetsAt - length) * 100 / length, 0), 100)
            if used > pace { refusals.append(.pacing(usedPercent: used, pacePercent: pace)) }
        }
        return Eligibility(refusals)
    }

    /// One answer from every source: the pause, then the canary, then `usage`.
    public static func decide(paused: Bool, canary: CanaryEligibility, usage: Eligibility) -> Eligibility {
        var refusals: [WorkRefusal] = paused ? [.paused] : []
        switch canary {
        case .eligible: break
        case .unconfigured(let reason): refusals.append(.unconfigured(reason))
        case .due: refusals.append(.canaryDue)
        }
        return Eligibility(refusals + usage.refusals)
    }
}

// MARK: - Store

extension Store {
    /// Settings → Account rules, or the defaults until the user sets them.
    public func accountRules() throws -> AccountRules {
        guard let text = try setting(AccountRules.settingKey) else { return AccountRules() }
        return try JSONDecoder().decode(AccountRules.self, from: Data(text.utf8))
    }

    /// Merge the account's rule and optional limits into the current settings in one write.
    public func updateAccountRule(
        _ rule: AccountRule, limits: SessionLimits?, for provider: Provider
    ) throws -> (AccountRule, SessionLimits) {
        let connection = try open()
        try connection.execute("BEGIN IMMEDIATE")
        do {
            var rules = try accountRules()
            var runaway = try runawaySettings()
            let before = (rules[provider], runaway.limits(for: provider))
            rules[provider] = rule
            try setAccountRules(rules)
            if let limits {
                runaway.setLimits(limits, for: provider)
                try setRunawaySettings(runaway)
            }
            try connection.execute("COMMIT")
            return before
        } catch {
            try? connection.execute("ROLLBACK")
            throw error
        }
    }

    public func setAccountRules(_ rules: AccountRules) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(rules), as: UTF8.self), for: AccountRules.settingKey)
    }
}
