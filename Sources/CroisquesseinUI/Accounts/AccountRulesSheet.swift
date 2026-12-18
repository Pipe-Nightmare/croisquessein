import CroisquesseinKit
import SwiftUI

/// What the rules sheet edits for one account: S-28's reserve and weekly pacing, S-29's capacity
/// guesses and S-24's session limits. It starts from the card, so from the stored values, and
/// stores nothing until it is saved. Since S-153 it is the one editor of these rules: the card's
/// Set rules and Accounts → Rules' Edit rules both open it.
public struct AccountRulesDraft: Equatable, Sendable {
    /// S-153: why a typed edit was not taken. The previous value stays.
    public enum Refusal: Equatable, Sendable {
        /// The reserve as typed is not a whole percentage from 0 to 100.
        case reserve(typed: String)
    }

    public let provider: Provider
    public private(set) var rule: AccountRule
    public private(set) var limits: SessionLimits
    /// S-153: the last typed edit refused, with what was typed; nil once a valid value is taken.
    public private(set) var refusal: Refusal?

    public init(provider: Provider, rule: AccountRule, limits: SessionLimits) {
        self.provider = provider
        self.rule = rule
        self.limits = limits
    }

    public init(_ card: AccountCardModel) {
        self.init(provider: card.provider, rule: card.rule, limits: card.limits)
    }

    /// The reserve, held to 0–100%. Setting it clears a refused typed reserve.
    public var reservePercent: Int {
        get { rule.reservePercent }
        set {
            rule.reservePercent = min(max(newValue, 0), 100)
            refusal = nil
        }
    }

    /// S-153: takes the reserve as typed. A whole percentage from 0 to 100, with or without its
    /// percent sign, replaces it; anything else is refused, saying why, and the previous reserve
    /// stays. Any script's digits are read, so "８０" and "80 %" are taken.
    @discardableResult
    public mutating func enterReserve(_ text: String) -> Refusal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "%％").union(.whitespaces))
        if let value = Self.wholeNumber(trimmed), (0...100).contains(value) {
            reservePercent = value
            return nil
        }
        refusal = .reserve(typed: text)
        return refusal
    }

    /// Whether the draft may be saved: nothing typed was refused.
    public var canSave: Bool { refusal == nil }

    /// A whole number in any script's decimal digits ("80", "８０", "٨٠"), or nil.
    static func wholeNumber(_ text: String) -> Int? {
        guard !text.isEmpty else { return nil }
        var digits = ""
        for scalar in text.unicodeScalars {
            guard scalar.properties.numericType == .decimal, let value = scalar.properties.numericValue else {
                return nil
            }
            digits.append(String(Int(value)))
        }
        return digits.count <= 4 ? Int(digits) : nil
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

    /// Stores the draft through `actions`: from the next eligibility decision on, it applies. A
    /// draft holding a refused edit stores nothing.
    public func save(with actions: any AccountActions) async {
        guard canSave else { return }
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
    /// S-153: the reserve as typed, taken on Return or Save.
    @State private var reserveText: String
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.locale) private var locale

    static let width: CGFloat = 480

    /// `draft` is the card's by default; a capture passes one with an edit in it.
    init(
        card: AccountCardModel, draft: AccountRulesDraft? = nil, onCancel: @escaping () -> Void,
        onSave: @escaping (AccountRulesDraft) -> Void
    ) {
        self.card = card
        self.onCancel = onCancel
        self.onSave = onSave
        let draft = draft ?? AccountRulesDraft(card)
        _draft = State(initialValue: draft)
        let typed: String? = if case .reserve(let typed)? = draft.refusal { typed } else { nil }
        _reserveText = State(initialValue: typed ?? String(draft.reservePercent))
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
                if let refusal = draft.refusal {
                    RefusalLine(text: WorkspaceStrings.refusal(refusal, kept: draft.reservePercent, locale: locale))
                }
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
                Button(AccountsStrings.string("accounts.sheet.save")) {
                    // A typed reserve is taken first; a refused one keeps the sheet open, saying why.
                    if !drawsForCapture { draft.enterReserve(reserveText) }
                    if draft.canSave { onSave(draft) }
                }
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

    /// S-153: the reserve as a typed percentage beside a stepper. The stepper's value replaces
    /// whatever was typed; a typed value is taken on Return.
    @ViewBuilder private var reserveField: some View {
        if drawsForCapture {
            FieldBox(text: draft.refusal == nil
                     ? AccountsStrings.percent(Double(draft.reservePercent), locale: locale) : reserveText,
                     refused: draft.refusal != nil)
        } else {
            HStack(spacing: 6) {
                TextField("", text: $reserveText)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .onSubmit { draft.enterReserve(reserveText) }
                    .accessibilityLabel(Text(AccountsStrings.string("accounts.rules.reserve")))
                Text(verbatim: "%").foregroundStyle(Palette.textSecondary)
                Stepper("", value: Binding(
                    get: { draft.reservePercent },
                    set: { draft.reservePercent = $0; reserveText = String($0) }), in: 0...100)
                    .labelsHidden()
            }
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
/// text role when there is none. A refused value (S-153) is ringed in the failed role.
struct FieldBox: View {
    let text: String?
    var refused = false
    var alignment: Alignment = .trailing

    static let width: CGFloat = 150

    var body: some View {
        Text(text ?? AccountsStrings.notSet())
            .typeStyle(.body)
            .monospacedDigit()
            .foregroundStyle(text == nil ? Palette.textSecondary : Palette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: alignment)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                if refused {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(StatusRole.failed.role, lineWidth: 2)
                }
            }
    }
}

/// S-153: why an edit was refused, with the failed role's symbol and the words, never colour alone.
struct RefusalLine: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: StatusRole.failed.symbol)
                .foregroundStyle(StatusRole.failed.role)
        }
        .typeStyle(.body)
        .foregroundStyle(Palette.textPrimary)
        .accessibilityElement(children: .combine)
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
