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
                    target: target, open: (drawsForCapture || navigation != nil) ? { navigation?.open(target) } : nil)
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

private struct InboxRow: View {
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
                        .disabled(running || (captureDraft ?? ruling).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                Button(InboxStrings.string("inbox.answer")) { editing = true }
                    .buttonStyle(InboxButtonStyle(prominent: true))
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
