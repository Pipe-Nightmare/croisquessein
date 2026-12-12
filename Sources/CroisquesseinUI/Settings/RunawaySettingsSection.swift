import CroisquesseinKit
import Foundation
import SwiftUI
/// Settings → Runaway detection (S-81): the lease status command (`docs/ADAPTERS.md#lease-status`),
/// the quiet period, the repeat limit and the burn multiple, with SPEC's defaults shown, and each
/// account's maximum length, turns and child agents read only, since those are set on its card
/// (S-57). It edits a `RunawaySettings` value and stores nothing itself; `SettingsView` binds it to
/// the store, which refuses a value out of range, and passes the refusals in to be shown.
public struct RunawaySettingsSection: View {
    @Binding private var settings: RunawaySettings
    private let refusals: [RunawaySettingsRefusal]
    @Environment(\.colorScheme) private var colorScheme
    public init(settings: Binding<RunawaySettings>, refusals: [RunawaySettingsRefusal] = []) {
        _settings = settings
        self.refusals = refusals
    }
    /// Strings in the `RunawaySettings` table, `Resources/RunawaySettings.xcstrings`.
    public enum Strings {
        public static let table = "RunawaySettings"
        public static let titleKey = "runawaySettings.title"
        public static let leaseCommandKey = "runawaySettings.leaseCommand"
        public static let notSetKey = "runawaySettings.notSet"
        public static let quietMinutesKey = "runawaySettings.quietMinutes"
        public static let repeatLimitKey = "runawaySettings.repeatLimit"
        public static let burnMultipleKey = "runawaySettings.burnMultiple"
        public static let minutesKey = "runawaySettings.minutes"
        public static let defaultsKey = "runawaySettings.defaults"
        public static let footerKey = "runawaySettings.footer"
        public static let maxLengthKey = "runawaySettings.account.maxLength"
        public static let maxTurnsKey = "runawaySettings.account.maxTurns"
        public static let maxChildAgentsKey = "runawaySettings.account.maxChildAgents"
        public static let accountsFooterKey = "runawaySettings.accountsFooter"
        /// The key of `refusal`'s reason.
        public static func refusedKey(_ refusal: RunawaySettingsRefusal) -> String {
            "runawaySettings.refused.\(refusal.rawValue)"
        }
        public static let keys = [
            titleKey, leaseCommandKey, notSetKey, quietMinutesKey, repeatLimitKey, burnMultipleKey, minutesKey,
            defaultsKey, footerKey, maxLengthKey, maxTurnsKey, maxChildAgentsKey, accountsFooterKey,
        ] + RunawaySettingsRefusal.allCases.map(refusedKey)
        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
        /// "15 minutes", plural by the count.
        public static func minutes(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
            String(format: string(minutesKey, bundle: bundle), locale: locale, count)
        }
        /// SPEC's defaults: "Defaults: 15 minutes quiet, a repeat limit of 5, 3 times the normal rate."
        public static func defaults(bundle: Bundle? = nil, locale: Locale = .current) -> String {
            let quiet = minutes(Int(RunawaySettings.defaultNoProgressMinutes), bundle: bundle, locale: locale)
            let multiple = BurnRateRule.defaultMultiple.formatted(.number.locale(locale))
            return String(
                format: string(defaultsKey, bundle: bundle), locale: locale, quiet, RunawaySettings.defaultRepeatLimit,
                multiple)
        }
        /// One account limit's label, `key` one of the three limit keys: "Codex maximum length".
        public static func account(_ key: String, _ provider: Provider, bundle: Bundle? = nil) -> String {
            String(format: string(key, bundle: bundle), provider.displayName)
        }
        /// An account limit as shown read only: its number, minutes for the length, or "Not set".
        public static func limit(minutes value: Double?, bundle: Bundle? = nil, locale: Locale = .current) -> String {
            guard let value else { return string(notSetKey, bundle: bundle) }
            return minutes(Int(value.rounded()), bundle: bundle, locale: locale)
        }
        public static func limit(count value: Int?, bundle: Bundle? = nil, locale: Locale = .current) -> String {
            guard let value else { return string(notSetKey, bundle: bundle) }
            return value.formatted(.number.locale(locale))
        }
        /// Each refusal's reason, in field order.
        public static func refused(_ refusals: [RunawaySettingsRefusal], bundle: Bundle? = nil) -> [String] {
            refusals.map { string(refusedKey($0), bundle: bundle) }
        }
    }
    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.leaseCommandKey), text: $settings.leaseStatusCommand,
                prompt: Text(Strings.string(Strings.notSetKey)))
            TextField(Strings.string(Strings.quietMinutesKey), value: $settings.noProgressMinutes, format: .number)
            TextField(Strings.string(Strings.repeatLimitKey), value: $settings.repeatLimit, format: .number)
            TextField(Strings.string(Strings.burnMultipleKey), value: $settings.burnMultiple, format: .number)
            ForEach(Strings.refused(refusals), id: \.self) { reason in
                Label(reason, systemImage: StatusRole.failed.symbol)
                    .foregroundStyle(StatusRole.failed.role.color(in: colorScheme))
            }
            ForEach(Provider.allCases, id: \.self) { provider in
                let limits = settings.limits(for: provider)
                LabeledContent(Strings.account(Strings.maxLengthKey, provider), value: Strings.limit(minutes: limits.maxMinutes))
                LabeledContent(Strings.account(Strings.maxTurnsKey, provider), value: Strings.limit(count: limits.maxTurns))
                LabeledContent(
                    Strings.account(Strings.maxChildAgentsKey, provider), value: Strings.limit(count: limits.maxChildAgents))
            }
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            VStack(alignment: .leading) {
                Text(Strings.defaults())
                Text(Strings.string(Strings.footerKey))
                Text(Strings.string(Strings.accountsFooterKey))
            }
        }
    }
}
