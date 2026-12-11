import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Account order: each account's place in the cost order, 1 the cheapest (S-37,
/// [D-08](DECISIONS.md)). Dispatch sends an item to the first eligible account in this order; two
/// accounts on one place are told apart by how much of their tightest window is left. It edits an
/// `AccountOrder` value and stores nothing itself; `SettingsView` binds it to the store.
public struct AccountOrderSection: View {
    @Binding private var order: AccountOrder

    public init(order: Binding<AccountOrder>) {
        _order = order
    }

    /// The places an account may take: one per account, so every order, ties included, can be set.
    public static let places = Array(1...Provider.allCases.count)

    /// Strings in the `AccountOrderSettings` table, `Resources/AccountOrderSettings.xcstrings`.
    public enum Strings {
        public static let table = "AccountOrderSettings"
        public static let titleKey = "accountOrderSettings.title"
        public static let placeKey = "accountOrderSettings.place"
        public static let footerKey = "accountOrderSettings.footer"
        public static let keys = [titleKey, placeKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }

        /// A place in the picker: "1", "2", in the locale's digits.
        public static func place(_ place: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
            String(format: string(placeKey, bundle: bundle), locale: locale, place)
        }
    }

    public var body: some View {
        Section {
            ForEach(Provider.allCases, id: \.self) { provider in
                Picker(provider.displayName, selection: $order[provider]) {
                    ForEach(Self.places, id: \.self) { place in
                        Text(Strings.place(place)).tag(place)
                    }
                }
            }
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}
