import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Account rules: each account's reserve, whether weekly pacing applies
/// (`docs/ADAPTERS.md#eligibility`), and the capacity guess each window's estimate starts from
/// (S-29, `docs/ADAPTERS.md#capacity-profiles`). It edits an `AccountRules` value and stores nothing itself;
/// `SettingsView` binds it to the store. The account card's rules sheet (S-57) edits the same
/// stored values.
public struct AccountRulesSettingsSection: View {
    @Binding private var rules: AccountRules

    public init(rules: Binding<AccountRules>) {
        _rules = rules
    }

    /// Strings in the `AccountRulesSettings` table, `Resources/AccountRulesSettings.xcstrings`.
    public enum Strings {
        public static let table = "AccountRulesSettings"
        public static let titleKey = "accountRulesSettings.title"
        public static let reserveKey = "accountRulesSettings.reserve"
        public static let pacingKey = "accountRulesSettings.pacing"
        public static let footerKey = "accountRulesSettings.footer"
        public static let fiveHourGuessKey = "accountRulesSettings.fiveHourGuess"
        public static let weeklyGuessKey = "accountRulesSettings.weeklyGuess"
        public static let capacityFooterKey = "accountRulesSettings.capacityFooter"
        public static let keys = [
            titleKey, reserveKey, pacingKey, footerKey, fiveHourGuessKey, weeklyGuessKey, capacityFooterKey,
        ]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }

        /// "Codex reserve: 85%".
        public static func reserve(_ provider: Provider, _ percent: Int, bundle: Bundle? = nil) -> String {
            String(format: string(reserveKey, bundle: bundle), provider.displayName, percent)
        }

        /// "Pace Codex's weekly usage".
        public static func pacing(_ provider: Provider, bundle: Bundle? = nil) -> String {
            String(format: string(pacingKey, bundle: bundle), provider.displayName)
        }

        /// "Codex five-hour capacity guess, in tokens".
        public static func capacityGuess(
            _ provider: Provider, _ window: UsageWindowKind, bundle: Bundle? = nil
        ) -> String {
            let key = window == .fiveHour ? fiveHourGuessKey : weeklyGuessKey
            return String(format: string(key, bundle: bundle), provider.displayName)
        }
    }

    public var body: some View {
        Section {
            ForEach(Provider.allCases, id: \.self) { provider in
                Stepper(value: rule(provider).reservePercent, in: 0...100) {
                    Text(Strings.reserve(provider, rules[provider].reservePercent))
                }
                Toggle(Strings.pacing(provider), isOn: rule(provider).weeklyPacing)
                ForEach(UsageWindowKind.allCases, id: \.self) { window in
                    TextField(Strings.capacityGuess(provider, window), value: guess(provider, window), format: .number)
                }
            }
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            VStack(alignment: .leading) {
                Text(Strings.string(Strings.footerKey))
                Text(Strings.string(Strings.capacityFooterKey))
            }
        }
    }

    /// The guess as a number field edits it: 0 for none.
    private func guess(_ provider: Provider, _ window: UsageWindowKind) -> Binding<Int> {
        Binding(
            get: { rules[provider].capacityGuess(window) ?? 0 },
            set: { rules[provider].setCapacityGuess($0, for: window) })
    }

    private func rule(_ provider: Provider) -> Binding<AccountRule> {
        Binding(get: { rules[provider] }, set: { rules[provider] = $0 })
    }
}
