import CroisquesseinRemote
import Foundation

extension RemoteAccountsState {
    /// One account per provider, in `Provider.allCases` order, from the ledger (S-78), the stored
    /// pauses and the running sessions (S-84). Read time is the snapshot's "now", the Studio's.
    package init(snapshot: CroisquesseinSnapshot, host: StudioIdentity) {
        self.init(host: host, accounts: Self.accounts(
            ledger: snapshot.ledger, accounts: snapshot.accounts,
            running: snapshot.sessions.running.map(\.provider)), now: snapshot.now)
    }

    /// The same projection the Studio's own Accounts cards draw from. `running` holds one provider
    /// per running session.
    package static func accounts(ledger: LedgerState, accounts: AccountsState, running: [Provider]) -> [Account] {
        Provider.allCases.map { provider in
            Account(usage: ledger.account(provider) ?? AccountUsage(provider: provider),
                    paused: accounts.accounts.first { $0.provider == provider }?.paused ?? false,
                    workers: running.filter { $0 == provider }.count)
        }
    }
}

extension RemoteAccountsState.Account {
    /// The fields are listed one by one, so the read's failure and note, the estimate's evidence and
    /// anything added to `AccountUsage` later stay on the host.
    package init(usage: AccountUsage, paused: Bool, workers: Int) {
        self.init(
            provider: RemoteSessionsState.Account(rawValue: usage.provider.rawValue) ?? .claudeCode,
            windows: usage.windows.map { reading in
                RemoteAccountsState.Figure(
                    window: RemoteAccountsState.Window(reading.kind), usedPercent: reading.usedPercent,
                    source: reading.source.flatMap { RemoteAccountsState.Source(rawValue: $0.rawValue) },
                    resetsAt: reading.resetsAt)
            },
            cooling: usage.cooldown.map {
                RemoteAccountsState.Cooling(window: RemoteAccountsState.Window($0.window), until: $0.until)
            },
            paused: paused, workers: workers)
    }
}

extension RemoteAccountsState.Window {
    package init(_ kind: UsageWindowKind) {
        switch kind {
        case .fiveHour: self = .fiveHour
        case .weekly: self = .weekly
        }
    }
}
