import CroisquesseinKit
import Foundation
import SwiftUI

/// The menu bar item's menu, built only from the state it is given, so it can be captured
/// without a store. A hub file: later slices add their section here (S-09, S-10, S-13, …).
public struct MenuBarContent: View {
    let accounts: AccountsState
    let setPaused: (Provider, Bool) -> Void

    public init(accounts: AccountsState, setPaused: @escaping (Provider, Bool) -> Void) {
        self.accounts = accounts
        self.setPaused = setPaused
    }

    public var body: some View {
        Text(EmptyWindow.Strings.noWorkSource())
        Divider()
        switch accounts.store {
        case .open:
            ForEach(accounts.accounts, id: \.provider) { account in
                Toggle(Strings.pause(account.provider), isOn: Binding(
                    get: { account.paused },
                    set: { setPaused(account.provider, $0) }))
            }
        case .newerDatabase(let found, let supported):
            Text(Strings.newerDatabase())
            Text(Strings.newerDatabaseDetail(found: found, supported: supported))
        case .failed(let reason):
            Text(Strings.storeFailed(reason))
        }
    }

    /// Strings in the `MenuBar` table, `Resources/MenuBar.xcstrings`.
    public enum Strings {
        public static let table = "MenuBar"

        /// "Pause Codex": a menu item checked while the account is paused.
        public static func pause(_ provider: Provider, bundle: Bundle? = nil) -> String {
            format("menu.pause", bundle ?? .module, provider.displayName)
        }

        /// "This database is from a newer Croisquessein"
        public static func newerDatabase(bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: "menu.store.newer", value: nil, table: table)
        }

        /// "Version 99; this build reads up to 1. It was left untouched."
        public static func newerDatabaseDetail(found: Int, supported: Int, bundle: Bundle? = nil) -> String {
            format("menu.store.newer.detail", bundle ?? .module, found, supported)
        }

        /// "Croisquessein couldn't open its database: <reason>"
        public static func storeFailed(_ reason: String, bundle: Bundle? = nil) -> String {
            format("menu.store.failed", bundle ?? .module, reason)
        }

        private static func format(_ key: String, _ bundle: Bundle, _ arguments: any CVarArg...) -> String {
            let pattern = bundle.localizedString(forKey: key, value: nil, table: table)
            return String(format: pattern, arguments: arguments)
        }
    }
}
