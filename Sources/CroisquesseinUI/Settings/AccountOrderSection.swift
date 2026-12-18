import CroisquesseinKit
import Foundation
import SwiftUI

/// Accounts → Rules → Selection order (S-153; S-37's Settings → Account order until then): each
/// account's place in the cost order, 1 the cheapest ([D-08](DECISIONS.md)). Automatic selection
/// sends an item to the first eligible account in this order; two accounts on one place are told
/// apart by how much of their tightest window is left. It shows the stored order and hands each
/// change to `onChange`, storing nothing itself; a capture, which draws AppKit controls blank, draws
/// each place in a field-shaped box.
public struct AccountOrderSection: View {
    public let order: AccountOrder
    let enabled: Bool
    let onChange: (AccountOrder) -> Void
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.locale) private var locale

    public init(order: AccountOrder, enabled: Bool = true, onChange: @escaping (AccountOrder) -> Void) {
        self.order = order
        self.enabled = enabled
        self.onChange = onChange
    }

    /// The places an account may take: one per account, so every order, ties included, can be set.
    public static let places = Array(1...Provider.allCases.count)

    /// The accounts in the order automatic selection tries them: by place, a tie in the order the
    /// accounts are listed (the dispatcher breaks it on the window left, which only it knows).
    public nonisolated static func ranked(_ order: AccountOrder) -> [Provider] {
        Provider.allCases.enumerated()
            .sorted { (order[$0.element], $0.offset) < (order[$1.element], $1.offset) }
            .map(\.element)
    }

    /// The account automatic selection tries first, or nil when the first place is shared: then
    /// the dispatcher picks between them on the window left, which only it knows.
    public nonisolated static func first(_ order: AccountOrder) -> Provider? {
        let ranked = ranked(order)
        guard let first = ranked.first else { return nil }
        let sharing = ranked.dropFirst().contains { order[$0] == order[first] }
        return sharing ? nil : first
    }

    /// How many accounts share their place with another: 0 with no tie.
    public nonisolated static func tied(_ order: AccountOrder) -> Int {
        let counts = Dictionary(grouping: Provider.allCases, by: { order[$0] }).values.map(\.count)
        return counts.filter { $0 > 1 }.reduce(0, +)
    }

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
        RulesBlock(title: WorkspaceStrings.text("workspace.rules.order")) {
            ForEach(Self.ranked(order), id: \.self) { provider in
                HStack(alignment: .center, spacing: 16) {
                    AccountNameLine(name: provider.displayName, hue: AccountCardModel.hue(provider))
                    Spacer(minLength: 8)
                    placeField(provider)
                        .frame(width: FieldBox.width, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
            if let first = Self.first(order) {
                Text(verbatim: WorkspaceStrings.orderFirst(first))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let tied = Self.tied(order)
            if tied > 0 {
                Text(verbatim: WorkspaceStrings.tied(tied, locale: locale))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(Strings.string(Strings.footerKey))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func placeField(_ provider: Provider) -> some View {
        if drawsForCapture {
            FieldBox(text: Strings.place(order[provider], locale: locale))
        } else {
            Picker(provider.displayName, selection: Binding(
                get: { order[provider] },
                set: { place in
                    var changed = order
                    changed[provider] = place
                    if changed != order { onChange(changed) }
                })) {
                ForEach(Self.places, id: \.self) { place in
                    Text(Strings.place(place, locale: locale)).tag(place)
                }
            }
            .labelsHidden()
            .disabled(!enabled)
            .accessibilityLabel(Text(verbatim: provider.displayName))
        }
    }
}
