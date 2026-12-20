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

/// Projects' Results filter (S-137): the open project's stored attempts, newest first, each keyed
/// by execution, so two attempts at one item stay apart and neither needs its row in the queue.
/// S-178 draws them as one row per item in its repository (`groups`), each opening its newest
/// attempt and expanding to the earlier ones. Searching narrows them; nothing here changes
/// dispatch order.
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
                let row = Self.queueRow(item: result.item, repository: result.repository, in: snapshot.queue.items,
                                        history: history?.results ?? [])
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
        var order: [String] = []
        var byGroup: [String: [Row]] = [:]
        for row in rows {
            let key = Self.groupKey(repository: row.result.repository, item: row.result.item)
            if byGroup[key] == nil { order.append(key) }
            byGroup[key, default: []].append(row)
        }
        groups = order.map { Group(id: $0, attempts: byGroup[$0] ?? []) }
    }

    /// The queue row a stored attempt names (S-178): the same key in the same repository. An attempt
    /// recorded without a repository matches only a key that neither the queue nor the history
    /// holds in two repositories, so a duplicate number elsewhere never lends its title.
    static func queueRow(
        item: String, repository: String?, in items: [QueueItem], history: [ItemResult] = []
    ) -> QueueItem? {
        let same = items.filter { $0.id == item }
        if let repository { return same.first { $0.repository == repository } }
        let places = Set(same.map(\.repository) + history.filter { $0.item == item }.compactMap(\.repository))
        return same.count == 1 && places.count == 1 ? same.first : nil
    }

    // MARK: Groups (S-178)

    /// One project item's attempts (S-178), the newest first: the list's one row per item, which
    /// opens the newest attempt and expands to every earlier one, each opening on its own.
    public struct Group: Identifiable, Equatable, Sendable {
        /// The item's repository and queue key, so the same key in two repositories stays apart.
        public let id: String
        /// Newest first; never empty.
        public let attempts: [Row]
        public var latest: Row { attempts[0] }
        /// Every attempt but the newest, newest first.
        public var earlier: [Row] { Array(attempts.dropFirst()) }
        public var count: Int { attempts.count }
        public var item: String { latest.result.item }
        public var repository: String? { latest.result.repository }
        public var number: String { latest.number }
        /// The last title the queue gave the item, while it holds it; nil once it has left.
        public var title: String? { attempts.lazy.compactMap(\.title).first }
        /// Whether `key` names one of the group's attempts.
        public func holds(_ key: String?) -> Bool { attempts.contains { $0.id == key } }
    }

    /// One drawn line of the grouped list: an item's row, which is its newest attempt, or one of
    /// its earlier attempts under it.
    public struct Line: Identifiable, Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case item, attempt }
        public let kind: Kind
        public let row: Row
        public let group: Group
        /// For an item's row, whether its earlier attempts are drawn under it.
        public let expanded: Bool
        /// The selection key of the attempt this line opens.
        public var id: String { row.id }
    }

    /// Every item, newest attempt first, after the search.
    public let groups: [Group]

    static func groupKey(repository: String?, item: String) -> String { "\(repository ?? "")\u{1F}\(item)" }

    /// The group whose attempt `key` names, if any.
    public func group(holding key: String?) -> Group? { groups.first { $0.holds(key) } }

    /// Whether `group` draws its earlier attempts: opened by the person, or holding the selection,
    /// so an attempt a link opened is always visible where it belongs.
    public func isExpanded(_ group: Group, expanded: Set<String>, selection: String?) -> Bool {
        group.count > 1 && (expanded.contains(group.id) || group.earlier.contains { $0.id == selection })
    }

    /// The lines drawn, top to bottom, for the groups the person opened and the one holding `selection`.
    public func lines(expanded: Set<String>, selection: String?) -> [Line] {
        groups.flatMap { group -> [Line] in
            let open = isExpanded(group, expanded: expanded, selection: selection)
            let head = Line(kind: .item, row: group.latest, group: group, expanded: open)
            return [head] + (open ? group.earlier.map { Line(kind: .attempt, row: $0, group: group, expanded: false) } : [])
        }
    }

    /// The selection after closing `group`: an earlier attempt it hid moves to the item's row, as an
    /// outline does; any other selection stays.
    public func selection(collapsing group: Group, from selection: String?) -> String? {
        group.earlier.contains { $0.id == selection } ? group.latest.id : selection
    }
}

/// Who takes a stored attempt's next step (S-178), beside why it stopped where it did.
public enum ResultActor: String, Equatable, Sendable, CaseIterable {
    case you, croisquessein, mergeQueue, nobody

    public init(_ result: ItemResult) {
        switch result.state {
        case .outcome(.landed): self = result.landingCheck == .confirmed ? .nobody : .croisquessein
        case .outcome(.queued): self = .mergeQueue
        case .outcome(.held), .outcome(.blocked): self = .croisquessein
        case .outcome(.pullRequest), .outcome(.built), .outcome(.deferred), .outcome(.escalated), .outcome(.failed),
             .parked, .withdrawn, .stopped, .unknown:
            self = .you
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
        let row = key.flatMap {
            ProjectResultsModel.queueRow(item: $0, repository: place, in: snapshot.queue.items,
                                         history: history?.results ?? [])
        }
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

    /// Who acts next on the shown attempt; nil when none was saved.
    public var actor: ResultActor? { result.map(ResultActor.init) }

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

/// The Results filter's list (S-178): one row per item with its last known title, latest outcome,
/// local end time and attempt count, which opens the newest attempt; its earlier attempts open
/// under it, each on its own. Plain stacks in a capture; a selectable list in the window, where
/// Right Arrow opens the selected item's earlier attempts and Left Arrow closes them.
struct ResultsList: View {
    let model: ProjectResultsModel
    let selection: Binding<String?>
    let selected: String?
    let projects: [String]
    @Environment(\.drawsForCapture) private var drawsForCapture
    /// The items whose earlier attempts the person opened.
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reason = model.unavailable {
                ResultsUnavailable(reason: reason)
            } else if model.rows.isEmpty {
                ResultsEmpty(searched: model.total > 0)
            } else if drawsForCapture {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.lines(expanded: expanded, selection: selected)) { line in
                        ResultLine(line: line, showsProject: model.project == nil, projects: projects,
                                   selected: line.id == selected, toggle: nil)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(WorkspaceStrings.text("workspace.results"))
                Spacer(minLength: 0)
            } else {
                List(model.lines(expanded: expanded, selection: selection.wrappedValue), selection: selection) { line in
                    ResultLine(line: line, showsProject: model.project == nil, projects: projects, selected: false,
                               toggle: { toggle(line.group) })
                        .id(line.id)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(WorkspaceStrings.text("workspace.results"))
                .onKeyPress(.rightArrow) { arrow(open: true) }
                .onKeyPress(.leftArrow) { arrow(open: false) }
            }
            Text(PolishFollowupStrings.totals(items: model.groups.count, attempts: model.rows.count))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .padding(.top, 10)
                .frame(height: ProjectsView.footerHeight, alignment: .leading)
        }
    }

    /// Opens or closes `group`'s earlier attempts; closing moves a hidden selection to the item's row.
    private func toggle(_ group: ProjectResultsModel.Group) {
        let current = selection.wrappedValue
        if model.isExpanded(group, expanded: expanded, selection: current) {
            expanded.remove(group.id)
            let next = model.selection(collapsing: group, from: current)
            if next != current { selection.wrappedValue = next }
        } else {
            expanded.insert(group.id)
        }
    }

    /// Right Arrow opens the selected item's earlier attempts, Left Arrow closes them, as in an outline.
    private func arrow(open: Bool) -> KeyPress.Result {
        let current = selection.wrappedValue
        guard let group = model.group(holding: current), group.count > 1 else { return .ignored }
        guard model.isExpanded(group, expanded: expanded, selection: current) != open else { return .ignored }
        toggle(group)
        return .handled
    }
}

/// One line of the grouped list: an item's row, or one earlier attempt indented under it.
private struct ResultLine: View {
    let line: ProjectResultsModel.Line
    let showsProject: Bool
    let projects: [String]
    let selected: Bool
    /// Opens or closes the item's earlier attempts; nil in a capture, where nothing is pressed.
    let toggle: (() -> Void)?
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.timeZone) private var timeZone

    /// The reader's zone; UTC in a capture, which must draw the same everywhere.
    private var zone: TimeZone { drawsForCapture ? ResultTime.utc : timeZone }

    static let disclosureWidth: CGFloat = 16

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            switch line.kind {
            case .item:
                disclosure
                itemRow
            case .attempt:
                // Under the item's title, one step further in, so the attempt reads as its child.
                Color.clear.frame(width: Self.disclosureWidth + 20, height: 1)
                attemptRow
            }
        }
        .padding(.vertical, line.kind == .item ? 6 : 3)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? AnyShapeStyle(Palette.raised) : AnyShapeStyle(Color.clear),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .probedRow(line.id)
        .probedFrame("result.\(line.id)")
    }

    private var project: String? {
        guard showsProject, let repository = line.row.result.repository else { return nil }
        return ProjectName.short(repository, among: projects)
    }

    @ViewBuilder private var disclosure: some View {
        let group = line.group
        if group.count > 1 {
            let chevron = Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
                .rotationEffect(.degrees(line.expanded ? 90 : 0))
                .frame(width: Self.disclosureWidth)
            if let toggle {
                Button(action: toggle) { chevron.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(PolishFollowupStrings.disclosure(open: line.expanded, earlier: group.count - 1))
            } else {
                chevron.accessibilityHidden(true)
            }
        } else {
            Color.clear.frame(width: Self.disclosureWidth, height: 1)
        }
    }

    private var itemRow: some View {
        let group = line.group
        let result = group.latest.result
        return VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: group.title ?? group.item)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    identity
                    outcome(result)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) { identity }
                    HStack(spacing: 10) { outcome(result) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) { identity }
                    HStack(spacing: 10) { state(result) }
                    HStack(spacing: 10) { when(result) }
                }
            }
            .typeStyle(.detail)
            .foregroundStyle(Palette.textSecondary)
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(PolishFollowupStrings.groupRow(group, project: project, timeZone: zone))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The item's number while titled, and its project across all projects.
    @ViewBuilder private var identity: some View {
        if line.group.title != nil {
            Text(verbatim: line.group.number)
                .monospacedDigit()
        }
        if let project {
            Text(verbatim: project)
        }
    }

    /// The latest outcome, its attempt, when it ended and how many attempts there are.
    @ViewBuilder private func outcome(_ result: ItemResult) -> some View {
        state(result)
        when(result)
    }

    @ViewBuilder private func state(_ result: ItemResult) -> some View {
        ResultStateLabel(state: result.state)
            .foregroundStyle(Palette.textPrimary)
        Text(WorkspaceStrings.attempt(result.attempt))
    }

    @ViewBuilder private func when(_ result: ItemResult) -> some View {
        Text(verbatim: ResultTime.local(result.endedAt, timeZone: zone))
            .monospacedDigit()
        if line.group.count > 1 {
            Text(WorkspaceStrings.attempts(line.group.count))
        }
    }

    private var attemptRow: some View {
        let result = line.row.result
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Text(WorkspaceStrings.attempt(result.attempt))
                    .foregroundStyle(Palette.textPrimary)
                ResultStateLabel(state: result.state)
                    .foregroundStyle(Palette.textPrimary)
                Text(verbatim: ResultTime.local(result.endedAt, timeZone: zone))
                    .monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Text(WorkspaceStrings.attempt(result.attempt))
                        .foregroundStyle(Palette.textPrimary)
                    ResultStateLabel(state: result.state)
                        .foregroundStyle(Palette.textPrimary)
                }
                Text(verbatim: ResultTime.local(result.endedAt, timeZone: zone))
                    .monospacedDigit()
            }
        }
        .typeStyle(.detail)
        .foregroundStyle(Palette.textSecondary)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(PolishFollowupStrings.attemptLink(result, number: line.group.number, timeZone: zone))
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

    static let utc = TimeZone(identifier: "UTC") ?? .gmt

    /// When a result ended, in the reader's locale and time zone (S-178): "17 Dec 2026, 08:45".
    /// The raw UTC time stays in the inspector's evidence.
    static func local(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var calendar = locale.calendar
        calendar.timeZone = timeZone
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale,
                                               calendar: calendar, timeZone: timeZone))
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
    /// Whether a capture draws the evidence open (S-178).
    @Environment(\.captureEvidence) private var captureEvidence
    /// Whether the person opened the technical evidence (S-178).
    @State private var showsEvidence = false
    @Environment(\.timeZone) private var timeZone

    /// The reader's zone; UTC in a capture, which must draw the same everywhere.
    private var zone: TimeZone { drawsForCapture ? ResultTime.utc : timeZone }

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
                .probedFrame("result.back")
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
                Text(PolishFollowupStrings.ended(result, timeZone: zone))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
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

    /// The number and state beside the one primary action; where the width cannot hold all
    /// three, the action moves below rather than clipping the state (S-178).
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                identity
                Spacer(minLength: 8)
                primaryButton
            }
            VStack(alignment: .leading, spacing: 8) {
                identity
                primaryButton
            }
        }
    }

    private var identity: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(verbatim: model.number)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(Palette.textSecondary)
                .fixedSize()
            if let state = model.state {
                ResultStateLabel(state: state)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder private var primaryButton: some View {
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
            // S-178: why it stopped here, as recorded, and who takes the next step.
            if let reason = result.reason {
                Text(PolishFollowupStrings.why(reason))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actor = model.actor {
                Label(PolishFollowupStrings.actor(actor), systemImage: PolishFollowupStrings.symbol(actor))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

    /// The attempt's technical evidence behind a disclosure (S-178): the worker's report, run, stage
    /// and execution, the raw UTC times, the evidence path and any fields the capture missed.
    private func details(_ result: ItemResult) -> some View {
        let open = drawsForCapture ? captureEvidence : showsEvidence
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { showsEvidence.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(Palette.textSecondary)
                    Text(WorkspaceStrings.text("workspace.result.evidence"))
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(WorkspaceStrings.text("workspace.result.evidence"))
            .accessibilityValue(PolishFollowupStrings.text(open ? "followup.result.evidence.open"
                                                           : "followup.result.evidence.closed"))
            .accessibilityAddTraits(.isHeader)
            .probedFrame("result.evidence")
            if open {
                Group {
                    Text(WorkspaceStrings.resultReported(result))
                    Text(WorkspaceStrings.resultAttemptLine(result))
                    Text(PolishFollowupStrings.started(result))
                    Text(PolishFollowupStrings.execution(result))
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
                .padding(.leading, 17)
                .probedFrame("result.evidence.detail")
            }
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
                        Text(verbatim: ResultTime.local(attempt.endedAt, timeZone: zone))
                            .monospacedDigit()
                            .foregroundStyle(Palette.textSecondary)
                        Spacer(minLength: 0)
                    }
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textPrimary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PolishFollowupStrings.attemptLink(attempt, number: model.number, timeZone: zone))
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

// MARK: Follow-up strings (S-178)

private struct CaptureEvidenceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether a capture draws a result's evidence open (S-178); the window opens it on request.
    var captureEvidence: Bool {
        get { self[CaptureEvidenceKey.self] }
        set { self[CaptureEvidenceKey.self] = newValue }
    }
}

/// Strings in the `PolishFollowup` table, `Resources/PolishFollowup.xcstrings` (S-178).
public enum PolishFollowupStrings {
    public static let table = "PolishFollowup"
    public static let keys = [
        "followup.results.items", "followup.results.totals", "followup.result.group", "followup.result.attemptLink",
        "followup.result.ended", "followup.result.started", "followup.result.execution", "followup.result.why",
        "followup.result.expand", "followup.result.collapse", "followup.result.evidence.open",
        "followup.result.evidence.closed",
    ] + ResultActor.allCases.map { "followup.result.actor.\($0.rawValue)" }
        // S-179's Activity timeline, S-180's Metrics traces, S-181's Inbox recovery, S-182's Sessions
        // states and S-183's compact Decisions share the lane's table.
        + ActivityTimelineStrings.keys + MetricsTraceStrings.keys + InboxRecoveryStrings.keys
        + SessionStateStrings.keys + DecisionsCompactStrings.keys

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// The list's footer: "3 items · 4 attempts".
    public static func totals(items: Int, attempts: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("followup.results.totals", bundle: bundle), locale: locale,
               String(format: text("followup.results.items", bundle: bundle), locale: locale, items),
               WorkspaceStrings.attempts(attempts, bundle: bundle, locale: locale))
    }

    /// An item row's spoken name: its number, title and project where shown, else its key and
    /// project, then the latest attempt's number, outcome and local end time, and the count.
    public static func groupRow(
        _ group: ProjectResultsModel.Group, project: String?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        let name = (group.title.map { [group.number, $0] } ?? [group.item]) + (project.map { [$0] } ?? [])
        let latest = group.latest.result
        return String(format: text("followup.result.group", bundle: bundle), locale: locale,
                      name.joined(separator: ", "), latest.attempt,
                      WorkspaceStrings.resultState(latest.state, bundle: bundle),
                      ResultTime.local(latest.endedAt, locale: locale, timeZone: timeZone),
                      WorkspaceStrings.attempts(group.count, bundle: bundle, locale: locale))
    }

    /// A link to one execution: "Open S-120 attempt 1, Failed, ended 16 Dec 2026, 08:40".
    public static func attemptLink(
        _ result: ItemResult, number: String, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        String(format: text("followup.result.attemptLink", bundle: bundle), locale: locale, number, result.attempt,
               WorkspaceStrings.resultState(result.state, bundle: bundle),
               ResultTime.local(result.endedAt, locale: locale, timeZone: timeZone))
    }

    /// "Attempt 2 · ended 17 Dec 2026, 07:45", in local time.
    public static func ended(
        _ result: ItemResult, bundle: Bundle? = nil, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        String(format: text("followup.result.ended", bundle: bundle), locale: locale, result.attempt,
               ResultTime.local(result.endedAt, locale: locale, timeZone: timeZone))
    }

    /// "Started 2026-12-17 07:00:00Z", raw, for the evidence.
    public static func started(_ result: ItemResult, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("followup.result.started", bundle: bundle), locale: locale, ResultTime.text(result.startedAt))
    }

    /// "Execution 00000000-…", for the evidence.
    public static func execution(_ result: ItemResult, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("followup.result.execution", bundle: bundle), locale: locale, result.execution)
    }

    /// "Why: tracker-only change kept for the v1.4.0 milestone", the recorded reason.
    public static func why(_ reason: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("followup.result.why", bundle: bundle), locale: locale, reason)
    }

    /// Who takes the next step: "Next: you".
    public static func actor(_ actor: ResultActor, bundle: Bundle? = nil) -> String {
        text("followup.result.actor.\(actor.rawValue)", bundle: bundle)
    }

    static func symbol(_ actor: ResultActor) -> String {
        switch actor {
        case .you: "person.fill"
        case .croisquessein: "gearshape.fill"
        case .mergeQueue: "arrow.triangle.merge"
        case .nobody: StatusRole.landed.symbol
        }
    }

    /// An item row's disclosure: "Show 1 earlier attempt", "Hide 2 earlier attempts".
    public static func disclosure(open: Bool, earlier: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text(open ? "followup.result.collapse" : "followup.result.expand", bundle: bundle),
               locale: locale, earlier)
    }
}
