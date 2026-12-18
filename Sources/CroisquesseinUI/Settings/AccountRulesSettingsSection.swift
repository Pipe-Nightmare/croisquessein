import CroisquesseinKit
import Foundation
import SwiftUI

/// Accounts → Rules → Limits (S-153; S-28's Settings → Account rules until then): each account's
/// reserve, weekly pacing (`docs/ADAPTERS.md#eligibility`), capacity guesses
/// (`docs/ADAPTERS.md#capacity-profiles`) and session limits, read from the same snapshot as its
/// card. It edits nothing in place: Edit rules opens the account's one rules editor, the sheet the
/// card's Set rules opens too, so a rule has a single editor and both places show what it stored.
public struct AccountRulesSettingsSection: View {
    public let cards: [AccountCardModel]
    let enabled: Bool
    let onEdit: (Provider) -> Void
    @Environment(\.locale) private var locale

    public init(cards: [AccountCardModel], enabled: Bool = true, onEdit: @escaping (Provider) -> Void) {
        self.cards = cards
        self.enabled = enabled
        self.onEdit = onEdit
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

        /// "Codex reserve: 85%": the reserve line's spoken name.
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
        RulesBlock(title: WorkspaceStrings.text("workspace.rules.limits")) {
            ForEach(cards) { card in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 12) {
                        AccountNameLine(name: card.name, hue: card.hue)
                        Spacer(minLength: 8)
                        Button { onEdit(card.provider) } label: {
                            Label(WorkspaceStrings.text("workspace.rules.edit"), systemImage: "slider.horizontal.3")
                        }
                        .buttonStyle(AccountButtonStyle())
                        .disabled(!enabled)
                        .help(enabled ? "" : AccountsStrings.string("accounts.action.unavailable"))
                        .accessibilityLabel(Text(verbatim: WorkspaceStrings.editRules(card.provider)))
                        .accessibilityIdentifier("rules.\(card.provider.rawValue).edit")
                    }
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                        ForEach(AccountRulesModel.lines(card, locale: locale)) { line in
                            GridRow {
                                Text(verbatim: line.name)
                                    .foregroundStyle(Palette.textSecondary)
                                Text(verbatim: line.value)
                                    .fontWeight(line.isSet ? .semibold : .regular)
                                    .foregroundStyle(line.isSet ? Palette.textPrimary : Palette.textSecondary)
                                    .lineLimit(1)
                            }
                            .typeStyle(.body)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.raised.opacity(0.55),
                            in: RoundedRectangle(cornerRadius: Surfaces.cornerRadius - 4, style: .continuous))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("rules.\(card.provider.rawValue)")
            }
            Text(Strings.string(Strings.footerKey))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: Accounts → Rules (S-153)

/// Accounts → Rules, as the snapshot gives it: each account's card (the rules it shows come from
/// the same stored values), the selection order and the usage sources. A state that names no order
/// or sources gives the standard order and the default sources.
public struct AccountRulesModel: Equatable, Sendable {
    public let cards: [AccountCardModel]
    public let order: AccountOrder
    public let sources: UsageSettings

    public init(snapshot: CroisquesseinSnapshot, sessions: [AccountSession] = []) {
        self.init(accounts: AccountsViewModel(snapshot: snapshot, sessions: sessions), rules: snapshot.rules)
    }

    public init(accounts: AccountsViewModel, rules: AccountRulesState) {
        cards = accounts.cards
        order = rules.order ?? .standard
        sources = rules.sources ?? UsageSettings()
    }

    public func card(_ provider: Provider) -> AccountCardModel? {
        cards.first { $0.provider == provider }
    }

    /// The accounts in the order automatic selection tries them.
    public var ranked: [Provider] { AccountOrderSection.ranked(order) }

    /// One line of an account's limits: its name, its value, and whether it is set.
    public struct Line: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let value: String
        public let isSet: Bool
    }

    /// The lines Limits shows for `card`, in the sheet's order: reserve, weekly pacing, both
    /// capacity guesses, maximum length, turns and child agents. An unset one reads "not set".
    public static func lines(_ card: AccountCardModel, bundle: Bundle? = nil, locale: Locale = .current) -> [Line] {
        func accounts(_ key: String) -> String { AccountsStrings.string(key, bundle: bundle) }
        let guess = { (window: UsageWindowKind) -> Line in
            let tokens = card.rule.capacityGuess(window)
            return Line(
                id: "guess.\(window.rawValue)",
                name: accounts(window == .fiveHour ? "accounts.sheet.fiveHourGuess" : "accounts.sheet.weeklyGuess"),
                value: tokens.map { WorkspaceStrings.tokens($0, bundle: bundle, locale: locale) }
                    ?? AccountsStrings.notSet(bundle: bundle),
                isSet: tokens != nil)
        }
        return [
            Line(id: "reserve", name: accounts("accounts.rules.reserve"),
                 value: AccountsStrings.percent(Double(card.rule.reservePercent), locale: locale), isSet: true),
            Line(id: "pacing", name: WorkspaceStrings.text("workspace.account.rules.pacing", bundle: bundle),
                 value: WorkspaceStrings.toggle(card.rule.weeklyPacing, bundle: bundle), isSet: true),
            guess(.fiveHour), guess(.weekly),
            Line(id: "maxLength", name: accounts("accounts.rules.maxLength"),
                 value: AccountsStrings.maxLength(card.limits, bundle: bundle, locale: locale),
                 isSet: card.limits.maxMinutes != nil),
            Line(id: "maxTurns", name: accounts("accounts.rules.maxTurns"),
                 value: AccountsStrings.maxTurns(card.limits, bundle: bundle, locale: locale),
                 isSet: card.limits.maxTurns != nil),
            Line(id: "childAgents", name: accounts("accounts.rules.childAgents"),
                 value: AccountsStrings.childAgents(card.limits, bundle: bundle, locale: locale),
                 isSet: card.limits.maxChildAgents != nil),
        ]
    }
}

/// Which entry opened an account's rules editor: its card's Set rules, or Accounts → Rules' Edit
/// rules. Either way it is the same editor over the same stored values.
public enum AccountRulesEntry: String, Equatable, Sendable {
    case card, rules
}

/// The one rules editor the window shows (S-153): at most one at a time, for one account. Opening
/// it again while it is open, from either entry, keeps the editor already open and its unsaved
/// edits; Cancel closes it and stores nothing, so neither entry changes.
public struct AccountRulesEditor: Identifiable, Equatable, Sendable {
    public let provider: Provider
    public let entry: AccountRulesEntry
    public var id: String { provider.rawValue }

    public init(provider: Provider, entry: AccountRulesEntry) {
        self.provider = provider
        self.entry = entry
    }

    /// The editor to show after asking for `provider`'s from `entry` while `current` is open.
    public static func open(_ provider: Provider, from entry: AccountRulesEntry, over current: AccountRulesEditor?)
        -> AccountRulesEditor
    {
        current ?? AccountRulesEditor(provider: provider, entry: entry)
    }
}

/// Accounts → Rules: usage sources, limits and selection order, on `surface` below remote builds.
/// Its edits go through the window's account actions; without them (no background service) it is
/// drawn but cannot be changed. `AccountRulesPanel.anchor` is the navigation item that scrolls to it.
struct AccountRulesPanel: View {
    let model: AccountRulesModel
    let enabled: Bool
    let onEdit: (Provider) -> Void
    let onOrder: (AccountOrder) -> Void
    let onSources: (UsageSettings) -> Void

    /// The navigation item that opens Accounts at Rules, as the Settings shortcut does.
    static let anchor = "accounts.rules"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: TypeScale.body + 3, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                    Text(verbatim: WorkspaceStrings.text("workspace.rules.title"))
                        .typeStyle(.title)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Text(verbatim: WorkspaceStrings.text("workspace.rules.detail"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !enabled {
                    Text(AccountsStrings.string("accounts.action.unavailable"))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            AccountRulesSettingsSection(cards: model.cards, enabled: enabled, onEdit: onEdit)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Surfaces.gap) {
                    AccountOrderSection(order: model.order, enabled: enabled, onChange: onOrder)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    UsageSettingsSection(sources: model.sources, enabled: enabled, onSave: onSources)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                VStack(alignment: .leading, spacing: 18) {
                    AccountOrderSection(order: model.order, enabled: enabled, onChange: onOrder)
                    UsageSettingsSection(sources: model.sources, enabled: enabled, onSave: onSources)
                }
            }
        }
        .padding(AccountCardStyle.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(Self.anchor)
    }
}

/// A part of Accounts → Rules: its heading, then its rows.
struct RulesBlock<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: title)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content
        }
    }
}

// MARK: Strings (S-153)

extension WorkspaceStrings {
    /// S-153's keys in the `Workspace` table: Accounts → Rules and the Settings shortcut to it.
    public static let rulesKeys = [
        "workspace.rules.title", "workspace.rules.detail", "workspace.rules.limits", "workspace.rules.edit",
        "workspace.rules.edit.label", "workspace.rules.order", "workspace.rules.order.first",
        "workspace.rules.order.tied", "workspace.rules.sources", "workspace.rules.tokens",
        "workspace.rules.refusal.reserve", "workspace.rules.shortcut", "workspace.rules.shortcut.detail",
        "workspace.rules.shortcut.open",
    ]

    /// Edit rules' spoken name: "Edit Codex rules".
    public static func editRules(_ provider: Provider, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.rules.edit.label", bundle: bundle), provider.displayName)
    }

    /// "Automatic selection tries Codex first when it is eligible".
    public static func orderFirst(_ provider: Provider, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.rules.order.first", bundle: bundle), provider.displayName)
    }

    /// "No accounts share a place", "2 accounts share a place; …", with each locale's plural forms.
    public static func tied(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.rules.order.tied", bundle: bundle), locale: locale, count)
    }

    /// A capacity guess in the locale's digits: "1,200,000 tokens". A guess is never 0 or 1 token in
    /// practice, so it has no plural forms.
    public static func tokens(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.rules.tokens", bundle: bundle), count.formatted(.number.locale(locale)))
    }

    /// Why a typed edit was refused, with the value that stays: "Enter a whole percentage from 0
    /// to 100. The reserve stays at 85%."
    public static func refusal(
        _ refusal: AccountRulesDraft.Refusal, kept reserve: Int, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        switch refusal {
        case .reserve:
            String(format: text("workspace.rules.refusal.reserve", bundle: bundle),
                   AccountsStrings.percent(Double(reserve), locale: locale))
        }
    }
}
