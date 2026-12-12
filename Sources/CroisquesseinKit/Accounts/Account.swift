/// A provider Croisquessein drives through its official CLI. Version 1 covers two, and holds
/// one account for each: usage and accounts are keyed by provider, never by login, because
/// several accounts on one provider are out of scope (SPEC.md, Scope and principles).
public enum Provider: String, CaseIterable, Codable, Sendable {
    case claudeCode = "claude-code"
    case codex

    /// The product's own name. Not translated: it is the same in every locale.
    public var displayName: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        }
    }
}

/// One provider's account as the store holds it.
public struct Account: Equatable, Codable, Sendable {
    public var provider: Provider
    /// A paused account gets no new work until it is resumed. Survives a relaunch.
    public var paused: Bool

    public init(provider: Provider, paused: Bool = false) {
        self.provider = provider
        self.paused = paused
    }
}

/// The complexity tiers each account may take (SPEC.md, Complexity tiers; S-48): tier 1 goes to any
/// account, tiers 2 and 3 to Claude Code or Codex, so in version 1 both allow every tier. Kept per
/// account anyway, so 1.1's accounts plug in with their own. Stored as JSON under `accounts.tiers`,
/// keyed by provider; an account it does not name allows every tier.
public struct AccountTiers: Codable, Equatable, Sendable {
    /// The `settings` key the tiers are stored under.
    public static let settingKey = "accounts.tiers"
    /// Every tier there is, 1 to 3.
    public static let all: Set<Int> = Set(QueueItem.Tier.allowed)
    /// Both accounts allow every tier: SPEC.md's table for Claude Code and Codex.
    public static let standard = AccountTiers(allowed: [:])

    /// Each named account's tiers.
    public var allowed: [Provider: Set<Int>]

    public init(allowed: [Provider: Set<Int>]) {
        self.allowed = allowed
    }

    /// The tiers `provider` allows: its own, or every tier when it has none set.
    public func tiers(_ provider: Provider) -> Set<Int> {
        allowed[provider] ?? Self.all
    }

    /// Whether `provider` may take an item of `tier`.
    public func allows(_ provider: Provider, _ tier: Int) -> Bool {
        tiers(provider).contains(tier)
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ provider: Provider) { stringValue = provider.rawValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// `{"codex": [1], "claude-code": [1, 2, 3]}`; an unknown provider and a tier outside 1 to 3
    /// are ignored.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        var allowed: [Provider: Set<Int>] = [:]
        for provider in Provider.allCases {
            if let tiers = try container.decodeIfPresent([Int].self, forKey: Key(provider)) {
                allowed[provider] = Set(tiers).intersection(Self.all)
            }
        }
        self.allowed = allowed
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for provider in Provider.allCases {
            if let tiers = allowed[provider] { try container.encode(tiers.sorted(), forKey: Key(provider)) }
        }
    }
}

/// Whether the runtime store could be opened, as the menu shows it ("Fail visible").
public enum StoreStatus: Equatable, Codable, Sendable {
    case open
    /// The file was written by a newer Croisquessein. It was refused and left untouched.
    case newerDatabase(found: Int, supported: Int)
    /// Any other failure to open or write the store, with its reason.
    case failed(String)
}

/// The accounts part of what the views read: every account and whether the store is usable.
public struct AccountsState: Equatable, Codable, Sendable {
    public var accounts: [Account]
    public var store: StoreStatus

    public init(accounts: [Account] = [], store: StoreStatus = .open) {
        self.accounts = accounts
        self.store = store
    }
}
