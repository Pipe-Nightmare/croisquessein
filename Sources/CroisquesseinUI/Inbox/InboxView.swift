import CroisquesseinKit
import SwiftUI

public typealias InboxActionHandler = @MainActor @Sendable (InboxAction, String) async throws -> InboxActionStatus?

private struct InboxActionHandlerKey: EnvironmentKey {
    static let defaultValue: InboxActionHandler? = nil
}

public extension EnvironmentValues {
    var inboxActionHandler: InboxActionHandler? {
        get { self[InboxActionHandlerKey.self] }
        set { self[InboxActionHandlerKey.self] = newValue }
    }
}

/// Human requests from the snapshot. A capture draws the same rows in a stack, since it has no
/// scroll position. The service supplies the live action handler in S-88. Since S-142 each request
/// appears once, ranked by the work it blocks and its age, with only the actions it offers and a
/// button to the surface that handles it; the Inbox returns to the request last opened.
public struct InboxView: View {
    private let model: InboxViewModel
    private let actionStatus: [String: InboxActionStatus]
    private let captureDraft: (kind: InboxItem.Kind, text: String)?
    @Environment(\.inboxActionHandler) private var act
    @Environment(\.navigation) private var navigation
    @Environment(\.drawsForCapture) private var drawsForCapture

    public init(snapshot: CroisquesseinSnapshot) {
        self.init(snapshot: snapshot, captureDraft: nil)
    }

    private init(snapshot: CroisquesseinSnapshot, captureDraft: (kind: InboxItem.Kind, text: String)?) {
        model = InboxViewModel(snapshot: snapshot)
        actionStatus = snapshot.inbox.actionStatus
        self.captureDraft = captureDraft
    }

    static func answerEditorCapture(_ snapshot: CroisquesseinSnapshot) -> Self {
        Self(snapshot: snapshot, captureDraft: (.deferredDecision, "Use the short retry window for the fixture."))
    }

    static func dropEditorCapture(_ snapshot: CroisquesseinSnapshot) -> Self {
        Self(snapshot: snapshot, captureDraft: (.improvementCandidate, "The picker is being replaced."))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(InboxStrings.string("inbox.title"))
                    .typeStyle(.title)
                    .accessibilityAddTraits(.isHeader)
                Text(InboxStrings.requests(model.count))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            .padding(22)
            if drawsForCapture {
                rows
            } else {
                ScrollViewReader { proxy in
                    ScrollView { rows.textSelection(.enabled) }
                        .onChange(of: focused, initial: true) { _, item in
                            if let item { proxy.scrollTo(item, anchor: .center) }
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.ground)
    }

    /// The request to show: the one selected, else the one last opened from here.
    private var focused: String? { navigation?.item ?? navigation?.request }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.entries.isEmpty {
                Label(InboxStrings.empty(), systemImage: "tray")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.entries) { entry in
                let target = model.target(entry)
                InboxRow(
                    entry: entry, needsAttention: model.needsAttention(entry), status: actionStatus[entry.id],
                    showActions: drawsForCapture || act != nil, act: act,
                    captureDraft: captureDraft?.kind == entry.kind ? captureDraft?.text : nil,
                    offered: Set(model.actions(entry)), showsChanges: model.showsChanges(entry),
                    target: target, open: (drawsForCapture || navigation != nil) ? { navigation?.open(target) } : nil,
                    question: model.question(entry),
                    showInDecisions: (drawsForCapture || navigation != nil) ? { navigation?.open(question: entry.id) } : nil)
                    .id(entry.id)
                    .overlay {
                        if focused == entry.id {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InboxRow: View {
    let entry: InboxItem
    let needsAttention: Bool
    let status: InboxActionStatus?
    let showActions: Bool
    let act: InboxActionHandler?
    let captureDraft: String?
    let offered: Set<InboxActionChoice>
    let showsChanges: Bool
    let target: InboxTarget
    /// Opens the surface that handles the request; nil where nothing can be opened.
    let open: (() -> Void)?
    /// The question a human decision asks (S-143), drawn the same in the Inbox and Decisions.
    var question: QuestionModel? = nil
    /// Opens the question in Decisions (S-143); nil where it is already there.
    var showInDecisions: (() -> Void)? = nil
    @Environment(\.drawsForCapture) private var drawsForCapture
    @State private var editing = false
    @State private var ruling = ""
    @State private var running = false
    @State private var answerStatus: InboxActionStatus?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Label(entry.kind.word(), systemImage: entry.kind.symbol)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(entry.kind.role)
                if needsAttention {
                    Label(InboxStrings.blocked(entry.blockedItems), systemImage: StatusRole.attention.symbol)
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(StatusRole.attention.role)
                }
                Spacer(minLength: 0)
                if let at = entry.at {
                    Text(at.formatted(.dateTime.day().month().hour().minute()))
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.subject)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .accessibilityAddTraits(.isHeader)
                if let title = entry.title {
                    Text(title).typeStyle(.body)
                }
                if let repository = entry.repository {
                    Text(repository)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            if entry.kind == .improvementCandidate {
                if !entry.reason.isEmpty {
                    Text(entry.reason).typeStyle(.body)
                }
                evidence(
                    InboxStrings.sightings(entry.sightingCount ?? 0), text: entry.lastOutput,
                    missing: InboxStrings.string("inbox.noOutput"))
            } else {
                Text(entry.reason.isEmpty ? InboxStrings.string("inbox.noReason") : entry.reason)
                    .typeStyle(.body)
                if let question { QuestionPanel(question: question) }
                if showsChanges {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            output.frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                            diff.frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            output
                            diff
                        }
                    }
                } else {
                    output
                }
            }
            if showActions && !offered.isEmpty && !offered.contains(.accept) && !offered.contains(.answer) {
                // The surface first, then the actions the request offers here, on one line.
                itemActions
            } else {
                openButton
            }
            if let showInDecisions, question != nil {
                Button(action: showInDecisions) {
                    Label(QuestionStrings.text("workspace.question.showInDecisions"), systemImage: "questionmark.bubble")
                }
                .buttonStyle(InboxButtonStyle())
            }
            if showActions {
                if offered.contains(.accept) {
                    candidateActions
                } else if offered.contains(.answer) {
                    decisionActions
                }
                if let message = error ?? refusal {
                    Label(message, systemImage: StatusRole.failed.symbol)
                        .typeStyle(.detail)
                        .foregroundStyle(StatusRole.failed.role)
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .accessibilityElement(children: .contain)
    }

    private var refusal: String? {
        if case .refused(let message) = status { return message }
        return nil
    }

    @ViewBuilder private var decisionActions: some View {
        switch status ?? answerStatus {
        case .answering, .filing:
            actionLabel("inbox.answer.sending", symbol: "clock")
        case .waitingForDecisionSource:
            actionLabel("inbox.answer.waiting", symbol: "clock")
        case .uncertain(let message):
            actionLabel("inbox.answer.unconfirmed", symbol: StatusRole.failed.symbol)
            Text(message)
                .typeStyle(.detail)
                .foregroundStyle(StatusRole.failed.role)
        case .refused, nil:
            if editing || captureDraft != nil {
                actionField("inbox.answer.ruling", capturedText: captureDraft)
                HStack {
                    Button(InboxStrings.string("inbox.answer.send")) { submit(.answer(ruling)) }
                        .buttonStyle(InboxButtonStyle(prominent: true))
                        .disabled(running || !QuestionModel.accepts(captureDraft ?? ruling))
                    Button(InboxStrings.string("inbox.answer.cancel")) {
                        editing = false
                        ruling = ""
                        error = nil
                    }
                    .buttonStyle(InboxButtonStyle())
                    .disabled(running)
                    if running { ProgressView().controlSize(.small) }
                }
            } else {
                answerButtons
            }
        }
    }

    /// How a question is answered (S-144): each option the source offers, the recommendation
    /// first, then a written answer. Choosing an option puts its ruling in the editor to send.
    @ViewBuilder private var answerButtons: some View {
        let choices = question?.choices ?? []
        if choices.isEmpty {
            Button(InboxStrings.string("inbox.answer")) { editing = true }
                .buttonStyle(InboxButtonStyle(prominent: true))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(choices) { option in
                    let recommended = option.id == question?.recommendation?.id
                    Button {
                        ruling = QuestionModel.ruling(choosing: option)
                        editing = true
                        error = nil
                    } label: {
                        Label(QuestionStrings.choose(option), systemImage: recommended ? "star.fill" : "circle")
                    }
                    .buttonStyle(InboxButtonStyle(prominent: recommended))
                }
                Button {
                    ruling = ""
                    editing = true
                    error = nil
                } label: {
                    Label(QuestionStrings.text("workspace.answer.write"), systemImage: "square.and.pencil")
                }
                .buttonStyle(InboxButtonStyle())
            }
        }
    }

    @ViewBuilder private var candidateActions: some View {
        switch status ?? answerStatus {
        case .filing:
            actionLabel("inbox.candidate.filing", symbol: "clock")
        case .uncertain(let message):
            actionLabel("inbox.candidate.unconfirmed", symbol: StatusRole.failed.symbol)
            Text(message)
                .typeStyle(.detail)
                .foregroundStyle(StatusRole.failed.role)
        default:
            let showsEditor = editing || captureDraft != nil
            if showsEditor { actionField("inbox.candidate.dropReason", capturedText: captureDraft) }
            HStack {
                if showsEditor {
                    Button(InboxStrings.string("inbox.drop")) { submit(.dropCandidate(ruling)) }
                        .buttonStyle(InboxButtonStyle(prominent: true))
                        .disabled((captureDraft ?? ruling).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(InboxStrings.string("inbox.answer.cancel")) {
                        editing = false
                        ruling = ""
                        error = nil
                    }
                    .buttonStyle(InboxButtonStyle())
                } else {
                    Button(InboxStrings.string("inbox.candidate.accept")) { submit(.acceptCandidate) }
                        .buttonStyle(InboxButtonStyle(prominent: true))
                    Button(InboxStrings.string("inbox.drop")) {
                        editing = true
                        error = nil
                    }
                    .buttonStyle(InboxButtonStyle())
                }
                if running { ProgressView().controlSize(.small) }
            }
            .disabled(running)
        }
    }

    private func actionField(_ key: String, capturedText: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            let title = InboxStrings.string(key)
            Text(title)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            Group {
                if let capturedText {
                    Text(capturedText)
                } else {
                    TextField(title, text: $ruling, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(2...4)
                        .disabled(running)
                }
            }
            .typeStyle(.body)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .topLeading)
            .padding(9)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    /// The button to the surface that handles the request, when it is handled elsewhere.
    @ViewBuilder private var openButton: some View {
        if let open, let label = target.surface.openLabel() {
            Button(action: open) {
                Label(label, systemImage: target.surface.symbol)
            }
            .buttonStyle(InboxButtonStyle(prominent: offered.isEmpty))
        }
    }

    private var itemActions: some View {
        HStack {
            openButton
            if offered.contains(.requeue) {
                Button(InboxStrings.string("inbox.requeue")) { submit(.requeue) }
                    .buttonStyle(InboxButtonStyle())
            }
            if offered.contains(.retier) {
                if drawsForCapture {
                    Button {} label: { tierMenuLabel }
                        .buttonStyle(InboxButtonStyle())
                } else {
                    Menu {
                        ForEach([1, 2, 3], id: \.self) { tier in
                            Button(String(tier)) { submit(.retier(tier)) }
                        }
                    } label: {
                        tierMenuLabel
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            if offered.contains(.drop) {
                Button(InboxStrings.string("inbox.drop")) { submit(.drop) }
                    .buttonStyle(InboxButtonStyle())
            }
        }
        .disabled(running)
    }

    private var tierMenuLabel: some View {
        Label(InboxStrings.string("inbox.retier"), systemImage: "chevron.down")
    }

    private func actionLabel(_ key: String, symbol: String) -> some View {
        Label(InboxStrings.string(key), systemImage: symbol)
            .typeStyle(.detail)
            .foregroundStyle(Palette.textSecondary)
    }

    private func submit(_ action: InboxAction) {
        guard let act, !running else { return }
        running = true
        error = nil
        Task {
            defer { running = false }
            do {
                answerStatus = try await act(action, entry.id)
            } catch {
                self.error = String(describing: error)
            }
        }
    }

    private var output: some View {
        evidence(InboxStrings.string("inbox.output"), text: entry.lastOutput, missing: InboxStrings.string("inbox.noOutput"))
    }

    private var diff: some View {
        evidence(InboxStrings.string("inbox.diff"), text: entry.snapshotDiff, missing: InboxStrings.string("inbox.noDiff"))
    }

    private func evidence(_ label: String, text: String?, missing: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            Text(text ?? missing)
                .typeStyle(.detail)
                .foregroundStyle(text == nil ? Palette.textSecondary : Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// SwiftUI draws the same buttons in the inbox and the headless capture.
private struct InboxButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(prominent ? Palette.ground : Palette.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(prominent ? Palette.account5 : Palette.raised, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}

/// What a human decision asks (S-143), drawn the same in the Inbox row and on Decisions: the
/// context, the recommended option with its rationale, the alternatives in the source's order and
/// the items the ruling blocks, each a link to its row. A question with no options says it takes a
/// written ruling. Choosing an option arrives with source confirmation (S-144).
struct QuestionPanel: View {
    let question: QuestionModel
    @Environment(\.navigation) private var navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let context = question.context {
                block(QuestionStrings.text("workspace.question.context")) {
                    Text(context).typeStyle(.body).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let recommendation = question.recommendation {
                VStack(alignment: .leading, spacing: 5) {
                    Label(QuestionStrings.text("workspace.question.recommended"), systemImage: "star.fill")
                        .typeStyle(.detail)
                        .fontWeight(.semibold)
                        .foregroundStyle(StatusRole.landed.role)
                    option(recommendation)
                    if let rationale = question.rationale {
                        Text(QuestionStrings.rationale(rationale))
                            .typeStyle(.detail)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StatusRole.landed.role, lineWidth: 1.5))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(QuestionStrings.recommendedSpoken(recommendation, rationale: question.rationale))
            }
            if !question.alternatives.isEmpty {
                block(QuestionStrings.text(question.recommendation == nil
                                           ? "workspace.question.options" : "workspace.question.alternatives")) {
                    ForEach(question.alternatives) { alternative in
                        option(alternative)
                            .accessibilityElement(children: .combine)
                    }
                    if question.recommendation == nil {
                        Text(QuestionStrings.text("workspace.question.noRecommendation"))
                            .typeStyle(.detail)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
            }
            if question.isFreeText {
                Label(QuestionStrings.text("workspace.question.freeText"), systemImage: "text.cursor")
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let warning = question.warning {
                Label(QuestionStrings.warning(warning), systemImage: StatusRole.attention.symbol)
                    .typeStyle(.detail)
                    .foregroundStyle(StatusRole.attention.role)
                    .fixedSize(horizontal: false, vertical: true)
            }
            block(QuestionStrings.blocked(question.blockedCount)) {
                ForEach(question.blockedItems, id: \.self) { item in
                    Button {
                        navigation?.reveal(item, in: question.project)
                    } label: {
                        Label(item, systemImage: "arrow.right.circle")
                            .typeStyle(.detail)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityLabel(QuestionStrings.openItem(item))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func block<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func option(_ option: OwedDecision.Option) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(option.title).typeStyle(.body).fontWeight(.semibold)
            if let detail = option.detail {
                Text(detail)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Decisions (S-143): the questions the Inbox holds, and no routing choices, grouped by project.
/// Choosing one shows the same record the Inbox draws, with its options, its blocked items and the
/// written answer; with nothing chosen it returns to the question last opened from the Inbox. Since
/// S-144 an Answered list keeps each ruling its project confirmed, with the work it resumes.
public struct DecisionsView: View {
    private let model: DecisionsViewModel
    private let inbox: InboxViewModel
    private let actionStatus: [String: InboxActionStatus]
    private let captureDraft: String?
    @State private var answeredChosen = false
    @Environment(\.inboxActionHandler) private var act
    @Environment(\.navigation) private var navigation
    @Environment(\.drawsForCapture) private var drawsForCapture

    public init(snapshot: CroisquesseinSnapshot) {
        self.init(snapshot: snapshot, captureDraft: nil)
    }

    /// Decisions with `captureDraft` in the open question's editor, on the Answered list when
    /// `answered`: states a capture draws without a person typing or tapping.
    init(snapshot: CroisquesseinSnapshot, captureDraft: String?, answered: Bool = false) {
        model = DecisionsViewModel(snapshot: snapshot)
        inbox = InboxViewModel(snapshot: snapshot)
        actionStatus = snapshot.inbox.actionStatus
        self.captureDraft = captureDraft
        _answeredChosen = State(initialValue: answered)
    }

    /// The question shown: the one chosen, else the one last opened.
    private var selected: QuestionModel? {
        model.selected(item: navigation?.item, request: navigation?.request)
    }

    /// Whether the answered list shows: chosen here, or an answer is open.
    private var showsAnswered: Bool {
        model.showsAnswered(item: navigation?.item) || answeredChosen
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(QuestionStrings.text("workspace.decisions.title"))
                    .typeStyle(.title)
                    .accessibilityAddTraits(.isHeader)
                Text(QuestionStrings.open(model.count))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                Text(QuestionStrings.answeredCount(model.answered.count))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            tabs
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            if showsAnswered {
                answeredPage
            } else if model.questions.isEmpty {
                Label(QuestionStrings.text("workspace.decisions.empty"), systemImage: "checkmark.bubble")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 22)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    scrolling(list).frame(width: 300)
                    scrolling(detail).frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.ground)
    }

    /// Open and Answered, each a button that says which is showing in words and by its trait.
    private var tabs: some View {
        HStack(spacing: 8) {
            tab("workspace.decisions.tab.open", symbol: "questionmark.bubble", chosen: !showsAnswered) {
                answeredChosen = false
                if model.showsAnswered(item: navigation?.item) { navigation?.show(Navigation.questions) }
            }
            tab("workspace.decisions.tab.answered", symbol: "checkmark.bubble", chosen: showsAnswered) {
                answeredChosen = true
            }
        }
    }

    private func tab(_ key: String, symbol: String, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(QuestionStrings.text(key), systemImage: symbol)
        }
        .buttonStyle(InboxButtonStyle(prominent: chosen))
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    @ViewBuilder private func scrolling(_ content: some View) -> some View {
        if drawsForCapture { content } else { ScrollView { content } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.projects, id: \.project) { group in
                projectHeader(group.project)
                ForEach(group.questions) { question in
                    Button {
                        navigation?.open(question: question.id)
                    } label: {
                        QuestionListRow(question: question, selected: question.id == selected?.id)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func projectHeader(_ project: String) -> some View {
        Text(verbatim: project)
            .typeStyle(.detail)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textSecondary)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var detail: some View {
        if let question = selected {
            let entry = question.entry
            InboxRow(
                entry: entry, needsAttention: inbox.needsAttention(entry), status: actionStatus[entry.id],
                showActions: drawsForCapture || act != nil, act: act, captureDraft: captureDraft,
                offered: Set(inbox.actions(entry)), showsChanges: inbox.showsChanges(entry),
                target: inbox.target(entry), open: nil, question: question)
                .id(entry.id)
        } else {
            Label(QuestionStrings.text("workspace.decisions.choose"), systemImage: "hand.point.left")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Answered (S-144)

    @ViewBuilder private var answeredPage: some View {
        if model.answered.isEmpty {
            Label(QuestionStrings.text("workspace.decisions.answered.empty"), systemImage: "checkmark.bubble")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 22)
        } else {
            HStack(alignment: .top, spacing: 16) {
                scrolling(answeredList).frame(width: 300)
                scrolling(answeredDetail).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
    }

    private var openAnswer: AnsweredQuestion? { model.answer(navigation?.item) }

    private var answeredList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.answeredProjects, id: \.project) { group in
                projectHeader(group.project)
                ForEach(group.answers) { answer in
                    Button {
                        navigation?.show(Navigation.questions, item: answer.id)
                    } label: {
                        AnsweredListRow(answer: answer, selected: answer.id == openAnswer?.id)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var answeredDetail: some View {
        if let answer = openAnswer {
            AnsweredPanel(answer: answer)
        } else {
            Label(QuestionStrings.text("workspace.decisions.answered.choose"), systemImage: "hand.point.left")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One confirmed answer in Decisions' Answered list (S-144): the decision, its ruling and when its
/// project confirmed it.
private struct AnsweredListRow: View {
    let answer: AnsweredQuestion
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: answer.decision).typeStyle(.body).fontWeight(.semibold)
                Text(verbatim: answer.entry.title ?? answer.entry.reason)
                    .typeStyle(.body)
                    .lineLimit(2)
            }
            Label {
                Text(verbatim: answer.ruling).lineLimit(2)
            } icon: {
                Image(systemName: StatusRole.landed.symbol)
            }
            .typeStyle(.detail)
            .foregroundStyle(StatusRole.landed.role)
            Text(QuestionStrings.confirmed(answer))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Palette.raised : Palette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(QuestionStrings.answeredSpoken(answer))
        .accessibilityValue(QuestionStrings.confirmed(answer))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
    }
}

/// A confirmed answer, reopened after its request has gone (S-144): the question as it was asked,
/// the ruling sent and the option it chose, when its project confirmed it, and the work that
/// resumes, each item a link to its row.
struct AnsweredPanel: View {
    let answer: AnsweredQuestion
    @Environment(\.navigation) private var navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: answer.decision)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .accessibilityAddTraits(.isHeader)
                if let title = answer.entry.title ?? answer.question?.title {
                    Text(verbatim: title).typeStyle(.body)
                }
                Text(verbatim: answer.project)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
            }
            Label(QuestionStrings.confirmed(answer), systemImage: StatusRole.landed.symbol)
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(StatusRole.landed.role)
            if let context = answer.question?.context {
                block(QuestionStrings.text("workspace.question.context")) {
                    Text(verbatim: context).typeStyle(.body).fixedSize(horizontal: false, vertical: true)
                }
            }
            block(QuestionStrings.text("workspace.answered.ruling")) {
                Text(verbatim: answer.ruling)
                    .typeStyle(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if let chosen = answer.chosen {
                    Label(QuestionStrings.chose(chosen, recommended: answer.choseRecommendation),
                          systemImage: answer.choseRecommendation ? "star.fill" : "checkmark.circle")
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                } else {
                    Label(QuestionStrings.text("workspace.answered.written"), systemImage: "text.cursor")
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
            block(QuestionStrings.resumes(answer.resumes.count)) {
                ForEach(answer.resumes, id: \.self) { item in
                    Button {
                        navigation?.reveal(item, in: answer.project)
                    } label: {
                        Label(item, systemImage: "arrow.right.circle")
                            .typeStyle(.detail)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityLabel(QuestionStrings.openItem(item))
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .accessibilityElement(children: .contain)
    }

    private func block<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// One question in Decisions' list: its id and title, what is recommended or how many options
/// there are, and the work it blocks.
private struct QuestionListRow: View {
    let question: QuestionModel
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: question.entry.subject).typeStyle(.body).fontWeight(.semibold)
                Text(verbatim: question.entry.title ?? question.entry.reason)
                    .typeStyle(.body)
                    .lineLimit(2)
            }
            Text(summary)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            Text(QuestionStrings.blocked(question.blockedCount))
                .typeStyle(.detail)
                .foregroundStyle(question.blockedCount > 0 ? StatusRole.attention.role : Palette.textSecondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Palette.raised : Palette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var summary: String {
        if let recommendation = question.recommendation {
            QuestionStrings.recommendedSpoken(recommendation, rationale: nil)
        } else {
            QuestionStrings.options(question.options.count)
        }
    }
}
