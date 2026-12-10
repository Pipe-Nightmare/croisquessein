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
