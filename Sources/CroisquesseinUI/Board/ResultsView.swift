import CroisquesseinKit
import SwiftUI

// MARK: Results (S-137)

/// Where a result leads next, from the workspace design's outcome table: the surface that owns the
/// next step. A state with no outcome leads to its history.
public enum ResultDestination: String, Equatable, Sendable, CaseIterable {
    case itemResult, itemLanding, projectResults, inboxAcceptance, itemBlockers
    case decisionsQuestion, sessionsAttempt, activityAttempt, history

    public init(_ state: ResultState) {
        switch state {
        case .outcome(.landed): self = .itemResult
        case .outcome(.queued), .outcome(.pullRequest): self = .itemLanding
        case .outcome(.held): self = .projectResults
        case .outcome(.built): self = .inboxAcceptance
        case .outcome(.blocked): self = .itemBlockers
        case .outcome(.deferred): self = .decisionsQuestion
        case .outcome(.escalated): self = .sessionsAttempt
        case .outcome(.failed): self = .activityAttempt
        case .parked, .withdrawn, .stopped, .unknown: self = .history
        }
    }
}

/// The one primary action a result's header offers.
public enum ResultAction: String, Equatable, Sendable {
    /// The item's own page, while the queue still holds it.
    case openItem
    /// Every result of the project.
    case results
    case inbox
    case sessions
    /// Activity filtered to the item.
    case history
}

/// Projects' Results filter (S-137): the open project's stored attempts, newest first, each its
/// own row keyed by execution, so two attempts at one item stay apart and neither needs its row
/// in the queue. Searching narrows them; nothing here changes dispatch order.
public struct ProjectResultsModel: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        /// The selection key: `Navigation.resultKey` of the execution.
        public let id: String
        public let result: ItemResult
        /// The project's own number while the queue holds the item, else its queue key.
        public let number: String
        /// The item's title while the queue holds it.
        public let title: String?
        public var inQueue: Bool { title != nil }
    }

    public let project: String?
    /// Newest first.
    public let rows: [Row]
    /// How many attempts the project holds before the search.
    public let total: Int
    /// Nil while the store's history is readable; otherwise why it is not, or `""` when the
    /// snapshot carries no history at all.
    public let unavailable: String?

    public init(snapshot: CroisquesseinSnapshot, project: String? = nil, search: String? = nil) {
        self.project = project
        let history = snapshot.results
        unavailable = history == nil ? "" : history?.failure
        let all = (history?.results ?? []).enumerated()
            .filter { project == nil || $0.element.repository == project }
            .sorted { lhs, rhs in
                lhs.element.startedAt != rhs.element.startedAt
                    ? lhs.element.startedAt > rhs.element.startedAt : lhs.offset > rhs.offset
            }
            .map { _, result in
                let row = snapshot.queue.items.first { $0.id == result.item }
                return Row(id: Navigation.resultKey(result.execution), result: result,
                           number: row?.shownID ?? result.item, title: row?.title)
            }
        total = all.count
        let terms = (search ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        rows = all.filter { row in
            let fields = [row.number, row.result.item, row.title ?? "", row.result.repository ?? ""]
            return terms.allSatisfy { term in
                fields.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
    }
}

/// One result in the inspector (S-137): the attempt a result row names, or the newest attempt at
/// an item that has left the queue, with every attempt at that item and where each leads next.
/// When nothing was saved it says so, with the item's history, rather than showing another row.
public struct ResultDetailModel: Equatable, Sendable {
    /// The item's queue key, or nil when a result key names an attempt the store no longer holds.
    public let item: String?
    public let repository: String?
    public let number: String
    /// The item's title while the queue holds it.
    public let title: String?
    public let inQueue: Bool
    /// The attempt shown, or nil when its evidence is unavailable.
    public let result: ItemResult?
    /// Every attempt at the item, newest first.
    public let attempts: [ItemResult]
    /// Nil while history is readable; otherwise why not (`""` with no history at all).
    public let unavailable: String?

    /// The detail for `selection`: a result key's attempt, or an item key the queue no longer
    /// holds. Nil for nothing selected and for a row still in the queue, which the item inspector
    /// shows.
    public init?(snapshot: CroisquesseinSnapshot, selection: String?) {
        guard let selection else { return nil }
        let history = snapshot.results
        unavailable = history == nil ? "" : history?.failure
        let shown: ItemResult?
        let key: String?
        if let execution = Navigation.execution(in: selection) {
            shown = history?.result(execution: execution)
            key = shown?.item
        } else {
            guard !snapshot.queue.items.contains(where: { $0.id == selection }) else { return nil }
            key = selection
            shown = history?.results(item: selection).first
        }
        let place = shown?.repository
        result = shown
        item = key
        repository = place
        let row = key.flatMap { key in snapshot.queue.items.first { $0.id == key } }
        inQueue = row != nil
        title = row?.title
        number = row?.shownID ?? key ?? ""
        attempts = key.map { history?.results(item: $0, repository: place) ?? [] } ?? []
    }

    /// What the shown attempt came to; nil when none was saved.
    public var state: ResultState? { result?.state }

    /// Where the result leads next; its history when none was saved.
    public var destination: ResultDestination { state.map(ResultDestination.init) ?? .history }

    /// The header's one primary action: the destination's, or the history where the destination
    /// is the item's own page and the queue no longer holds it. None when there is no item to name.
    public var primary: ResultAction? {
        guard item != nil else { return nil }
        switch destination {
        case .itemLanding, .itemBlockers: return inQueue ? .openItem : .history
        case .projectResults: return .results
        case .inboxAcceptance, .decisionsQuestion: return .inbox
        case .sessionsAttempt: return .sessions
        case .itemResult, .activityAttempt, .history: return .history
        }
    }

    /// The selection key of each other attempt at the item, in the order shown.
    public var otherAttempts: [ItemResult] { attempts.filter { $0.execution != result?.execution } }
}

/// How Activity links a logged decision to the attempt it speaks of (S-137): a decision in the
/// run of an attempt at its item, or an outcome decision after one. Nil when the store holds none.
public enum ActivityResultLink {
    public static func result(for decision: LoggedDecision, in history: ResultHistory?) -> ItemResult? {
        guard let history else { return nil }
        let repository = decision.repository.isEmpty ? nil : decision.repository
        let inRun = history.results(item: decision.item, repository: repository).contains { $0.run == decision.run }
        guard inRun || decision.kind == .outcome else { return nil }
        return history.result(run: decision.run, item: decision.item, repository: repository, at: decision.at)
    }
}

// MARK: Views

/// The Results filter's list: each attempt by number, title or key, its attempt number, state and
/// when it ended. Plain stacks in a capture; a selectable list in the window.
struct ResultsList: View {
    let model: ProjectResultsModel
    let selection: Binding<String?>
    let selected: String?
    let projects: [String]
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reason = model.unavailable {
                ResultsUnavailable(reason: reason)
            } else if model.rows.isEmpty {
                ResultsEmpty(searched: model.total > 0)
            } else if drawsForCapture {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.rows) { row in
                        ResultRow(row: row, showsProject: model.project == nil, projects: projects,
                                  selected: row.id == selected)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(WorkspaceStrings.text("workspace.results"))
                Spacer(minLength: 0)
            } else {
                List(model.rows, selection: selection) { row in
                    ResultRow(row: row, showsProject: model.project == nil, projects: projects, selected: false)
                        .id(row.id)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(WorkspaceStrings.text("workspace.results"))
            }
            Text(WorkspaceStrings.resultCount(model.rows.count))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .padding(.top, 10)
                .frame(height: ProjectsView.footerHeight, alignment: .leading)
        }
    }
}

private struct ResultRow: View {
    let row: ProjectResultsModel.Row
    let showsProject: Bool
    let projects: [String]
    let selected: Bool

    var body: some View {
        let state = row.result.state
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: row.title ?? row.result.item)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
            HStack(spacing: 10) {
                if row.inQueue {
                    Text(verbatim: row.number)
                        .monospacedDigit()
                }
                if showsProject, let repository = row.result.repository {
                    Text(verbatim: ProjectName.short(repository, among: projects))
                }
                Text(WorkspaceStrings.attempt(row.result.attempt))
                ResultStateLabel(state: state)
                Text(verbatim: ResultTime.text(row.result.endedAt))
                    .monospacedDigit()
            }
            .typeStyle(.detail)
            .foregroundStyle(Palette.textSecondary)
            .lineLimit(1)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? AnyShapeStyle(Palette.raised) : AnyShapeStyle(Color.clear),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(WorkspaceStrings.resultRow(row))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A state's symbol, in its role, beside its word: never colour alone.
struct ResultStateLabel: View {
    let state: ResultState

    var body: some View {
        Label {
            Text(WorkspaceStrings.resultState(state))
        } icon: {
            Image(systemName: ResultStyle.symbol(state))
                .foregroundStyle(ResultStyle.role(state))
        }
    }
}

/// A result's symbol and colour role.
enum ResultStyle {
    static func status(_ state: ResultState) -> StatusRole {
        switch state {
        case .outcome(.landed): .landed
        case .outcome(.built): .built
        case .outcome(.queued), .outcome(.pullRequest), .outcome(.held): .waiting
        case .outcome(.blocked), .outcome(.deferred), .outcome(.escalated): .attention
        case .outcome(.failed): .failed
        case .parked, .withdrawn, .stopped, .unknown: .attention
        }
    }

    static func role(_ state: ResultState) -> PaletteRole { status(state).role }

    static func symbol(_ state: ResultState) -> String {
        switch state {
        case .outcome(.landed): StatusRole.landed.symbol
        case .outcome(.built): StatusRole.built.symbol
        case .outcome(.queued): "clock.fill"
        case .outcome(.pullRequest): "arrow.triangle.pull"
        case .outcome(.held): "pause.circle.fill"
        case .outcome(.blocked): "link.circle.fill"
        case .outcome(.deferred): "questionmark.circle.fill"
        case .outcome(.escalated): "arrow.up.circle.fill"
        case .outcome(.failed): StatusRole.failed.symbol
        case .parked: "parkingsign.circle.fill"
        case .withdrawn: "arrow.uturn.backward.circle.fill"
        case .stopped: "stop.circle.fill"
        case .unknown: "questionmark.square.dashed"
        }
    }
}

/// A result's times, to the second in UTC and the same in every locale, as Activity shows them.
enum ResultTime {
    static func text(_ date: Date) -> String {
        date.formatted(.iso8601).replacingOccurrences(of: "T", with: " ")
    }
}

/// What a result's buttons do in the window. Empty in a capture, where nothing is pressed.
struct ResultHandlers {
    var perform: (ResultAction) -> Void = { _ in }
    var open: (ItemResult) -> Void = { _ in }
}

/// The inspector for a stored result (S-137): the item's number and state with its one primary
/// action, where the result leads next, the worker's report apart from any landing check, the
/// recorded step, the evidence kept, and every attempt at the item, each opening on its own.
struct ResultInspector: View {
    let model: ResultDetailModel
    var back: (() -> Void)?
    /// Back's words when it returns somewhere other than the list (S-163), such as along a trace.
    var backTitle: String?
    var handlers = ResultHandlers()
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        Group {
            if drawsForCapture {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
            } else {
                ScrollView(.vertical) {
                    content
                        .textSelection(.enabled)
                }
            }
        }
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WorkspaceStrings.resultInspector(model.number))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let back {
                Button(action: back) {
                    Label(backTitle ?? WorkspaceStrings.text("workspace.inspector.back"), systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .keyboardShortcut("[", modifiers: .command)
            }
            header
            Text(verbatim: model.title ?? model.item ?? WorkspaceStrings.text("workspace.result.attempt.gone"))
                .font(.system(size: TypeScale.body + 4, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Label(WorkspaceStrings.text(model.inQueue ? "workspace.result.inQueue" : "workspace.result.removed"),
                  systemImage: model.inQueue ? "tray.full" : "tray")
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            if let result = model.result {
                nextStep(result)
                details(result)
            } else {
                missing
            }
            if model.result != nil, model.primary != .history, model.item != nil {
                historyLink
            }
            if !model.attempts.isEmpty {
                attempts
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(verbatim: model.number)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(Palette.textSecondary)
            if let state = model.state {
                ResultStateLabel(state: state)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
            }
            Spacer(minLength: 8)
            if let primary = model.primary {
                Button {
                    handlers.perform(primary)
                } label: {
                    Label(WorkspaceStrings.resultAction(primary), systemImage: Self.symbol(primary))
                        .lineLimit(1)
                }
                .buttonStyle(ResultActionStyle())
                .fixedSize()
            }
        }
    }

    static func symbol(_ action: ResultAction) -> String {
        switch action {
        case .openItem: "arrow.right.circle"
        case .results: "list.bullet.rectangle"
        case .inbox: "tray"
        case .sessions: "terminal"
        case .history: "clock.arrow.circlepath"
        }
    }

    /// Where the result leads and what happens next, in a callout.
    private func nextStep(_ result: ItemResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(WorkspaceStrings.resultDestination(model.destination))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            Text(WorkspaceStrings.resultNext(result))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let check = result.landingCheck {
                Label(WorkspaceStrings.text("workspace.result.check.\(check.rawValue)"),
                      systemImage: check == .confirmed ? StatusRole.landed.symbol : StatusRole.attention.symbol)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// The attempt's identity and evidence, then the step as logged.
    private func details(_ result: ItemResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(WorkspaceStrings.text("workspace.result.evidence"))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Group {
                Text(WorkspaceStrings.resultAttemptLine(result))
                Text(WorkspaceStrings.resultReported(result))
                if let reason = result.reason {
                    Text(verbatim: reason)
                        .foregroundStyle(Palette.textSecondary)
                }
                if let evidence = result.evidence {
                    Text(verbatim: evidence)
                        .monospaced()
                        .foregroundStyle(Palette.textSecondary)
                } else {
                    Text(WorkspaceStrings.text("workspace.result.evidence.none"))
                }
                if !result.missing.isEmpty {
                    Text(WorkspaceStrings.resultMissing(result.missing))
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .typeStyle(.detail)
            .foregroundStyle(Palette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Nothing saved for the item: say so, and why history is unavailable when it is.
    private var missing: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(model.item.map { WorkspaceStrings.resultMissingTitle($0) }
                     ?? WorkspaceStrings.text("workspace.result.attempt.gone"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: ResultStyle.symbol(.unknown))
                    .foregroundStyle(StatusRole.attention.role)
            }
            .typeStyle(.body)
            Text(WorkspaceStrings.text(model.unavailable == nil ? "workspace.result.missing.detail"
                                       : "workspace.results.unavailable"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let reason = model.unavailable, !reason.isEmpty {
                Text(verbatim: reason)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var historyLink: some View {
        Button {
            handlers.perform(.history)
        } label: {
            Label(WorkspaceStrings.resultAction(.history), systemImage: Self.symbol(.history))
        }
        .buttonStyle(.plain)
        .font(.callout.weight(.semibold))
        .foregroundStyle(Color.accentColor)
    }

    /// Every attempt at the item, the shown one marked, each opening on its own.
    private var attempts: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(WorkspaceStrings.attempts(model.attempts.count))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.attempts) { attempt in
                let shown = attempt.execution == model.result?.execution
                Button {
                    handlers.open(attempt)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: shown ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(shown ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Palette.textSecondary))
                        Text(WorkspaceStrings.attempt(attempt.attempt))
                            .fontWeight(shown ? .semibold : .regular)
                        ResultStateLabel(state: attempt.state)
                        Text(verbatim: ResultTime.text(attempt.endedAt))
                            .monospacedDigit()
                            .foregroundStyle(Palette.textSecondary)
                        Spacer(minLength: 0)
                    }
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textPrimary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(WorkspaceStrings.attemptLink(attempt))
                .accessibilityAddTraits(shown ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// History could not be read: say so, with why, never an empty list that reads as no results.
private struct ResultsUnavailable: View {
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(WorkspaceStrings.text("workspace.results.unavailable"), systemImage: StatusRole.attention.symbol)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            if !reason.isEmpty {
                Text(verbatim: reason)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ResultsEmpty: View {
    /// Whether a search hid every result, rather than there being none.
    let searched: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(WorkspaceStrings.text(searched ? "workspace.matches.none" : "workspace.results.empty"))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            if !searched {
                Text(WorkspaceStrings.text("workspace.results.empty.detail"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// A result's primary action, drawn without an AppKit backing view so captures show it.
struct ResultActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

// MARK: Strings

extension WorkspaceStrings {
    /// Every key the Results filter and result inspector read, for the locale checks.
    public static let resultKeys: [String] = [
        "workspace.results", "workspace.results.count", "workspace.results.attempts", "workspace.results.empty",
        "workspace.results.empty.detail", "workspace.results.unavailable", "workspace.results.show",
        "workspace.result.attempt", "workspace.result.attempt.line", "workspace.result.attempt.gone",
        "workspace.result.inQueue", "workspace.result.removed", "workspace.result.evidence",
        "workspace.result.evidence.none", "workspace.result.missing", "workspace.result.missing.detail",
        "workspace.result.notRecorded", "workspace.result.reported", "workspace.result.reported.none",
        "workspace.result.inspector", "workspace.result.row", "workspace.result.attemptLink",
        "workspace.result.view",
    ] + ResultState.all.flatMap { ["workspace.result.state.\($0.name)", "workspace.result.next.\($0.name)"] }
        + ResultDestination.allCases.map { "workspace.result.where.\($0.rawValue)" }
        + ResultLandingCheck.allCases.map { "workspace.result.check.\($0.rawValue)" }
        + ["openItem", "results", "inbox", "sessions", "history"].map { "workspace.result.action.\($0)" }

    /// "No results", "1 result", "4 results".
    public static func resultCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.results.count", bundle: bundle), locale: locale, count)
    }

    /// "No attempts", "1 attempt", "2 attempts".
    public static func attempts(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.results.attempts", bundle: bundle), locale: locale, count)
    }

    /// "Attempt 2".
    public static func attempt(_ number: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.result.attempt", bundle: bundle), locale: locale, number)
    }

    /// A state's word: "Landed", "Pull request", "Stopped", "Evidence missing".
    public static func resultState(_ state: ResultState, bundle: Bundle? = nil) -> String {
        text("workspace.result.state.\(state.name)", bundle: bundle)
    }

    /// Where a result leads: "Item → Landing".
    public static func resultDestination(_ destination: ResultDestination, bundle: Bundle? = nil) -> String {
        text("workspace.result.where.\(destination.rawValue)", bundle: bundle)
    }

    /// What happens next, naming the question a deferral waits on or the pull request followed.
    public static func resultNext(_ result: ItemResult, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        let format = text("workspace.result.next.\(result.state.name)", bundle: bundle)
        switch result.state {
        case .outcome(.deferred):
            return String(format: format, locale: locale, result.decision ?? "—")
        case .outcome(.pullRequest):
            return String(format: format, locale: locale, result.pullRequest.map { "#\($0)" } ?? "—")
        case .stopped:
            return String(format: format, locale: locale, result.exit)
        default:
            return format
        }
    }

    public static func resultAction(_ action: ResultAction, bundle: Bundle? = nil) -> String {
        text("workspace.result.action.\(action.rawValue)", bundle: bundle)
    }

    /// "Attempt 2 · single · run-20261217T090000Z · ended 2026-12-17 09:20:00Z".
    public static func resultAttemptLine(_ result: ItemResult, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.result.attempt.line", bundle: bundle), locale: locale,
               result.attempt, result.stage, result.run, ResultTime.text(result.endedAt))
    }

    /// "Worker reported: landed", or that it reported nothing.
    public static func resultReported(_ result: ItemResult, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let reported = result.reported else { return text("workspace.result.reported.none", bundle: bundle) }
        return String(format: text("workspace.result.reported", bundle: bundle), locale: locale,
                      resultState(.outcome(reported), bundle: bundle))
    }

    /// "Not recorded: receipt, outcome".
    public static func resultMissing(_ fields: [String], bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.result.notRecorded", bundle: bundle), locale: locale,
               fields.joined(separator: ", "))
    }

    /// "No saved result for alpha/S-120".
    public static func resultMissingTitle(_ item: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.result.missing", bundle: bundle), locale: locale, item)
    }

    /// The inspector's spoken name: "Result for S-120".
    public static func resultInspector(_ number: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.result.inspector", bundle: bundle), locale: locale, number)
    }

    /// A result row's spoken name: "S-120, attempt 2, Landed".
    public static func resultRow(
        _ row: ProjectResultsModel.Row, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        String(format: text("workspace.result.row", bundle: bundle), locale: locale,
               row.number, row.result.attempt, resultState(row.result.state, bundle: bundle))
    }

    /// An attempt link's spoken name: "Open attempt 1, Failed".
    public static func attemptLink(_ result: ItemResult, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.result.attemptLink", bundle: bundle), locale: locale,
               result.attempt, resultState(result.state, bundle: bundle))
    }
}
