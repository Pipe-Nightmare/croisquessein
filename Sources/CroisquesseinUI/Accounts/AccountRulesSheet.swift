import CroisquesseinKit
import SwiftUI

/// What the rules sheet edits for one account: S-28's reserve and weekly pacing, S-29's capacity
/// guesses and S-24's session limits. It starts from the card, so from the stored values Settings →
/// Account rules edits too, and stores nothing until it is saved.
public struct AccountRulesDraft: Equatable, Sendable {
    public let provider: Provider
    public private(set) var rule: AccountRule
    public private(set) var limits: SessionLimits

    public init(provider: Provider, rule: AccountRule, limits: SessionLimits) {
        self.provider = provider
        self.rule = rule
        self.limits = limits
    }

    public init(_ card: AccountCardModel) {
        self.init(provider: card.provider, rule: card.rule, limits: card.limits)
    }

    /// The reserve, held to 0–100%.
    public var reservePercent: Int {
        get { rule.reservePercent }
        set { rule.reservePercent = min(max(newValue, 0), 100) }
    }

    public var weeklyPacing: Bool {
        get { rule.weeklyPacing }
        set { rule.weeklyPacing = newValue }
    }

    /// A window's capacity guess; nil, 0 or less clears it.
    public func capacityGuess(_ window: UsageWindowKind) -> Int? {
        rule.capacityGuess(window)
    }

    public mutating func setCapacityGuess(_ tokens: Int?, for window: UsageWindowKind) {
        rule.setCapacityGuess(tokens, for: window)
    }

    /// The wall-clock maximum in minutes; nil, 0 or less clears it, so it reads "not set".
    public var maxMinutes: Double? {
        get { limits.maxMinutes }
        set { limits.maxMinutes = newValue.flatMap { $0 > 0 && $0.isFinite ? $0 : nil } }
    }

    /// The turn maximum; nil, 0 or less clears it.
    public var maxTurns: Int? {
        get { limits.maxTurns }
        set { limits.maxTurns = newValue.flatMap { $0 > 0 ? $0 : nil } }
    }

    /// The child-agent maximum; nil or less than 0 clears it. 0 is a limit: no child agents.
    public var maxChildAgents: Int? {
        get { limits.maxChildAgents }
        set { limits.maxChildAgents = newValue.flatMap { $0 >= 0 ? $0 : nil } }
    }

    /// Stores the draft through `actions`: from the next eligibility decision on, it applies.
    public func save(with actions: any AccountActions) async {
        await actions.setRules(rule, limits: limits, for: provider)
    }
}

/// The account card's rules sheet (S-57): a panel on `surface` with the account's dot and name,
/// one row per rule, a note that changes apply from the next eligibility decision, and Cancel and
/// Save. In the window each row is a control; a capture, which draws AppKit controls blank, draws
/// each value in a field-shaped box instead, and an unset limit reads "not set".
struct AccountRulesSheet: View {
    let card: AccountCardModel
    let onCancel: () -> Void
    let onSave: (AccountRulesDraft) -> Void

    @State private var draft: AccountRulesDraft
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.locale) private var locale

    static let width: CGFloat = 480

    init(card: AccountCardModel, onCancel: @escaping () -> Void, onSave: @escaping (AccountRulesDraft) -> Void) {
        self.card = card
        self.onCancel = onCancel
        self.onSave = onSave
        _draft = State(initialValue: AccountRulesDraft(card))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Circle().fill(card.hue).frame(width: 14, height: 14)
                Text(AccountsStrings.sheetTitle(card.provider))
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 12) {
                row("accounts.rules.reserve", help: "accounts.sheet.reserveHelp") { reserveField }
                row("accounts.sheet.pacing") { pacingField }
                ForEach(UsageWindowKind.allCases, id: \.self) { window in
                    row(window == .fiveHour ? "accounts.sheet.fiveHourGuess" : "accounts.sheet.weeklyGuess") {
                        guessField(window)
                    }
                }
                row("accounts.sheet.maxMinutes", help: "accounts.sheet.maxMinutesHelp") {
                    numberField(value: $draft.maxMinutes, shown: draft.maxMinutes.map { Int($0.rounded()) })
                }
                row("accounts.sheet.maxTurns") { numberField(value: $draft.maxTurns, shown: draft.maxTurns) }
                row("accounts.sheet.childAgents") {
                    numberField(value: $draft.maxChildAgents, shown: draft.maxChildAgents)
                }
            }
            Text(AccountsStrings.string("accounts.sheet.footer"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(AccountsStrings.string("accounts.sheet.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(AccountsStrings.string("accounts.sheet.save")) { onSave(draft) }
                    .keyboardShortcut(.defaultAction)
            }
            .buttonStyle(AccountButtonStyle())
        }
        .padding(Surfaces.padding + 4)
        .frame(width: Self.width, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .accessibilityIdentifier("\(card.anchor.name).rules")
    }

    /// A rule's name on the left, its field on the right, and an optional help line under the name.
    private func row(_ key: String, help: String? = nil, @ViewBuilder field: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AccountsStrings.string(key))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let help {
                    Text(AccountsStrings.string(help))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            field()
                .frame(width: FieldBox.width, alignment: .trailing)
        }
    }

    @ViewBuilder private var reserveField: some View {
        let text = AccountsStrings.percent(Double(draft.reservePercent), locale: locale)
        if drawsForCapture {
            FieldBox(text: text)
        } else {
            Stepper(value: $draft.reservePercent, in: 0...100) { Text(verbatim: text).monospacedDigit() }
        }
    }

    @ViewBuilder private var pacingField: some View {
        if drawsForCapture {
            FieldBox(text: AccountsStrings.string(draft.weeklyPacing ? "accounts.sheet.on" : "accounts.sheet.off"))
        } else {
            Toggle("", isOn: $draft.weeklyPacing).labelsHidden()
        }
    }

    private func guessField(_ window: UsageWindowKind) -> some View {
        numberField(
            value: Binding(get: { draft.capacityGuess(window) }, set: { draft.setCapacityGuess($0, for: window) }),
            shown: draft.capacityGuess(window))
    }

    /// A number, or the "not set" prompt when there is none.
    @ViewBuilder
    private func numberField(value: Binding<Int?>, shown: Int?) -> some View {
        if drawsForCapture {
            FieldBox(text: shown.map { $0.formatted(.number.locale(locale)) })
        } else {
            TextField("", value: value, format: .number,
                      prompt: Text(AccountsStrings.notSet()))
                .multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder
    private func numberField(value: Binding<Double?>, shown: Int?) -> some View {
        if drawsForCapture {
            FieldBox(text: shown.map { $0.formatted(.number.locale(locale)) })
        } else {
            TextField("", value: value, format: .number.precision(.fractionLength(0)),
                      prompt: Text(AccountsStrings.notSet()))
                .multilineTextAlignment(.trailing)
        }
    }
}

/// A field's value as a capture draws it: right-aligned on `raised`, or "not set" in the secondary
/// text role when there is none.
private struct FieldBox: View {
    let text: String?

    static let width: CGFloat = 150

    var body: some View {
        Text(text ?? AccountsStrings.notSet())
            .typeStyle(.body)
            .monospacedDigit()
            .foregroundStyle(text == nil ? Palette.textSecondary : Palette.textPrimary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// A calm capsule on `raised`, drawn by SwiftUI so a capture draws it too: the card's buttons and
/// the sheet's.
struct AccountButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Palette.raised, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}
