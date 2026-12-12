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

    public init(usage: AccountRules = AccountRules(), limits: [String: SessionLimits] = [:], sheet: Provider? = nil) {
        self.usage = usage
        self.limits = limits
        self.sheet = sheet
    }

    /// `provider`'s session limits; all unset when none were set.
    public func limits(for provider: Provider) -> SessionLimits {
        limits[provider.rawValue] ?? SessionLimits()
    }

    private enum CodingKeys: String, CodingKey {
        case usage, limits, sheet
    }

    /// Every part is optional, so a state file names only what it shows.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        usage = try container.decodeIfPresent(AccountRules.self, forKey: .usage) ?? AccountRules()
        limits = try container.decodeIfPresent([String: SessionLimits].self, forKey: .limits) ?? [:]
        sheet = try container.decodeIfPresent(Provider.self, forKey: .sheet)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(usage, forKey: .usage)
        try container.encode(limits, forKey: .limits)
        try container.encodeIfPresent(sheet, forKey: .sheet)
    }
}
