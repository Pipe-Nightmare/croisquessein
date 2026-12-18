import Foundation

/// Each account's rules as its card shows them and its rules sheet edits them (S-57): S-28's
/// reserve and weekly pacing and S-29's capacity guesses, as stored under `usage.rules`, and
/// S-24's session limits, as stored per account in `runaway.settings`. Absent from a state file:
/// the defaults, with every limit "not set".
public struct AccountRulesState: Codable, Equatable, Sendable {
    /// The reserve, pacing and capacity guesses, keyed by provider like the stored value.
    public var usage: AccountRules
    /// Each account's session limits, keyed by provider name like `RunawaySettings.accounts`.
    public var limits: [String: SessionLimits]
    /// The account whose rules sheet a capture draws open, since a capture has no pointer to press
    /// Set rules with ([D-52](DECISIONS.md)). Nil in the window, which keeps its own.
    public var sheet: Provider?
    /// S-153: the order automatic selection tries the accounts in, as stored; nil when the state
    /// does not say, and Accounts → Rules then shows the standard order.
    public var order: AccountOrder?
    /// S-153: where each account's usage figures are read from, as stored; nil when the state does
    /// not say, and Accounts → Rules then shows the defaults.
    public var sources: UsageSettings?

    public init(
        usage: AccountRules = AccountRules(), limits: [String: SessionLimits] = [:], sheet: Provider? = nil,
        order: AccountOrder? = nil, sources: UsageSettings? = nil
    ) {
        self.usage = usage
        self.limits = limits
        self.sheet = sheet
        self.order = order
        self.sources = sources
    }

    /// `provider`'s session limits; all unset when none were set.
    public func limits(for provider: Provider) -> SessionLimits {
        limits[provider.rawValue] ?? SessionLimits()
    }

    private enum CodingKeys: String, CodingKey {
        case usage, limits, sheet, order, sources
    }

    /// Every part is optional, so a state file names only what it shows.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        usage = try container.decodeIfPresent(AccountRules.self, forKey: .usage) ?? AccountRules()
        limits = try container.decodeIfPresent([String: SessionLimits].self, forKey: .limits) ?? [:]
        sheet = try container.decodeIfPresent(Provider.self, forKey: .sheet)
        order = try container.decodeIfPresent(AccountOrder.self, forKey: .order)
        sources = try container.decodeIfPresent(UsageSettings.self, forKey: .sources)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(usage, forKey: .usage)
        try container.encode(limits, forKey: .limits)
        try container.encodeIfPresent(sheet, forKey: .sheet)
        try container.encodeIfPresent(order, forKey: .order)
        try container.encodeIfPresent(sources, forKey: .sources)
    }
}
