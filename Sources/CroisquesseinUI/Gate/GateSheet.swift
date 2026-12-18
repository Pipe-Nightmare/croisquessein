import CroisquesseinKit
import SwiftUI

/// The plan shown before an attended run can dispatch its first item.
public struct GateSheet: View {
    let gate: RunGate
    let answer: (RunCheckpoint.Answer) -> Void
    let capture: Bool
    var review: GateReview?
    var answered = false

    public init(gate: RunGate, onAnswer: @escaping (RunCheckpoint.Answer) -> Void) {
        self.init(gate: gate, capture: false, onAnswer: onAnswer)
    }

    /// The same review drawn in Sessions (S-148): full width, unscrolled, its answers named by
    /// the review's number and off once one is sent.
    init(review: GateReview, gate: RunGate, answered: Bool, onAnswer: @escaping (RunCheckpoint.Answer) -> Void) {
        self.init(gate: gate, capture: true, onAnswer: onAnswer)
        self.review = review
        self.answered = answered
    }

    private init(gate: RunGate, capture: Bool, onAnswer: @escaping (RunCheckpoint.Answer) -> Void) {
        self.gate = gate
        self.capture = capture
        self.answer = onAnswer
    }

    public var body: some View {
        CheckpointSheet(
            title: GateStrings.text("gate.title"),
            detail: [GateStrings.bound(gate.bound), GateReviewStrings.plan(gate.plan.count)].joined(separator: " · "),
            symbol: "list.bullet.clipboard", capture: capture, review: review, answered: answered, answer: answer
        ) {
            CheckpointSection(title: GateStrings.text("section.decisions"), rows: gate.decisions.map(GateRow.init))
            CheckpointSection(title: GateStrings.text("section.maintainer"), rows: gate.maintainerRows)
            CheckpointSection(title: GateStrings.text("section.plan"), rows: gate.plan, ordered: true)
        }
    }

    static func capture(_ snapshot: CroisquesseinSnapshot) -> some View {
        ZStack {
            Rectangle().fill(Palette.ground).ignoresSafeArea()
            if case let .gate(gate)? = snapshot.runCheckpoint?.content {
                GateSheet(gate: gate, capture: true, onAnswer: { _ in })
                    .padding(24)
            }
        }
    }
}

struct CheckpointSheet<Content: View>: View {
    let title: String
    let detail: String
    let symbol: String
    let capture: Bool
    var allowsReplan = false
    /// Set when drawn in Sessions rather than as a sheet (S-148).
    var review: GateReview? = nil
    var answered = false
    let answer: (RunCheckpoint.Answer) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(Palette.account5)
                    .frame(width: 44, height: 44)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).typeStyle(.title).accessibilityAddTraits(.isHeader)
                    Text(detail).typeStyle(.body).foregroundStyle(Palette.textSecondary)
                }
            }
            Divider()
            if capture {
                sections
            } else {
                ScrollView { sections }
                    .frame(maxHeight: 440)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            if answered {
                Label(GateReviewStrings.text("workspace.runGate.answered"), systemImage: "paperplane")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            HStack(spacing: 10) {
                Button(GateStrings.text("action.stop"), role: .cancel) { answer(.stop) }
                    .buttonStyle(CheckpointButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(spoken(.stop))
                Spacer()
                if allowsReplan {
                    Button(GateStrings.text("action.replan")) { answer(.replan) }
                        .buttonStyle(CheckpointButtonStyle())
                        .accessibilityLabel(spoken(.replan))
                }
                Button(GateStrings.text("action.continue")) { answer(.proceed) }
                    .buttonStyle(CheckpointButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel(spoken(.proceed))
            }
            .disabled(answered)
        }
        .foregroundStyle(Palette.textPrimary)
        .frame(maxWidth: review == nil ? 580 : .infinity, alignment: .leading)
        .surface(.surface, padding: 24)
        .overlay {
            RoundedRectangle(cornerRadius: Surfaces.cornerRadius)
                .strokeBorder(Palette.raised, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func spoken(_ answer: RunCheckpoint.Answer) -> Text {
        guard let review else {
            switch answer {
            case .proceed: return Text(GateStrings.text("action.continue"))
            case .replan: return Text(GateStrings.text("action.replan"))
            case .stop: return Text(GateStrings.text("action.stop"))
            }
        }
        return Text(GateReviewStrings.spoken(answer, number: review.number))
    }
}

/// SwiftUI draws the same control in the sheet and in the headless capture.
private struct CheckpointButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(prominent ? Palette.ground : Palette.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(prominent ? Palette.account5 : Palette.raised, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}

struct CheckpointSection: View {
    let title: String
    let rows: [GateRow]
    var ordered = false
    /// Each row opens its result in Projects (S-148): the milestone's acceptance links.
    var opensResults = false
    @Environment(\.navigation) private var navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .typeStyle(.body).fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
            if rows.isEmpty {
                Text(GateStrings.text("section.none"))
                    .typeStyle(.body).foregroundStyle(Palette.textSecondary)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if ordered {
                        Text((index + 1).formatted() + ".")
                            .typeStyle(.detail).foregroundStyle(Palette.textSecondary)
                    }
                    Text(row.id)
                        .typeStyle(.detail).foregroundStyle(Palette.textSecondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.title).typeStyle(.body)
                        if let action = row.nextAction {
                            Text(action).typeStyle(.body).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                    if !row.repository.isEmpty {
                        Text(row.repository).typeStyle(.detail).foregroundStyle(Palette.textSecondary)
                    }
                    if opensResults {
                        Button {
                            navigation?.reveal(row.id, in: row.repository.isEmpty ? nil : row.repository)
                        } label: {
                            Label(GateReviewStrings.text("workspace.runGate.openResult"), systemImage: "doc.text.magnifyingglass")
                        }
                        .buttonStyle(CheckpointButtonStyle())
                        .disabled(navigation == nil)
                    }
                }
                .accessibilityElement(children: .combine)
                .surface(.raised, padding: 8)
            }
        }
    }
}

extension GateRow {
    fileprivate init(_ decision: OwedDecision) {
        self.init(id: decision.id, title: decision.title, repository: decision.repository)
    }

    static func owed(_ decisions: [OwedDecision]) -> [GateRow] { decisions.map(GateRow.init) }
}

enum GateStrings {
    static func text(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: "Gate")
    }

    static func bound(_ bound: RunBound) -> String {
        switch bound {
        case .items(let count):
            String(format: text("gate.bound.items"), count.formatted())
        case .until(let date):
            String(format: text("gate.bound.until"), date.formatted(date: .abbreviated, time: .shortened))
        }
    }
}

/// The words of a run review drawn in Sessions (S-148), from the Workspace table.
public enum GateReviewStrings {
    public static let keys = [
        "workspace.runGate.title", "workspace.runGate.number", "workspace.runGate.waiting.gate",
        "workspace.runGate.waiting.milestone", "workspace.runGate.answered", "workspace.runGate.plan",
        "workspace.runGate.since", "workspace.runGate.awaiting", "workspace.runGate.openResult",
        "workspace.runGate.logged", "workspace.runGate.unattended", "workspace.runGate.answer.continue",
        "workspace.runGate.answer.replan", "workspace.runGate.answer.stop",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    static func format(_ key: String, bundle: Bundle?, locale: Locale, _ arguments: any CVarArg...) -> String {
        String(format: text(key, bundle: bundle), locale: locale, arguments: arguments)
    }

    /// "Review 2".
    public static func number(_ number: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.runGate.number", bundle: bundle, locale: locale, number.formatted(.number.locale(locale)))
    }

    public static func waiting(_ review: GateReview, bundle: Bundle? = nil) -> String {
        text(review.beforeFirstItem ? "workspace.runGate.waiting.gate" : "workspace.runGate.waiting.milestone", bundle: bundle)
    }

    public static func plan(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.runGate.plan", bundle: bundle, locale: locale, count)
    }

    public static func since(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.runGate.since", bundle: bundle, locale: locale, count)
    }

    public static func awaiting(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.runGate.awaiting", bundle: bundle, locale: locale, count)
    }

    /// What VoiceOver reads for an answer: the answer and the review it settles.
    public static func spoken(
        _ answer: RunCheckpoint.Answer, number: Int, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        let key = switch answer {
        case .proceed: "workspace.runGate.answer.continue"
        case .replan: "workspace.runGate.answer.replan"
        case .stop: "workspace.runGate.answer.stop"
        }
        return format(key, bundle: bundle, locale: locale, number.formatted(.number.locale(locale)))
    }
}

/// The reviews this window has answered (S-148). The Inbox and Sessions show the same review, so
/// whichever route answers it first claims it and the other's answer is never sent.
public struct GateReviewAnswers: Equatable, Sendable {
    public private(set) var sent: Set<String> = []

    public init() {}

    /// True, and the review is remembered, if nothing has answered it yet.
    public mutating func claim(_ review: GateReview) -> Bool {
        sent.insert(review.id).inserted
    }

    /// Forgets a claim whose answer the service refused for a reason other than the review being
    /// settled, so it can be tried again.
    public mutating func release(_ review: GateReview) {
        sent.remove(review.id)
    }

    public func answered(_ review: GateReview) -> Bool { sent.contains(review.id) }
}

/// Answers a run review from the window's model; nil where nothing can answer (S-148).
public struct GateReviewAnswering: Sendable {
    public let answered: @MainActor @Sendable (GateReview) -> Bool
    public let answer: @MainActor @Sendable (GateReview, RunCheckpoint.Answer) -> Void

    public init(
        answered: @escaping @MainActor @Sendable (GateReview) -> Bool,
        answer: @escaping @MainActor @Sendable (GateReview, RunCheckpoint.Answer) -> Void
    ) {
        self.answered = answered
        self.answer = answer
    }
}

private struct GateReviewAnsweringKey: EnvironmentKey {
    static let defaultValue: GateReviewAnswering? = nil
}

extension EnvironmentValues {
    public var gateReviewAnswering: GateReviewAnswering? {
        get { self[GateReviewAnsweringKey.self] }
        set { self[GateReviewAnsweringKey.self] = newValue }
    }
}
