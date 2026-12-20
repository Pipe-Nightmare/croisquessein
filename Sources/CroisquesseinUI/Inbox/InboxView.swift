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
    private let inbox: InboxState
    private let captureDraft: (kind: InboxItem.Kind, text: String)?
    @Environment(\.inboxActionHandler) private var act
    @Environment(\.navigation) private var navigation
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.captureInbox) private var capture
    /// Open evidence where no window's navigation keeps it (S-181).
    @State private var expandedHere: Set<String> = []
    /// The stored attempts, which name a request's result once the request has gone (S-196).
    private let results: ResultHistory?
    /// Where keyboard focus lands after Back from a result: the request's result button, or the
    /// notice saying it has gone (S-196).
    @FocusState private var returnFocus: String?

    public init(snapshot: CroisquesseinSnapshot) {
        self.init(snapshot: snapshot, captureDraft: nil)
    }

    private init(snapshot: CroisquesseinSnapshot, captureDraft: (kind: InboxItem.Kind, text: String)?) {
        model = InboxViewModel(snapshot: snapshot)
        actionStatus = snapshot.inbox.actionStatus
        inbox = snapshot.inbox
        results = snapshot.results
        self.captureDraft = captureDraft
    }

    static func answerEditorCapture(_ snapshot: CroisquesseinSnapshot) -> Self {
        Self(snapshot: snapshot, captureDraft: (.deferredDecision, "Use the short retry window for the fixture."))
    }

    static func dropEditorCapture(_ snapshot: CroisquesseinSnapshot) -> Self {
        Self(snapshot: snapshot, captureDraft: (.improvementCandidate, "The picker is being replaced."))
    }

    /// The Inbox with a built result's return reason drawn in its field (S-146).
    static func returnEditorCapture(_ snapshot: CroisquesseinSnapshot, reason: String) -> Self {
        Self(snapshot: snapshot, captureDraft: (.built, reason))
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
            .padding(PageLayout.margin)
            if let returned, case .gone(let back) = returned {
                // S-196: the request this Back returned to has left; say so, select nothing else.
                InboxReturnNotice(back: back, result: back.execution.flatMap { results?.result(execution: $0) },
                                  focus: drawsForCapture ? nil : $returnFocus) {
                    if let execution = back.execution {
                        navigation?.open(savedResult: execution, request: back.request, project: back.project)
                    }
                } dismiss: {
                    navigation?.dismissInboxReturn()
                }
                .padding(.horizontal, PageLayout.margin)
                .padding(.bottom, 10)
            }
            if model.entries.isEmpty && model.filed.isEmpty {
                // S-181: nothing owed is said once, in the middle of the page.
                emptyState
            } else if drawsForCapture {
                // S-186: taller than the window, keep the top in view and cut the rest, as a scroll
                // would, so the title stays where every other destination draws it.
                rows.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollViewReader { proxy in
                    ScrollView { rows.textSelection(.enabled) }
                        .onChange(of: focused, initial: true) { _, item in
                            if let item { proxy.scrollTo(item, anchor: .center) }
                        }
                }
            }
        }
        // S-196: back from a result, keyboard focus is where the person left from.
        .onAppear { if let returned { DispatchQueue.main.async { returnFocus = returned.focus } } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.ground)
    }

    /// The request to show: the one selected, else the one last opened from here.
    private var focused: String? { navigation?.item ?? navigation?.request }

    /// The request a result's Back has just returned to, present or gone (S-196).
    private var returned: InboxViewModel.Returned? { model.returned(navigation?.inboxReturn) }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            Text(InboxStrings.empty())
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .probedFrame("inbox.empty")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Whether `entry`'s long output and diff are open: as the window left them, or as a capture draws.
    private func isExpanded(_ entry: InboxItem) -> Bool {
        if drawsForCapture { return capture.expanded.contains(entry.id) }
        return navigation?.inboxExpanded.contains(entry.id) ?? expandedHere.contains(entry.id)
    }

    private func toggleEvidence(_ entry: InboxItem) {
        if let navigation {
            navigation.toggleEvidence(entry.id)
        } else if expandedHere.remove(entry.id) == nil {
            expandedHere.insert(entry.id)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.entries.isEmpty {
                // Filed work is still listed below, so the line stays at the top.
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
                    showInDecisions: (drawsForCapture || navigation != nil) ? { navigation?.open(question: entry.id) } : nil,
                    discussion: inbox.discussion(entry.id), review: model.review(entry),
                    retierChoices: model.retierChoices(entry),
                    recovery: model.recovery(entry), collapses: model.collapsesEvidence(entry),
                    evidenceLines: model.evidenceLines(entry), expanded: isExpanded(entry),
                    toggleEvidence: drawsForCapture ? {} : { toggleEvidence(entry) },
                    age: model.age(entry),
                    openResult: (drawsForCapture || navigation != nil) ? { result in
                        navigation?.open(savedResult: result.execution, request: entry.id,
                                         project: result.repository ?? entry.repository)
                    } : nil,
                    questionAttempt: model.questionAttempt(entry),
                    captureDropping: capture.dropping == entry.id,
                    resultFocus: drawsForCapture ? nil : $returnFocus)
                    .id(entry.id)
                    .probedFrame("inbox.row.\(entry.id)")
                    .overlay {
                        if focused == entry.id {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                                .probedFrame("inbox.ring.\(entry.id)")
                        }
                    }
            }
            if !model.filed.isEmpty {
                FiledWorkList(
                    filed: model.filed,
                    open: (drawsForCapture || navigation != nil) ? { navigation?.reveal($0.item, in: $0.project) } : nil)
            }
        }
        .padding(.horizontal, PageLayout.margin)
        .padding(.bottom, PageLayout.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The improvements filed from the Inbox (S-146), the most recent first, each opening its row in
/// Projects. Filing removes the candidate; this is where its work is followed.
struct FiledWorkList: View {
    let filed: [FiledWork]
    let open: ((FiledWork) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ReviewStrings.filed(filed.count))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
            ForEach(filed) { work in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: [work.row, work.title].compactMap(\.self).joined(separator: " · "))
                                .typeStyle(.body)
                            Text(ReviewStrings.filedAt(work))
                                .typeStyle(.detail)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    } icon: {
                        Image(systemName: "lightbulb").foregroundStyle(StatusRole.built.role)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    if let open {
                        Button { open(work) } label: {
                            Label(ReviewStrings.text("workspace.filed.open"), systemImage: "arrow.right.circle")
                        }
                        .buttonStyle(InboxButtonStyle())
                        .accessibilityLabel(ReviewStrings.openSpoken(work))
                    }
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .accessibilityElement(children: .contain)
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
    /// The question's local discussion (S-145), or nil before anything was said.
    var discussion: QuestionDiscussion? = nil
    /// What a capture draws in the discussion's field (S-145).
    var discussionDraft: String? = nil
    /// A built or merge-bound result's review (S-146).
    var review: ResultReviewModel? = nil
    /// The tiers a retier offers (S-146): every allowed tier but the item's own.
    var retierChoices: [Int] = Array(QueueItem.Tier.allowed)
    /// A stop's reason, saved comparison and saved result (S-181), or nil for any other request.
    var recovery: StopRecovery? = nil
    /// Whether the output and diff are long enough to start collapsed (S-181).
    var collapses = false
    /// How many lines the collapsed output and diff hold.
    var evidenceLines = 0
    /// Whether long output and diff are open.
    var expanded = true
    var toggleEvidence: (() -> Void)? = nil
    /// How long ago the request was raised, from the snapshot's moment; nil without one.
    var age: TimeInterval? = nil
    /// Opens a stop's saved result in Results (S-181); nil where nothing can be opened. Since S-194
    /// it also opens the attempt a question that cannot be answered came from.
    var openResult: ((ItemResult) -> Void)? = nil
    /// The stored attempt the question came from (S-194), or nil.
    var questionAttempt: ItemResult? = nil
    /// Whether the row opens with Drop waiting for confirmation (S-181): a capture draws it so, and
    /// a window opens it once, after which Cancel and Drop close it as usual.
    var captureDropping = false
    /// Keyboard focus over each request's result button, by entry id (S-196); nil in a capture.
    var resultFocus: FocusState<String?>.Binding? = nil
    @Environment(\.drawsForCapture) private var drawsForCapture
    @State private var dropping = false
    @FocusState private var cancelFocused: Bool
    /// The question's unsent answer and discussion words, kept by Decisions (S-183); nil keeps them here.
    var draft: Binding<QuestionDraft>? = nil
    @State private var editingHere = false
    @State private var rulingHere = ""
    @State private var running = false
    @State private var answerStatus: InboxActionStatus?
    @State private var error: String?

    /// Whether an editor is open: in Decisions' draft where it keeps one, else here.
    private var editing: Bool {
        get { draft?.wrappedValue.editing ?? editingHere }
        nonmutating set { if let draft { draft.wrappedValue.editing = newValue } else { editingHere = newValue } }
    }

    /// The editor's words: in Decisions' draft where it keeps one, else here.
    private var ruling: String {
        get { draft?.wrappedValue.ruling ?? rulingHere }
        nonmutating set { if let draft { draft.wrappedValue.ruling = newValue } else { rulingHere = newValue } }
    }

    private var rulingField: Binding<String> {
        Binding(get: { ruling }, set: { ruling = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // S-183: at a compact width the age moves under the kind rather than squeezing it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    kindLine
                    Spacer(minLength: 0)
                    raised
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { kindLine }
                    raised
                }
            }
            // S-183: a long title wraps on its own line under the id and project.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    subjectLine
                    if let title = entry.title {
                        Text(title).typeStyle(.body)
                    }
                    projectLine
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        subjectLine
                        projectLine
                    }
                    if let title = entry.title {
                        Text(title).typeStyle(.body).fixedSize(horizontal: false, vertical: true)
                    }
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
                if let recovery {
                    StopRecoveryPanel(recovery: recovery)
                } else {
                    Text(entry.reason.isEmpty ? InboxStrings.string("inbox.noReason") : entry.reason)
                        .typeStyle(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let question {
                    QuestionPanel(question: question, step: questionStep)
                    // S-194: a question nothing can answer here offers the attempt that asked it.
                    if case .blocked = questionStep, let attempt = questionAttempt, let openResult {
                        Button { openResult(attempt) } label: {
                            Label(RecoveryStrings.text("recovery.question.review"), systemImage: "doc.text.magnifyingglass")
                        }
                        .buttonStyle(InboxButtonStyle(prominent: !offered.contains(.answer)))
                        .accessibilityLabel(RecoveryStrings.reviewSpoken(attempt, question: entry.subject))
                        .focusedReturn(resultFocus, entry.id)
                        .probedFrame("question.review.\(entry.id)")
                    }
                }
                if let review { ResultReviewPanel(review: review) }
                if collapses && !expanded {
                    evidenceToggle
                } else if showsChanges {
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
                if collapses && expanded { evidenceToggle }
            }
            if let recovery {
                // S-181: a stop's recovery first, then what retrying does, with Drop behind a menu.
                stopActions(recovery)
            } else if showActions && !offered.isEmpty && !offered.contains(.accept) && !offered.contains(.answer) {
                // The surface first, then the actions the request offers here, on one line.
                itemActions
            } else {
                openButton(prominent: offered.isEmpty)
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
                } else if offered.contains(.acceptResult) || offered.contains(.returnResult) {
                    resultActions
                } else if offered.contains(.answer) {
                    // A question without options can be talked through first (S-145).
                    // S-194: not once the source stops listing it, which the service would refuse.
                    if let question, question.isFreeText, questionStep != .blocked(.noRecord) {
                        DiscussionPanel(entryID: entry.id, discussion: discussion, act: act, captureDraft: discussionDraft,
                                        draft: draft.map { $0.discussion })
                            .id(DecisionsAnchor.discussion(entry.id))
                            .probedFrame("decisions.discussion.\(entry.id)")
                    }
                    // S-183: one place the answer starts, which Decisions' Go to answer scrolls to.
                    VStack(alignment: .leading, spacing: 8) { decisionActions }
                        .id(DecisionsAnchor.answer(entry.id))
                        .probedFrame("decisions.answer.\(entry.id)")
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
        .onAppear { if captureDropping && !drawsForCapture { dropping = true } }
    }

    private var kindLine: some View {
        Group {
            Label(entry.kind.word(), systemImage: entry.kind.symbol)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(entry.kind.role)
            // S-181: every request says what it blocks; the most blocking stands out.
            if entry.blockedItems > 0 {
                Label(InboxStrings.blocked(entry.blockedItems),
                      systemImage: needsAttention ? StatusRole.attention.symbol : "link")
                    .typeStyle(.body)
                    .fontWeight(needsAttention ? .semibold : .regular)
                    .foregroundStyle(needsAttention ? StatusRole.attention.role : Palette.textSecondary)
            }
        }
    }

    @ViewBuilder private var raised: some View {
        if let at = entry.at {
            Text(InboxRecoveryStrings.raised(at, age: age))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
        }
    }

    private var subjectLine: some View {
        Text(entry.subject)
            .typeStyle(.body)
            .fontWeight(.semibold)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var projectLine: some View {
        if let repository = entry.repository {
            Text(repository)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
        }
    }

    private var refusal: String? {
        if case .refused(let message) = status { return message }
        return nil
    }

    /// What the question lets the person do next (S-194), or nil for any other request.
    private var questionStep: QuestionStep? {
        question?.step(status: status ?? answerStatus)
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
            // S-194: what happens next once a reply is lost, so nobody waits to retry by hand.
            Text(RecoveryStrings.unconfirmed(entry.subject))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .probedFrame("question.unconfirmed.\(entry.id)")
        case .refused, nil:
            if case .blocked = questionStep {
                // S-194: the question panel says what is missing; nothing here would be accepted.
                EmptyView()
            } else if editing || captureDraft != nil {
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
            // Only this reaches the decision tool: a discussion never records a ruling (S-145).
            Button {
                editing = true
                error = nil
            } label: {
                Label(DiscussionStrings.text("workspace.discussion.record"), systemImage: "checkmark.bubble")
            }
            .buttonStyle(InboxButtonStyle(prominent: true))
            .probedFrame("inbox.record.\(entry.id)")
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
                    .probedFrame("inbox.choose.\(entry.id).\(option.id)")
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

    /// A built result's dispositions (S-146): only those its project's policy allows. Returning
    /// asks why first; nothing is sent until the reason is written.
    @ViewBuilder private var resultActions: some View {
        switch status ?? answerStatus {
        case .answering, .filing:
            Label(ReviewStrings.text("workspace.acceptance.sending"), systemImage: "clock")
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
        default:
            let showsEditor = editing || captureDraft != nil
            if showsEditor {
                actionField(title: ReviewStrings.text("workspace.acceptance.returnReason"), capturedText: captureDraft)
            }
            HStack {
                if showsEditor {
                    Button(ReviewStrings.text("workspace.acceptance.returnSend")) { submit(.returnResult(ruling)) }
                        .buttonStyle(InboxButtonStyle(prominent: true))
                        .disabled((captureDraft ?? ruling).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(InboxStrings.string("inbox.answer.cancel")) {
                        editing = false
                        ruling = ""
                        error = nil
                    }
                    .buttonStyle(InboxButtonStyle())
                } else {
                    if offered.contains(.acceptResult) {
                        Button { submit(.acceptResult) } label: {
                            Label(ReviewStrings.text("workspace.acceptance.accept"), systemImage: "checkmark.circle")
                        }
                        .buttonStyle(InboxButtonStyle(prominent: true))
                    }
                    if offered.contains(.returnResult) {
                        Button {
                            editing = true
                            error = nil
                        } label: {
                            Label(ReviewStrings.text("workspace.acceptance.return"), systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(InboxButtonStyle())
                    }
                }
                if running { ProgressView().controlSize(.small) }
            }
            .disabled(running)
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
        actionField(title: InboxStrings.string(key), capturedText: capturedText)
    }

    private func actionField(title: String, capturedText: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            Group {
                if let capturedText {
                    Text(capturedText)
                } else {
                    TextField(title, text: rulingField, axis: .vertical)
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
        .probedFrame("inbox.editor.\(entry.id)")
    }

    /// The button to the surface that handles the request, when it is handled elsewhere.
    @ViewBuilder private func openButton(prominent: Bool) -> some View {
        if let open, let label = target.surface.openLabel() {
            Button(action: open) {
                Label(label, systemImage: target.surface.symbol)
            }
            .buttonStyle(InboxButtonStyle(prominent: prominent))
            .focusedReturn(resultFocus, Self.openFocusID(entry.id))
        }
    }

    /// The focus id of `request`'s own Open (S-196), apart from its Open saved result's.
    static func openFocusID(_ request: String) -> String { request + ".open" }

    /// Opens or closes long output and diff (S-181), saying how much is hidden.
    private var evidenceToggle: some View {
        Button { toggleEvidence?() } label: {
            Label(expanded ? InboxRecoveryStrings.text("followup.inbox.evidence.hide")
                           : InboxRecoveryStrings.showEvidence(evidenceLines),
                  systemImage: expanded ? "chevron.down" : "chevron.right")
                .typeStyle(.detail)
                .fontWeight(.semibold)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .probedFrame("inbox.evidence.\(entry.id)")
        .accessibilityValue(PolishFollowupStrings.text(expanded ? "followup.result.evidence.open"
                                                                : "followup.result.evidence.closed"))
    }

    /// A stop's next step (S-181): its saved result when one is stored, else the stopped attempt in
    /// Sessions, which stays one click away either way. Requeue says what it does; Drop waits in a
    /// labelled menu and states its consequence before it is confirmed.
    @ViewBuilder private func stopActions(_ recovery: StopRecovery) -> some View {
        let result = recovery.result
        if dropping || (drawsForCapture && captureDropping) {
            dropConfirmation
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        recoverButtons(result)
                        if showActions { retryButtons }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) { recoverButtons(result) }
                        if showActions { HStack(spacing: 8) { retryButtons } }
                    }
                }
                if showActions && offered.contains(.requeue) {
                    Label(InboxRecoveryStrings.requeue(entry.subject), systemImage: "info.circle")
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .probedFrame("inbox.stop.\(entry.id)")
            .disabled(running)
        }
    }

    @ViewBuilder private func recoverButtons(_ result: ItemResult?) -> some View {
        if let result, let openResult {
            Button { openResult(result) } label: {
                Label(InboxRecoveryStrings.text("followup.inbox.openResult"), systemImage: "checkmark.seal")
            }
            .buttonStyle(InboxButtonStyle(prominent: true))
            .accessibilityLabel(InboxRecoveryStrings.openResultSpoken(result))
            .focusedReturn(resultFocus, entry.id)
            .probedFrame("inbox.openResult.\(entry.id)")
        }
        openButton(prominent: result == nil || openResult == nil)
    }

    @ViewBuilder private var retryButtons: some View {
        if offered.contains(.requeue) {
            Button(InboxStrings.string("inbox.requeue")) { submit(.requeue) }
                .buttonStyle(InboxButtonStyle())
                .accessibilityHint(InboxRecoveryStrings.requeue(entry.subject))
                .probedFrame("inbox.requeue.\(entry.id)")
        }
        if offered.contains(.retier) { tierMenu }
        if offered.contains(.drop) {
            if drawsForCapture {
                Button {} label: { moreLabel }
                    .buttonStyle(InboxButtonStyle())
            } else {
                Menu {
                    Button(InboxRecoveryStrings.text("followup.inbox.drop"), role: .destructive) {
                        error = nil
                        dropping = true
                    }
                } label: {
                    moreLabel
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(InboxRecoveryStrings.text("followup.inbox.more"))
            }
        }
    }

    private var moreLabel: some View {
        Label(InboxRecoveryStrings.text("followup.inbox.more"), systemImage: "ellipsis.circle")
    }

    /// Drop, waiting for a yes (S-181): what it does to the item, then Drop or Cancel. Cancel, or
    /// Escape, closes it and sends nothing.
    private var dropConfirmation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(InboxRecoveryStrings.dropTitle(entry.subject), systemImage: StatusRole.attention.symbol)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(StatusRole.attention.role)
                .accessibilityAddTraits(.isHeader)
            Text(InboxRecoveryStrings.drop(entry.subject))
                .typeStyle(.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(InboxRecoveryStrings.text("followup.inbox.drop.confirm")) {
                    dropping = false
                    submit(.drop)
                }
                .buttonStyle(InboxButtonStyle(prominent: true))
                .probedFrame("inbox.drop.confirm.\(entry.id)")
                Button(InboxStrings.string("inbox.answer.cancel")) {
                    dropping = false
                }
                .buttonStyle(InboxButtonStyle())
                .keyboardShortcut(.cancelAction)
                .focused($cancelFocused)
                .probedFrame("inbox.drop.cancel.\(entry.id)")
                if running { ProgressView().controlSize(.small) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StatusRole.attention.role, lineWidth: 1.5))
        .accessibilityElement(children: .contain)
        .probedFrame("inbox.drop.\(entry.id)")
        .onAppear { if !drawsForCapture { cancelFocused = true } }
        .disabled(running)
    }

    @ViewBuilder private var tierMenu: some View {
        if drawsForCapture {
            Button {} label: { tierMenuLabel }
                .buttonStyle(InboxButtonStyle())
        } else {
            Menu {
                ForEach(retierChoices, id: \.self) { tier in
                    Button(String(tier)) { submit(.retier(tier)) }
                }
            } label: {
                tierMenuLabel
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var itemActions: some View {
        HStack {
            openButton(prominent: offered.isEmpty)
            if offered.contains(.requeue) {
                Button(InboxStrings.string("inbox.requeue")) { submit(.requeue) }
                    .buttonStyle(InboxButtonStyle())
            }
            if offered.contains(.retier) { tierMenu }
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
            // S-183: a long option wraps inside its button rather than clipping.
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(prominent ? Palette.account5 : Palette.raised, in: ButtonShape())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}

/// A capsule while its button is one line; a rounded rectangle of the same corners once it wraps.
private struct ButtonShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: min(rect.height / 2, 15.5), style: .circular)
    }
}

/// What a human decision asks (S-143), drawn the same in the Inbox row and on Decisions: the
/// context, the recommended option with its rationale, the alternatives in the source's order and
/// the items the ruling blocks, each a link to its row. A question with no options says it takes a
/// written ruling, or since S-194 what is missing when nothing can answer it. Choosing an option arrives with source confirmation (S-144).
struct QuestionPanel: View {
    let question: QuestionModel
    /// What the person can do next (S-194): a written ruling, or why there is none.
    var step: QuestionStep? = nil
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
                .probedFrame("question.recommended.\(question.id)")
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
            if case .blocked(let gap) = step {
                // S-194: no options and no way to answer, so say what is missing instead.
                Label(RecoveryStrings.gap(gap, question: question.entry.subject), systemImage: "exclamationmark.bubble")
                    .typeStyle(.detail)
                    .foregroundStyle(StatusRole.attention.role)
                    .fixedSize(horizontal: false, vertical: true)
                    .probedFrame("question.gap.\(question.id)")
            } else if question.isFreeText {
                Label(QuestionStrings.text("workspace.question.freeText"), systemImage: "text.cursor")
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .probedFrame("question.freeText.\(question.id)")
            }
            if let warning = question.warning {
                Label(QuestionStrings.warning(warning), systemImage: StatusRole.attention.symbol)
                    .typeStyle(.detail)
                    .foregroundStyle(StatusRole.attention.role)
                    .fixedSize(horizontal: false, vertical: true)
            }
            block(QuestionStrings.blocked(question.blockedCount)) {
                ForEach(question.blockedItems, id: \.self) { item in
                    blockedLink(item)
                }
            }
            .probedFrame("question.blocked.\(question.id)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func blockedLink(_ item: String) -> some View {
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
            Text(option.title).typeStyle(.body).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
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
///
/// S-183: too narrow for the list and a readable detail side by side, the chosen question takes the
/// page alone, with Back (⌘[) to the list on its row, and links to its answer and discussion. Unsent
/// words stay with each question through Back, another question and a resize. A question its source
/// stopped listing is named and cannot be answered. With nothing open the page says so once, centred,
/// beside the latest confirmed answers.
public struct DecisionsView: View {
    private let model: DecisionsViewModel
    private let inbox: InboxViewModel
    private let actionStatus: [String: InboxActionStatus]
    private let captureDraft: String?
    private let discussions: InboxState
    private let discussionDraft: String?
    @State private var answeredChosen = false
    /// The question Back last returned the list to (S-183); see `DecisionsViewModel.layout`.
    @State private var listedAt: String??
    /// Each question's unsent words (S-183).
    @State private var drafts: [String: QuestionDraft] = [:]
    /// Whether the list, when it next appears, takes the keyboard on the shown question's row.
    @State private var focusesList = false
    @FocusState private var focusedRow: String?
    @Environment(\.inboxActionHandler) private var act
    @Environment(\.navigation) private var navigation
    @Environment(\.drawsForCapture) private var drawsForCapture

    public init(snapshot: CroisquesseinSnapshot) {
        self.init(snapshot: snapshot, captureDraft: nil)
    }

    /// Decisions with `captureDraft` in the open question's editor, on the Answered list when
    /// `answered`: states a capture draws without a person typing or tapping.
    init(snapshot: CroisquesseinSnapshot, captureDraft: String?, answered: Bool = false, discussionDraft: String? = nil) {
        model = DecisionsViewModel(snapshot: snapshot)
        inbox = InboxViewModel(snapshot: snapshot)
        actionStatus = snapshot.inbox.actionStatus
        discussions = snapshot.inbox
        self.discussionDraft = discussionDraft
        self.captureDraft = captureDraft
        _answeredChosen = State(initialValue: answered)
    }

    /// The question shown: the one chosen, else the one last opened.
    private var selected: QuestionModel? {
        model.selected(item: navigation?.item, request: navigation?.request)
    }

    /// The chosen question its source no longer lists (S-183).
    private var removed: RemovedQuestion? { model.removed(item: navigation?.item) }

    /// The question the page has open, shown or removed.
    private var shown: String? { model.shown(item: navigation?.item, request: navigation?.request) }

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
                // S-183: an idle page says it once, in its middle.
                if !model.isIdle || showsAnswered {
                    Text(QuestionStrings.open(model.count))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                        .probedFrame("decisions.count")
                }
                Text(QuestionStrings.answeredCount(model.answered.count))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, PageLayout.margin)
            .padding(.top, PageLayout.margin)
            tabs
                .padding(.horizontal, PageLayout.margin)
                .padding(.vertical, 12)
            if showsAnswered {
                answeredPage
            } else if model.isIdle {
                idlePage
            } else {
                GeometryReader { proxy in
                    openPage(width: proxy.size.width)
                }
                .padding(.horizontal, PageLayout.margin)
                .padding(.bottom, PageLayout.margin)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.ground)
        .onChange(of: model.questions.map(\.id)) { _, open in
            // A question that has gone takes its unsent words with it.
            drafts = drafts.filter { open.contains($0.key) }
        }
    }

    /// The list and the detail side by side, or one of them alone (S-183). The detail keeps its
    /// place in the stack whichever way, so nothing in it starts again on a resize.
    @ViewBuilder private func openPage(width: CGFloat) -> some View {
        let layout = DecisionsViewModel.layout(width: width, shown: shown, listedAt: drawsForCapture ? nil : listedAt)
        HStack(alignment: .top, spacing: DecisionsViewModel.gutter) {
            if layout != .detail {
                listColumn
                    .frame(width: layout == .list ? width : DecisionsViewModel.listWidth)
                    .probedFrame("decisions.list")
            }
            if layout != .list {
                detailColumn(compact: layout == .detail)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .probedFrame("decisions.detail")
            }
        }
        .frame(width: width, alignment: .topLeading)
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

    // MARK: List

    /// The list, scrolled to the shown question; after Back the keyboard is on its row (S-183).
    @ViewBuilder private var listColumn: some View {
        if drawsForCapture {
            list
        } else {
            ScrollViewReader { proxy in
                ScrollView { list }
                    .onAppear {
                        if let shown { proxy.scrollTo(shown, anchor: .center) }
                        if focusesList {
                            focusesList = false
                            focusedRow = shown
                        }
                    }
                    .onChange(of: focusedRow) { _, row in
                        if let row { proxy.scrollTo(row) }
                    }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.projects, id: \.project) { group in
                projectHeader(group.project)
                ForEach(group.questions) { question in
                    row(question)
                }
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One question's row: a click, Return or Space opens it; the arrows move between rows.
    private func row(_ question: QuestionModel) -> some View {
        Button {
            choose(question.id)
        } label: {
            QuestionListRow(question: question, selected: question.id == selected?.id,
                            focused: focusedRow == question.id)
        }
        .buttonStyle(.plain)
        .focusable(!drawsForCapture)
        .focused($focusedRow, equals: question.id)
        .focusEffectDisabled()
        .onKeyPress(.return) {
            choose(question.id)
            return .handled
        }
        .onKeyPress(.space) {
            choose(question.id)
            return .handled
        }
        .onMoveCommand { direction in
            switch direction {
            case .up: focusedRow = model.neighbour(of: question.id, by: -1) ?? question.id
            case .down: focusedRow = model.neighbour(of: question.id, by: 1) ?? question.id
            default: break
            }
        }
        .id(question.id)
        .probedFrame("decisions.row.\(question.id)")
    }

    /// Opens `id` beside the list, or alone where the page is narrow, even when it is the one Back
    /// left the list on.
    private func choose(_ id: String) {
        listedAt = nil
        navigation?.open(question: id)
    }

    /// Back to the list (S-183): on the row it left, scrolled to it, with the keyboard on it.
    private func returnToList() {
        listedAt = .some(shown)
        focusesList = true
    }

    private func projectHeader(_ project: String) -> some View {
        Text(verbatim: project)
            .typeStyle(.detail)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textSecondary)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Detail

    /// The shown question, with Back where it has the page alone and its answer and discussion one
    /// click away however long its recommendation (S-183).
    @ViewBuilder private func detailColumn(compact: Bool) -> some View {
        if drawsForCapture {
            VStack(alignment: .leading, spacing: 10) {
                detailBar(compact: compact, proxy: nil)
                detail
            }
        } else {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 10) {
                    detailBar(compact: compact, proxy: proxy)
                    ScrollView { detail }
                }
            }
        }
    }

    /// Back, then Go to answer and Go to discussion where the question has them; wraps when narrow.
    @ViewBuilder private func detailBar(compact: Bool, proxy: ScrollViewProxy?) -> some View {
        let question = selected
        // S-194: no Go to answer where nothing can answer it, and no discussion once its record is gone.
        let step = question.map { $0.step(status: actionStatus[$0.id]) }
        let blocked = if case .blocked = step { true } else { false }
        let answers = question != nil && (drawsForCapture || act != nil) && !blocked
        let discusses = question != nil && (drawsForCapture || act != nil) && question?.isFreeText == true
            && step != .blocked(.noRecord) && step != .blocked(.noProject)
        if compact || answers || discusses {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { detailLinks(compact: compact, answers: answers, discusses: discusses, proxy: proxy) }
                VStack(alignment: .leading, spacing: 8) {
                    detailLinks(compact: compact, answers: answers, discusses: discusses, proxy: proxy)
                }
            }
        }
    }

    @ViewBuilder private func detailLinks(
        compact: Bool, answers: Bool, discusses: Bool, proxy: ScrollViewProxy?
    ) -> some View {
        if compact {
            Button {
                returnToList()
            } label: {
                Label(DecisionsCompactStrings.text("followup.decisions.back"), systemImage: "chevron.left")
            }
            .buttonStyle(.plain)
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(Color.accentColor)
            .fixedSize()
            .keyboardShortcut("[", modifiers: .command)
            .accessibilityLabel(DecisionsCompactStrings.text("followup.decisions.back.spoken"))
            .probedFrame("decisions.back")
        }
        if answers, let id = selected?.id {
            jump("followup.decisions.jump.answer", symbol: "checkmark.bubble", name: "decisions.jump.answer") {
                withAnimation { proxy?.scrollTo(DecisionsAnchor.answer(id), anchor: .top) }
            }
        }
        if discusses, let id = selected?.id {
            jump("followup.decisions.jump.discussion", symbol: "bubble.left.and.bubble.right",
                 name: "decisions.jump.discussion") {
                withAnimation { proxy?.scrollTo(DecisionsAnchor.discussion(id), anchor: .top) }
            }
        }
    }

    private func jump(_ key: String, symbol: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(DecisionsCompactStrings.text(key), systemImage: symbol)
        }
        .buttonStyle(.plain)
        .typeStyle(.body)
        .fontWeight(.semibold)
        .foregroundStyle(Color.accentColor)
        .fixedSize()
        .probedFrame(name)
    }

    @ViewBuilder private var detail: some View {
        if let question = selected {
            let entry = question.entry
            InboxRow(
                entry: entry, needsAttention: inbox.needsAttention(entry), status: actionStatus[entry.id],
                showActions: drawsForCapture || act != nil, act: act, captureDraft: captureDraft,
                offered: Set(inbox.actions(entry)), showsChanges: inbox.showsChanges(entry),
                target: inbox.target(entry), open: nil, question: question,
                discussion: discussions.discussion(entry.id), discussionDraft: discussionDraft,
                // S-194: the attempt behind a question nothing can answer, whose Back returns here.
                openResult: (drawsForCapture || navigation != nil) ? { result in
                    navigation?.open(result: result.execution, project: result.repository ?? entry.repository)
                } : nil,
                questionAttempt: inbox.questionAttempt(entry),
                draft: drafts(entry.id))
                .id(entry.id)
        } else if let removed {
            RemovedQuestionNote(question: removed, showAnswer: removed.answer.map { answer in
                { navigation?.show(Navigation.questions, item: answer.id) }
            })
        } else {
            Label(QuestionStrings.text("workspace.decisions.choose"), systemImage: "hand.point.left")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// `id`'s unsent words; a capture's are drawn from its fixed draft instead.
    private func drafts(_ id: String) -> Binding<QuestionDraft>? {
        guard !drawsForCapture else { return nil }
        return Binding(get: { drafts[id] ?? QuestionDraft() }, set: { drafts[id] = $0 })
    }

    // MARK: Idle (S-183)

    /// Nothing waiting for a ruling, said once and centred: the latest confirmed answers where there
    /// are any, with a way to all of them, else plainly that none is owed. A removed question is
    /// named above it.
    private var idlePage: some View {
        scrolling(
            VStack(spacing: 14) {
                if let removed {
                    RemovedQuestionNote(question: removed, showAnswer: removed.answer.map { answer in
                        { navigation?.show(Navigation.questions, item: answer.id) }
                    })
                    .frame(maxWidth: 640)
                }
                NoOpenQuestions(recent: model.recent, open: { answer in
                    navigation?.show(Navigation.questions, item: answer.id)
                }, showAll: { answeredChosen = true })
            }
            .padding(.horizontal, PageLayout.margin)
            .padding(.bottom, PageLayout.margin)
            .frame(maxWidth: .infinity)
        )
    }

    // MARK: Answered (S-144)

    @ViewBuilder private var answeredPage: some View {
        if model.answered.isEmpty {
            Label(QuestionStrings.text("workspace.decisions.answered.empty"), systemImage: "checkmark.bubble")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, PageLayout.margin)
        } else {
            HStack(alignment: .top, spacing: 16) {
                scrolling(answeredList).frame(width: 300)
                scrolling(answeredDetail).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, PageLayout.margin)
            .padding(.bottom, PageLayout.margin)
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
    /// Whether the keyboard is on the row (S-183): a ring outside the selection's.
    var focused = false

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
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 3)
                    .padding(-4)
                    .allowsHitTesting(false)
                    .probedFrame("decisions.focus.\(question.id)")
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

/// Where Decisions' links scroll to in a question's detail (S-183).
enum DecisionsAnchor: Hashable {
    case answer(String)
    case discussion(String)
}

/// A question the window had open after its source stopped listing it (S-183): named, with no way
/// to answer it, and its confirmed answer one click away where there is one.
private struct RemovedQuestionNote: View {
    let question: RemovedQuestion
    let showAnswer: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(DecisionsCompactStrings.removed(question), systemImage: "questionmark.bubble")
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(StatusRole.attention.role)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(DecisionsCompactStrings.text("followup.decisions.removed.detail"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let showAnswer {
                Button(action: showAnswer) {
                    Label(DecisionsCompactStrings.text("followup.decisions.removed.answer"),
                          systemImage: StatusRole.landed.symbol)
                }
                .buttonStyle(InboxButtonStyle())
                .probedFrame("decisions.removed.answer")
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .accessibilityElement(children: .contain)
        .probedFrame("decisions.removed")
    }
}

/// No open questions, said once and centred (S-183, as Sessions' idle page in S-182): the latest
/// answers their projects confirmed and a way to all of them, or plainly that nothing is owed.
private struct NoOpenQuestions: View {
    let recent: [AnsweredQuestion]
    let open: (AnsweredQuestion) -> Void
    let showAll: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.bubble")
                .font(.system(size: TypeScale.title + 10, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            Text(QuestionStrings.open(0))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .probedFrame("decisions.idle.title")
            Text(recent.isEmpty ? QuestionStrings.text("workspace.decisions.empty")
                                : DecisionsCompactStrings.text("followup.decisions.idle.recent"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 560)
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(DecisionsCompactStrings.recent(recent.count))
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(recent) { answer in
                            Button { open(answer) } label: { RecentAnswer(answer: answer) }
                                .buttonStyle(.plain)
                                .probedFrame("decisions.recent.\(answer.id)")
                        }
                    }
                }
                .frame(maxWidth: 640)
                Button(action: showAll) {
                    Label(DecisionsCompactStrings.text("followup.decisions.answered.all"), systemImage: "checkmark.bubble")
                }
                .buttonStyle(InboxButtonStyle())
                .probedFrame("decisions.answered.all")
            }
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .accessibilityElement(children: .contain)
        .probedFrame("decisions.idle")
    }
}

/// One confirmed answer on the idle page: the decision and its title, the ruling, and when.
private struct RecentAnswer: View {
    let answer: AnsweredQuestion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: StatusRole.landed.symbol)
                .foregroundStyle(StatusRole.landed.role)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: [answer.decision, answer.entry.title ?? answer.question?.title]
                    .compactMap(\.self).joined(separator: " "))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: answer.ruling)
                    .typeStyle(.body)
                    .lineLimit(2)
                Text(QuestionStrings.confirmed(answer))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(QuestionStrings.answeredSpoken(answer))
        .accessibilityValue(QuestionStrings.confirmed(answer))
        .accessibilityAddTraits(.isButton)
    }
}

/// A question's local discussion (S-145): every turn said about it, oldest first, the reply on its
/// way with a way to stop it, and a field to start the conversation or reopen it with a follow-up.
/// Nothing here answers the question; Record answer, below it, is the only way to.
struct DiscussionPanel: View {
    let entryID: String
    let discussion: QuestionDiscussion?
    let act: InboxActionHandler?
    /// What a capture draws in the field instead of a live one.
    let captureDraft: String?
    /// The unsent words, kept by Decisions (S-183); nil keeps them here.
    var draft: Binding<String>? = nil
    @State private var textHere = ""
    @State private var sending = false
    @State private var error: String?
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var turns: [DiscussionTurn] { discussion?.turns ?? [] }
    private var text: String {
        get { draft?.wrappedValue ?? textHere }
        nonmutating set { if let draft { draft.wrappedValue = newValue } else { textHere = newValue } }
    }
    private var textField: Binding<String> { Binding(get: { text }, set: { text = $0 }) }
    /// Whether the panel's buttons can act: a live handler, or a capture drawing them as they would be.
    private var actionable: Bool { act != nil || drawsForCapture }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(DiscussionStrings.text("workspace.discussion.title"), systemImage: "bubble.left.and.bubble.right")
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .accessibilityAddTraits(.isHeader)
                Text(DiscussionStrings.turns(turns.count))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
            }
            Text(DiscussionStrings.text("workspace.discussion.note"))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(turns) { turn in
                DiscussionTurnView(turn: turn)
            }
            if discussion?.replying == true {
                replying
            } else {
                field
            }
            if let error {
                Label(error, systemImage: StatusRole.failed.symbol)
                    .typeStyle(.detail)
                    .foregroundStyle(StatusRole.failed.role)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.raised, lineWidth: 1.5))
        .accessibilityElement(children: .contain)
    }

    /// The reply on its way: who is replying, breathing while it waits, and Stop.
    private var replying: some View {
        HStack(spacing: 10) {
            Label {
                Text(DiscussionStrings.replying(turns.last?.provider))
            } icon: {
                Image(systemName: "ellipsis.bubble")
                    .symbolEffect(.pulse, isActive: !reduceMotion && !drawsForCapture)
            }
            .typeStyle(.detail)
            .foregroundStyle(StatusRole.waiting.role)
            Spacer(minLength: 0)
            Button {
                send(.stopDiscussion)
            } label: {
                Label(DiscussionStrings.text("workspace.discussion.stop"), systemImage: "stop.circle")
            }
            .buttonStyle(InboxButtonStyle())
            .disabled(!actionable || sending)
        }
    }

    /// The field and its button: Discuss to start, Ask again to reopen the conversation.
    private var field: some View {
        let title = DiscussionStrings.text("workspace.discussion.field")
        let words = captureDraft ?? text
        return VStack(alignment: .leading, spacing: 6) {
            Group {
                if let captureDraft {
                    Text(verbatim: captureDraft)
                } else if drawsForCapture {
                    // A bitmap cannot draw a live field: its empty placeholder stands in.
                    Text(title).foregroundStyle(Palette.textSecondary)
                } else {
                    TextField(title, text: textField, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...4)
                        .disabled(sending)
                }
            }
            .typeStyle(.body)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            .padding(8)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel(title)
            HStack(spacing: 8) {
                let follows = discussion?.conversation != nil
                Button {
                    send(.discuss(text))
                } label: {
                    Label(DiscussionStrings.text(follows ? "workspace.discussion.followUp" : "workspace.discussion.start"),
                          systemImage: follows ? "arrowshape.turn.up.left" : "bubble.left")
                }
                .buttonStyle(InboxButtonStyle())
                .disabled(!actionable || sending || !QuestionModel.accepts(words))
                if sending { ProgressView().controlSize(.small) }
            }
        }
    }

    private func send(_ action: InboxAction) {
        guard let act, !sending else { return }
        sending = true
        error = nil
        Task {
            defer { sending = false }
            do {
                _ = try await act(action, entryID)
                if case .discuss = action { text = "" }
            } catch {
                self.error = String(describing: error)
            }
        }
    }
}

/// One turn: what the person said, then the reply, or why there was none (S-145).
private struct DiscussionTurnView: View {
    let turn: DiscussionTurn

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(DiscussionStrings.text("workspace.discussion.you"))
                    .typeStyle(.detail)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textSecondary)
                Text(verbatim: turn.prompt)
                    .typeStyle(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DiscussionStrings.asked(turn.prompt))
            outcome
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder private var outcome: some View {
        switch turn.state {
        case .replied:
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(turn.provider.map(AccountCardModel.hue) ?? Palette.account5)
                    .frame(width: 3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(DiscussionStrings.replied(turn.provider))
                        .typeStyle(.detail)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textSecondary)
                    Text(verbatim: turn.reply ?? "")
                        .typeStyle(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DiscussionStrings.repliedSpoken(turn.provider, reply: turn.reply ?? ""))
        case .replying:
            EmptyView()
        case .cancelled:
            notice(DiscussionStrings.text("workspace.discussion.cancelled"), role: StatusRole.waiting)
        case .refused(let reason):
            notice(DiscussionStrings.refused(reason), role: StatusRole.failed)
        case .failed(let reason):
            notice(DiscussionStrings.failed(reason), role: StatusRole.failed)
        }
    }

    private func notice(_ text: String, role: StatusRole) -> some View {
        Label(text, systemImage: role.symbol)
            .typeStyle(.detail)
            .foregroundStyle(role.role)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The words of a question's discussion (S-145), in the Workspace table.
public enum DiscussionStrings {
    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    /// "Nothing said yet", "1 turn", "3 turns".
    public static func turns(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.discussion.turns", bundle: bundle), locale: locale, count)
    }

    /// "Waiting for Codex to reply".
    public static func replying(_ provider: Provider?, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.discussion.replying", bundle: bundle), name(provider, bundle: bundle))
    }

    /// "Codex replied".
    public static func replied(_ provider: Provider?, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.discussion.replied", bundle: bundle), name(provider, bundle: bundle))
    }

    /// "Codex replied: …", a reply's spoken label.
    public static func repliedSpoken(_ provider: Provider?, reply: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.discussion.replied.spoken", bundle: bundle), name(provider, bundle: bundle), reply)
    }

    /// "You asked: …", the person's turn spoken.
    public static func asked(_ prompt: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.discussion.asked", bundle: bundle), prompt)
    }

    /// "Not started: …", why no account took the turn.
    public static func refused(_ reason: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.discussion.refused", bundle: bundle), reason)
    }

    /// "No reply: …", why the turn ended without one.
    public static func failed(_ reason: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.discussion.failed", bundle: bundle), reason)
    }

    private static func name(_ provider: Provider?, bundle: Bundle?) -> String {
        provider?.displayName ?? text("workspace.discussion.account", bundle: bundle)
    }
}

/// A built or merge-bound result's review in its Inbox row (S-146): the branch, what holds it back
/// and the project's policy before any disposition; or the pull request whose merge the forge
/// confirms. Opening the request changes nothing.
/// Why a stopped request stopped and what it left (S-181): the rule or limit as recorded, a
/// burn-rate stop's saved multiple and limit, and the saved result, branch, worktree diff and
/// session evidence. Each missing piece says so rather than being left out.
struct StopRecoveryPanel: View {
    let recovery: StopRecovery
    @Environment(\.locale) private var locale

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                why.frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
                saved.frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 10) {
                why
                saved
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .contain)
    }

    private var why: some View {
        VStack(alignment: .leading, spacing: 4) {
            heading("followup.inbox.why")
            Text(verbatim: recovery.rule)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
            if let comparison = recovery.comparison {
                Label(InboxRecoveryStrings.comparison(comparison, locale: locale), systemImage: "gauge.with.needle")
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(StatusRole.failed.role)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(InboxRecoveryStrings.comparisonSpoken(comparison, locale: locale))
            } else if recovery.comparisonMissing {
                line(InboxRecoveryStrings.text("followup.inbox.comparison.missing"), symbol: "questionmark.circle",
                     known: false)
            }
            if let detail = recovery.detail {
                Text(verbatim: detail)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var saved: some View {
        VStack(alignment: .leading, spacing: 4) {
            heading("followup.inbox.saved")
            switch recovery.saved {
            case .result(let result):
                line(InboxRecoveryStrings.savedResult(result, locale: locale), symbol: "checkmark.seal", known: true)
            case .missing:
                line(InboxRecoveryStrings.text("followup.inbox.saved.missing"), symbol: "questionmark.circle",
                     known: false)
            case .none:
                line(InboxRecoveryStrings.text("followup.inbox.saved.none"), symbol: "questionmark.circle", known: false)
            }
            if let branch = recovery.branch {
                line(InboxRecoveryStrings.branch(branch, locale: locale), symbol: "arrow.triangle.branch", known: true)
            } else {
                line(InboxRecoveryStrings.text("followup.inbox.saved.noBranch"), symbol: "arrow.triangle.branch",
                     known: false)
            }
            line(InboxRecoveryStrings.text(recovery.keptDiff ? "followup.inbox.saved.diff" : "followup.inbox.saved.noDiff"),
                 symbol: "doc.text.magnifyingglass", known: recovery.keptDiff)
            if recovery.result != nil {
                line(InboxRecoveryStrings.text(recovery.keptEvidence ? "followup.inbox.saved.evidence"
                                                                     : "followup.inbox.saved.noEvidence"),
                     symbol: "folder", known: recovery.keptEvidence)
            }
        }
    }

    private func heading(_ key: String) -> some View {
        Text(InboxRecoveryStrings.text(key))
            .typeStyle(.detail)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func line(_ text: String, symbol: String, known: Bool) -> some View {
        Label(text, systemImage: symbol)
            .typeStyle(.detail)
            .foregroundStyle(known ? Palette.textPrimary : Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ResultReviewPanel: View {
    let review: ResultReviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(ReviewStrings.text("workspace.acceptance.branch"), systemImage: "arrow.triangle.branch")
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                Text(verbatim: review.branch ?? ReviewStrings.text("workspace.acceptance.noBranch"))
                    .typeStyle(.detail)
                    .monospaced(review.branch != nil)
                    .foregroundStyle(review.branch == nil ? Palette.textSecondary : Palette.textPrimary)
            }
            .accessibilityElement(children: .combine)
            if let number = review.pullRequest {
                Label(ReviewStrings.pullRequest(number), systemImage: "arrow.triangle.pull")
                    .typeStyle(.body)
                Label(ReviewStrings.text("workspace.acceptance.mergeWait"), systemImage: StatusRole.waiting.symbol)
                    .typeStyle(.detail)
                    .foregroundStyle(StatusRole.waiting.role)
                    .fixedSize(horizontal: false, vertical: true)
            } else if review.waitsForMerge {
                Label(ReviewStrings.text("workspace.acceptance.mergeWait"), systemImage: StatusRole.waiting.symbol)
                    .typeStyle(.detail)
                    .foregroundStyle(StatusRole.waiting.role)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label(ReviewStrings.waits(review.dependencies.count),
                      systemImage: review.dependencies.isEmpty ? "checkmark.circle" : StatusRole.waiting.symbol)
                    .typeStyle(.detail)
                    .foregroundStyle(review.dependencies.isEmpty ? Palette.textSecondary : StatusRole.waiting.role)
                ForEach(review.dependencies, id: \.self) { item in
                    Label(item, systemImage: StatusRole.built.symbol)
                        .typeStyle(.detail)
                        .padding(.leading, 18)
                }
                if review.acceptanceBlocked {
                    Text(ReviewStrings.text("workspace.acceptance.blocked"))
                        .typeStyle(.detail)
                        .foregroundStyle(StatusRole.waiting.role)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if review.keptWithOwner {
                    Label(ReviewStrings.text("workspace.acceptance.owner"), systemImage: "person.crop.circle.badge.checkmark")
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(ReviewStrings.allowed(review.allowed), systemImage: "checkmark.shield")
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .contain)
    }
}

/// The words of a result's review and of filed improvements (S-146), in the Workspace table.
public enum ReviewStrings {
    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    /// "Nothing built holds it back", "Waits on 1 built item", "Waits on 2 built items".
    public static func waits(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.acceptance.waits", bundle: bundle), locale: locale, count)
    }

    /// "Project policy allows: Accept, Return".
    public static func allowed(_ dispositions: [QueueItem.Disposition], bundle: Bundle? = nil) -> String {
        let words = dispositions.map { text("workspace.acceptance.disposition.\($0.rawValue)", bundle: bundle) }
        return String(format: text("workspace.acceptance.allowed", bundle: bundle), words.joined(separator: ", "))
    }

    /// "Pull request #212".
    public static func pullRequest(_ number: Int, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.acceptance.pullRequest", bundle: bundle), String(number))
    }

    /// "No filed improvements", "1 filed improvement", "3 filed improvements".
    public static func filed(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.filed.count", bundle: bundle), locale: locale, count)
    }

    /// "Filed in example/alpha on 17 Dec".
    public static func filedAt(_ work: FiledWork, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        let when = work.filedAt.formatted(Date.FormatStyle(locale: locale).day().month())
        return String(format: text("workspace.filed.at", bundle: bundle), work.project ?? "—", when)
    }

    /// "Open S-200 in Projects": a filed row's spoken link.
    public static func openSpoken(_ work: FiledWork, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.filed.openSpoken", bundle: bundle), work.row)
    }
}

// MARK: Back from a result (S-196)

extension InboxViewModel {
    /// Where Back from a result has returned: its request, still listed, or gone from the Inbox.
    public enum Returned: Equatable, Sendable {
        case present(Navigation.InboxReturn)
        case gone(Navigation.InboxReturn)

        /// The keyboard focus target: the request's button that opened the result, or the notice's.
        public var focus: String {
            switch self {
            case .present(let back): back.surface ? InboxRow.openFocusID(back.request) : back.request
            case .gone: InboxReturnNotice.focusID
            }
        }
    }

    /// The request `back` returned to, as the Inbox now lists it; nil without one.
    public func returned(_ back: Navigation.InboxReturn?) -> Returned? {
        guard let back else { return nil }
        return entries.contains { $0.id == back.request } ? .present(back) : .gone(back)
    }
}

/// The words for a request that left the Inbox while its result was open (S-196).
public enum InboxReturnStrings {
    public static let keys = [
        "recovery.inbox.gone", "recovery.inbox.gone.unnamed", "recovery.inbox.gone.detail",
        "recovery.inbox.gone.dismiss",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        RecoveryStrings.text(key, bundle: bundle)
    }

    /// "alpha/S-23 is no longer in the Inbox", or the request's words without an item to name.
    public static func gone(_ item: String?, bundle: Bundle? = nil) -> String {
        guard let item, !item.isEmpty else { return text("recovery.inbox.gone.unnamed", bundle: bundle) }
        return String(format: text("recovery.inbox.gone", bundle: bundle), item)
    }
}

/// Back from a result whose request has since left the Inbox (S-196): it says so, selects no other
/// request in its place, and offers the result again or dismissal.
struct InboxReturnNotice: View {
    /// The focus id of the notice's first choice.
    static let focusID = "inbox.returned"
    let back: Navigation.InboxReturn
    let result: ItemResult?
    let focus: FocusState<String?>.Binding?
    let reopen: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(InboxReturnStrings.gone(result?.item), systemImage: "tray.and.arrow.up")
                .typeStyle(.body)
                .fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
            Text(InboxReturnStrings.text("recovery.inbox.gone.detail"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if back.execution != nil {
                    Button(action: reopen) {
                        Label(InboxRecoveryStrings.text("followup.inbox.openResult"), systemImage: "checkmark.seal")
                    }
                    .buttonStyle(InboxButtonStyle(prominent: true))
                    .accessibilityLabel(result.map { InboxRecoveryStrings.openResultSpoken($0) }
                                        ?? InboxRecoveryStrings.text("followup.inbox.openResult"))
                    .focusedReturn(focus, Self.focusID)
                    .probedFrame("inbox.returned.open")
                }
                Button(InboxReturnStrings.text("recovery.inbox.gone.dismiss"), action: dismiss)
                    .buttonStyle(InboxButtonStyle())
                    .focusedReturn(back.execution == nil ? focus : nil, Self.focusID)
                    .probedFrame("inbox.returned.dismiss")
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .accessibilityElement(children: .contain)
        .probedFrame("inbox.returned")
    }
}

extension View {
    /// Keyboard focus `id` on this control where `focus` is given (S-196); unchanged otherwise.
    @ViewBuilder func focusedReturn(_ focus: FocusState<String?>.Binding?, _ id: String) -> some View {
        if let focus { self.focused(focus, equals: id) } else { self }
    }
}
