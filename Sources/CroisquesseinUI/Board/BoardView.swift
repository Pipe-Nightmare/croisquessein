import CroisquesseinKit
import SwiftUI
import CroisquesseinRemote

/// The board: the queue as columns by class and lane, each card coloured by tier with its status,
/// and the hovered item's dependency lines. Built from the snapshot's queue and its item journeys.
///
/// A capture has no pointer, so `capture --focus <item>` stands in for the hovered item. In the
/// window the columns scroll; in a capture they are plain stacks, which `ImageRenderer` draws.
public struct BoardView: View {
    let allowsMutations: Bool
    private let queue: QueueState
    private let now: Date?
    private let journeys: [String: JourneyState]?
    /// The landing follows (B-27); the remote board has none.
    private let landing: LandingState?
    @State private var hovered: String?
    @Environment(\.focusedItem) private var captureFocus
    @Environment(\.drawsForCapture) private var drawsForCapture

    public init(snapshot: CroisquesseinSnapshot) {
        allowsMutations = true
        queue = snapshot.queue
        now = snapshot.now
        journeys = snapshot.journeys
        landing = snapshot.landing
    }

    init(remote: RemoteBoardState) {
        allowsMutations = false
        queue = remote.displayQueue
        now = remote.now
        journeys = remote.displayJourneys
        landing = nil
    }

    public var body: some View {
        let model = BoardViewModel(
            queue: queue, now: now, focus: hovered ?? captureFocus, journeys: journeys, landing: landing)
        VStack(alignment: .leading, spacing: BoardLayout.sectionGap) {
            BoardHeader(model: model)
            if let stale = model.staleMark {
                StaleBanner(mark: stale)
            }
            if let empty = model.emptyState {
                BoardEmpty(state: empty)
            } else if drawsForCapture {
                BoardColumns(model: model, allowsMutations: allowsMutations, hovered: $hovered, items: queue.items)
            } else {
                ScrollView([.horizontal, .vertical]) {
                    BoardColumns(model: model, allowsMutations: allowsMutations, hovered: $hovered, items: queue.items)
                        .padding(.leading, DependencyRoute.sameColumnBow)
                }
            }
        }
        .padding(BoardLayout.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }
}

/// The board's spacing, in points.
enum BoardLayout {
    static let margin: CGFloat = 28
    static let sectionGap: CGFloat = 18
    static let columnWidth: CGFloat = 188
    static let columnGap: CGFloat = 14
    static let cardGap: CGFloat = 10
}

private struct BoardHeader: View {
    let model: BoardViewModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(BoardStrings.string("board.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            Text(BoardStrings.itemCount(model.itemCount))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 20)
            ForEach(model.statusCounts) { entry in
                HStack(spacing: 6) {
                    StatusLine(status: entry.status)
                    Text(verbatim: "\(entry.count)")
                        .typeStyle(.body)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A queue kept after its command failed: its age and why, on the raised level, never hidden.
private struct StaleBanner: View {
    let mark: BoardStaleMark

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: StatusRole.attention.symbol)
                .font(.system(size: TypeScale.body + 2, weight: .semibold))
                .foregroundStyle(StatusRole.attention.role)
            Text(BoardStrings.stale(age: mark.age))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            Text(verbatim: mark.failure)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The columns, and the focused item's lines beneath them, so a line that crosses a column
/// passes behind its cards instead of across their text. The landed place is the last column: a
/// confirmed landing's card travels into it from its own column and settles once, on S-05's
/// landing curve at the environment's `motionPhase` (S-47).
private struct BoardColumns: View {
    let model: BoardViewModel
    let allowsMutations: Bool
    @Binding var hovered: String?
    /// The queue's rows, for the repository a card's review names (S-139).
    var items: [QueueItem] = []
    @Environment(\.motionPhase) private var phase

    var body: some View {
        HStack(alignment: .top, spacing: BoardLayout.columnGap) {
            ForEach(model.columns) { column in
                VStack(alignment: .leading, spacing: BoardLayout.cardGap) {
                    ColumnHeader(column: column)
                    ForEach(cards(in: column), id: \.slot) { entry in
                        if entry.isOpen {
                            // The slot a landing card left, held open until it rests.
                            ItemCard(card: entry.card, emphasis: .none).hidden()
                        } else {
                            card(entry.card)
                        }
                    }
                }
                .frame(width: BoardLayout.columnWidth, alignment: .topLeading)
                // A card on its way to the landed place passes over the columns before it.
                .zIndex(column.isLanded ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .backgroundPreferenceValue(CardBoundsKey.self) { anchors in
            GeometryReader { proxy in
                if let focus = model.focus, let card = model.card(focus) {
                    DependencyLines(lines: model.lines, frames: anchors.mapValues { proxy[$0] }, role: card.tierRole)
                }
            }
        }
    }

    /// A column's cards, with the open slot of each landing still on its way out of it.
    private func cards(in column: BoardColumn) -> [(slot: String, card: BoardCard, isOpen: Bool)] {
        var entries = column.cards.map { (slot: $0.id, card: $0, isOpen: false) }
        guard phase < 1 else { return entries }
        for move in model.landings {
            guard let origin = move.origin, origin.column == column.id, let card = model.card(move.item) else { continue }
            entries.insert((slot: "open-\(move.item)", card: card, isOpen: true), at: min(origin.index, entries.count))
        }
        return entries
    }

    private func card(_ card: BoardCard) -> some View {
        let content = ItemCard(card: card, emphasis: model.emphasis(of: card.id))
        return Group {
            if allowsMutations {
                content.draggableItem(card.id)
                    .boardActions(card.id, repository: items.first { $0.id == card.id }?.repository)
            } else {
                content
            }
        }
            .offset(x: offset(card.id))
            .anchorPreference(key: CardBoundsKey.self, value: .bounds) { [card.id: $0] }
            .onHover { inside in
                if inside {
                    hovered = card.id
                } else if hovered == card.id {
                    hovered = nil
                }
            }
    }

    /// The card's offset from its place: only a confirmed landing's card moves.
    private func offset(_ id: String) -> CGFloat {
        guard let move = model.landing(id) else { return 0 }
        return CGFloat(move.offset(at: phase, pitch: Double(BoardLayout.columnWidth + BoardLayout.columnGap)))
    }
}

private struct ColumnHeader: View {
    let column: BoardColumn

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(column.isLanded ? BoardStrings.landedColumn() : BoardStrings.className(column.itemClass))
                    .typeStyle(.body)
                    .fontWeight(.bold)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(verbatim: "\(column.cards.count)")
                    .typeStyle(.body)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textSecondary)
            }
            Text(verbatim: column.lane)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
    }
}

/// The board with no items: what the queue's state means, in one line.
private struct BoardEmpty: View {
    let state: BoardEmptyState

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.split.3x1")
                .font(.system(size: TypeScale.numeral, weight: .regular))
                .foregroundStyle(Palette.textSecondary)
            Text(BoardStrings.string("board.empty.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            Text(BoardStrings.string(state.messageKey))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
            if case .failed(let why) = state, !why.isEmpty {
                Text(verbatim: why)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: 460)
        .surface(.surface, padding: 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Projects' ranked list (S-130): every queue row in the service's dispatch order, numbered by
/// rank, with how many there are, how many are ready and how many wait. With a project open
/// (S-131) it holds that repository's rows alone, each keeping its rank in the whole queue.
///
/// S-132: a search and filters narrow what it shows and a sort reorders it, for display only. The
/// counts, the ranks and the service's next dispatch never change with them, and the rows come
/// in pages sized to the space.
public struct ProjectsListModel: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        /// The row's place in dispatch order, from 1.
        public let rank: Int
        /// The queue key, which selection, scroll and every jump use.
        public let id: String
        /// What the row shows: the project's own number, or the queue key when it gives none.
        public let number: String
        public let repository: String
        public let title: String
        public let lane: String
        public let status: BoardStatus
        /// The release the row belongs to (S-132).
        public let version: String
        /// The row's work kind, its class (S-132).
        public let kind: QueueItem.ItemClass
    }

    /// The open project's repository, or nil for all projects.
    public let project: String?
    /// Every repository the queue names, in queue order: the projects the picker offers.
    public let projects: [String]
    /// In queue order, which is dispatch order: the list never re-sorts it.
    public let rows: [Row]
    /// Rows nothing holds back.
    public let ready: Int
    /// Rows that wait on an open item or an unruled decision.
    public let waiting: Int
    public let staleMark: BoardStaleMark?
    public let emptyState: BoardEmptyState?
    /// The search, filters and sort the list is shown with (S-132).
    public let query: WorkQuery
    /// The rows the query lets through, in its sort: what the list draws, page by page.
    public let shown: [Row]
    /// The row the service dispatches next, from its own order, when it is in this list. No
    /// search, filter, sort or page moves it.
    public let next: Row?

    public init(snapshot: CroisquesseinSnapshot, project: String? = nil, query: WorkQuery = WorkQuery()) {
        let board = BoardViewModel(queue: snapshot.queue, now: snapshot.now, journeys: snapshot.journeys, landing: snapshot.landing)
        var seen: Set<String> = []
        projects = snapshot.queue.items.map(\.repository).filter { seen.insert($0).inserted }
        self.project = project
        rows = snapshot.queue.items.enumerated().compactMap { index, item in
            guard project == nil || item.repository == project else { return nil }
            return Row(rank: index + 1, id: item.id, number: item.shownID, repository: item.repository,
                       title: item.title, lane: item.lane, status: board.card(item.id)?.status ?? .eligible,
                       version: item.version, kind: item.itemClass)
        }
        self.query = query
        shown = query.sort.ordered(rows.filter(query.matches))
        let rows = rows
        next = snapshot.queue.nextItem.flatMap { item in rows.first { $0.id == item.id } }
        ready = rows.filter { $0.status == .eligible }.count
        waiting = rows.filter { $0.status == .waitingOnItem || $0.status == .waitingOnDecision }.count
        staleMark = board.staleMark
        emptyState = board.emptyState
    }

    public var total: Int { rows.count }
    /// The rows the search names exactly but the filters hide (S-168), or nil for none.
    public var hiddenMatches: HiddenMatches? { HiddenMatches(rows: rows, query: query) }

    /// The lanes, versions, states and work kinds among the list's rows, in dispatch order: what
    /// each filter offers. A filter's own value stays on offer even when no row has it.
    public func options(_ dimension: WorkFilters.Dimension) -> [String] {
        var seen: Set<String> = []
        let values = rows.map { row -> String in
            switch dimension {
            case .lane: row.lane
            case .version: row.version
            case .state: row.status.rawValue
            case .kind: String(row.kind.rawValue)
            }
        }
        return (values + [query.filters.value(dimension)].compactMap { $0 }).filter { seen.insert($0).inserted }
    }

    /// The shown rows' page `index`, `size` rows to a page; an index past either end gives the
    /// nearest page.
    public func page(_ index: Int, size: Int) -> WorkPage {
        WorkPage.of(shown, index: index, size: size)
    }

    /// The page holding the row keyed `id` among the shown rows, or nil when it is not shown.
    public func pageIndex(of id: String?, size: Int) -> Int? {
        guard let id, let place = shown.firstIndex(where: { $0.id == id }) else { return nil }
        return place / max(1, size)
    }

    /// Where the list scrolls on return: the remembered top row while the queue still holds it,
    /// wherever a refresh has moved it, else the selected row, else nowhere in particular.
    public func scrollTarget(for place: ProjectPlace) -> String? {
        [place.scrollAnchor, place.selection].compactMap { $0 }.first { key in shown.contains { $0.id == key } }
    }

    /// The top row among those on screen, by queue key: the anchor to remember.
    public func topRow(among visible: Set<String>) -> String? {
        shown.first { visible.contains($0.id) }?.id
    }

    /// The repository holding `item` anywhere in the queue, for a jump to a row in another project.
    public static func project(of item: String, in snapshot: CroisquesseinSnapshot) -> String? {
        snapshot.queue.items.first { $0.id == item }?.repository
    }
}

/// A project's short name: the repository's last part, or the whole repository when another one
/// among `all` ends the same way. Never used as a key.
public enum ProjectName {
    public static func short(_ repository: String, among all: [String] = []) -> String {
        let last = repository.split(separator: "/").last.map(String.init) ?? repository
        let clashes = all.contains { $0 != repository && $0.split(separator: "/").last.map(String.init) == last }
        return clashes || last.isEmpty ? repository : last
    }
}

/// What Projects' inspector shows for the window's selection (S-167). Only a target the open tab
/// visibly holds, or one the user explicitly followed or opened by a link, brings its detail and
/// actions. A selection the tab does not show is still remembered, but supplies nothing: the
/// inspector names it and offers the way back to it, so no action or keyboard default ever
/// reaches an item the user cannot see.
public enum ProjectsInspection: Equatable, Sendable {
    /// A queue row, with its detail and actions.
    case item(String, linked: Bool)
    /// A stored attempt, or a row that has left the queue: its saved result (S-137).
    case result(String, linked: Bool)
    /// A selection this tab does not show.
    case hidden(Hidden)
    /// Nothing selected here: how to choose something on this tab.
    case prompt(Prompt)

    /// A remembered selection this tab does not show, and why.
    public struct Hidden: Equatable, Sendable {
        public enum Reason: Equatable, Sendable {
            /// The queue or Results holds it, but the search or filters hide it.
            case narrowed
            /// Lanes or Roadmap does not draw it: not a lane's or release's next item, or not in
            /// the opened one's rows.
            case tab(ProjectTab)
            /// A queue row while the Results filter shows attempts.
            case results
            /// A queue row on another page of the list (S-168), from 1.
            case page(Int)
        }
        /// The selection's key, never shown.
        public let key: String
        /// The project's own number, or the queue key when it gives none.
        public let number: String
        /// The project's short name where the list shows every project, else nil.
        public let project: String?
        public let reason: Reason
    }

    /// The tab, or the Results filter, a prompt asks the user to choose in.
    public enum Prompt: Equatable, Sendable {
        case queue, lanes, roadmap, results
    }

    /// The target for `selection` in `list`, on the place's tab or Results filter.
    ///
    /// - `tracing`: the selection is a followed prerequisite or result (S-134, S-163), which the
    ///   inspector shows, labelled by Back to the row it left, wherever it sits.
    /// - `opened`: the target an explicit link opened (`Navigation.opened`), shown labelled even
    ///   where the search or filters hide it, on the queue or in Results.
    /// - `lane`, `release`: the lane or release opened from Lanes or Roadmap, if any.
    /// - `count`: the count whose rows the opened lane or release lists (S-184), nil for all.
    public init(
        snapshot: CroisquesseinSnapshot, list: ProjectsListModel, place: ProjectPlace, selection: String?,
        tracing: Bool = false, opened: String? = nil, lane: LaneKey? = nil, release: ReleaseKey? = nil,
        count: OpenCount? = nil, page: (index: Int, size: Int)? = nil
    ) {
        let results = place.results == true
        guard let selection else {
            self = .prompt(results ? .results : Self.prompt(place.tab))
            return
        }
        let queued = snapshot.queue.items.first { $0.id == selection }
        let isResult = Navigation.execution(in: selection) != nil
        if tracing {
            self = queued == nil ? .result(selection, linked: false) : .item(selection, linked: false)
            return
        }
        let linked = opened == selection
        if results {
            if isResult {
                let rows = ProjectResultsModel(snapshot: snapshot, project: list.project, search: place.search).rows
                if rows.contains(where: { $0.id == selection }) || linked {
                    self = .result(selection, linked: linked && !rows.contains { $0.id == selection })
                } else {
                    self = Self.hidden(selection, number: Self.attemptNumber(selection, in: snapshot), project: nil,
                                       reason: .narrowed)
                }
            } else if let queued {
                self = Self.hidden(queued, list: list, reason: .results)
            } else {
                // A row that has left the queue: its saved outcome is a result.
                self = .result(selection, linked: false)
            }
            return
        }
        guard !isResult else {
            // An attempt belongs to Results; the queue's tabs have no row to show for it.
            self = .prompt(Self.prompt(place.tab))
            return
        }
        guard let queued else {
            // A row that has left the queue keeps its saved outcome on the queue (S-137); Lanes
            // and Roadmap only draw rows the queue holds.
            self = place.tab == .queue ? .result(selection, linked: false) : .prompt(Self.prompt(place.tab))
            return
        }
        let shown: Bool
        switch place.tab {
        case .queue:
            shown = list.shown.contains { $0.id == selection }
            if !shown, linked {
                self = .item(selection, linked: true)
                return
            }
            // S-168: a row the open page does not hold, left there by Next or Previous.
            if shown, let page, let held = list.pageIndex(of: selection, size: page.size), held != page.index {
                self = Self.hidden(queued, list: list, reason: .page(held + 1))
                return
            }
        case .lanes:
            let lanes = ProjectLanesModel(list: list, queue: snapshot.queue)
            if let opened = lanes.group(lane) {
                // S-184: an opened count lists only its rows.
                shown = opened.totals.rows(count).contains { $0.id == selection }
            } else {
                shown = lanes.groups.contains { $0.next?.id == selection }
            }
        case .roadmap:
            let roadmap = ProjectRoadmapModel(list: list, queue: snapshot.queue)
            if let opened = roadmap.group(release) {
                shown = opened.totals.rows(count).contains { $0.id == selection } || opened.next?.id == selection
            } else {
                shown = roadmap.groups.contains { $0.next?.id == selection }
            }
        }
        self = shown ? .item(selection, linked: false)
            : Self.hidden(queued, list: list, reason: place.tab == .queue ? .narrowed : .tab(place.tab))
    }

    private static func prompt(_ tab: ProjectTab) -> Prompt {
        switch tab {
        case .queue: .queue
        case .lanes: .lanes
        case .roadmap: .roadmap
        }
    }

    private static func hidden(_ item: QueueItem, list: ProjectsListModel, reason: Hidden.Reason) -> Self {
        hidden(item.id, number: item.shownID,
               project: list.project == nil ? ProjectName.short(item.repository, among: list.projects) : nil, reason: reason)
    }

    private static func hidden(_ key: String, number: String, project: String?, reason: Hidden.Reason) -> Self {
        .hidden(Hidden(key: key, number: number, project: project, reason: reason))
    }

    /// An attempt's item number, for naming a hidden result.
    private static func attemptNumber(_ key: String, in snapshot: CroisquesseinSnapshot) -> String {
        guard let execution = Navigation.execution(in: key), let result = snapshot.results?.result(execution: execution) else {
            return key
        }
        return snapshot.queue.items.first { $0.id == result.item }?.shownID ?? result.item
    }

    /// The selection the inspector shows with its detail, or nil for a hidden selection or none.
    public var shown: String? {
        switch self {
        case let .item(key, _), let .result(key, _): key
        case .hidden, .prompt: nil
        }
    }

    /// Whether a link opened the target outside the current search and filters.
    public var isLinked: Bool {
        switch self {
        case let .item(_, linked), let .result(_, linked): linked
        case .hidden, .prompt: false
        }
    }
}

/// Projects (S-130): the ranked queue under a header with its counts and Work project, the action
/// that holds idle run setup now that the toolbar stays clear. One selection binding, the
/// window's `Navigation.item`, takes both pointer clicks and the list's arrow keys. In a capture
/// the rows are plain stacks and `--focus` stands in for the selected row.
///
/// S-131: a picker opens one project or all of them and a pin keeps the project below Projects in
/// the sidebar. The list returns to the project's selected row and top row, by queue key.
///
/// S-133: the selected row's whole item opens in an inspector beside the list, near 1.38 to 1 with
/// a 17-point gutter; below 270 points of inspector it replaces the list, with Back to list.
///
/// S-135: an underlined Queue / Lanes strip below the header. Lanes groups the rows by repository
/// and declared lane, each with its owner, counts and next eligible item; opening one lists its
/// rows, and Back to lanes returns with the search and filters as they were.
public struct ProjectsView: View {
    private let snapshot: CroisquesseinSnapshot
    private let ledger: LedgerState
    @State private var showsRunSetup = false
    @State private var visible: Set<String> = []
    @State private var restoring = true
    @State private var pageIndex = 0
    @State private var pageSize = 8
    /// The tallest row drawn at `measuredWidth` (S-168), which sets how many rows a page holds.
    @State private var tallestRow: CGFloat = 0
    @State private var measuredWidth: CGFloat = 0
    /// The pager's height as last drawn (B-39): taller than `footerHeight` once the next line moves
    /// above the pager, which leaves the page fewer rows.
    @State private var drawnFooter: CGFloat = 0
    /// The page's height inside its margins as last drawn (S-192), which says whether it is compact.
    @State private var pageHeight: CGFloat = 0
    /// In the narrow layout, the selection the user went back to the list at (S-133, S-163); nil
    /// while the detail is shown. Choosing another row opens its detail again.
    @State private var listedAt: String??
    /// Set by Back in the narrow layout: the list takes the keyboard focus once it is drawn again.
    @State private var focusesList = false
    @FocusState private var listFocused: Bool
    /// The opened release's page of open rows (S-163): its rows are paged like the queue's.
    @State private var releasePage = 0
    /// S-139: the single local start under review, from Work this item or a row's menu.
    @State private var review: DispatchReviewRequest?
    /// The lane opened from the Lanes tab (S-135), or nil for every lane.
    @State private var openLane: LaneKey?
    /// The release opened from the Roadmap tab (S-136), or nil for every release.
    @State private var openRelease: ReleaseKey?
    /// S-184: the count whose rows the opened lane or release lists, or nil for all of them.
    @State private var openCount: OpenCount?
    /// S-184: the recorded slice state the opened release lists, or nil for every slice.
    @State private var openSlices: SliceRecord.State?
    /// S-184: set when a tab, lane or release is opened, so the inspector shows its summary until
    /// the user chooses an item; any choice of item clears it.
    @State private var summarising = false
    @FocusState private var searchFocused: Bool
    @Environment(\.navigation) private var navigation
    @Environment(\.captureMemory) private var captureMemory
    @Environment(\.capturePage) private var capturePage
    @Environment(\.focusedItem) private var captureFocus
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.workspaceStatus) private var status
    @Environment(\.runControlModel) private var runControl
    @Environment(\.boardActions) private var boardActions
    @Environment(\.captureTrace) private var captureTrace
    @Environment(\.captureResultReturn) private var captureResultReturn
    @Environment(\.captureListing) private var captureListing
    @Environment(\.captureLane) private var captureLane
    @Environment(\.captureRelease) private var captureRelease
    @Environment(\.captureLinked) private var captureLinked
    @Environment(\.captureSummary) private var captureSummary
    @Environment(\.captureCount) private var captureCount
    @Environment(\.captureSlices) private var captureSlices

    public init(snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
        ledger = snapshot.ledger
    }

    /// The work a run started here may take (S-140): the open project, narrowed to the opened lane
    /// or release, and to the lane, version and kind filters. Search, the state filter and sort only
    /// change what the list shows, so they never narrow or widen it. All projects select nothing.
    public static func runScope(
        project: String?, filters: WorkFilters, lane: LaneKey? = nil, release: ReleaseKey? = nil
    ) -> RunScope? {
        guard let project else { return nil }
        return RunScope(
            repository: project, version: (release?.repository == project ? release?.version : nil) ?? filters.version,
            lane: (lane?.repository == project ? lane?.lane : nil) ?? filters.lane, workType: filters.kind)
    }

    /// The rows the window knows a selected run would not take: one a session is running, one whose
    /// latest result the run does not retry (parked, or settled otherwise) and one the board shows
    /// in its landing.
    public static func unavailable(in snapshot: CroisquesseinSnapshot) -> [String: RunReview.Unavailable] {
        let board = BoardViewModel(queue: snapshot.queue, now: snapshot.now, journeys: snapshot.journeys, landing: snapshot.landing)
        let latest = Dictionary((snapshot.results?.results ?? []).sorted { $0.endedAt < $1.endedAt }
            .map { ("\($0.repository ?? "")\u{0}\($0.item)", $0) }, uniquingKeysWith: { _, last in last })
        let running = Set(snapshot.sessions.running.map(\.item))
        var rows: [String: RunReview.Unavailable] = [:]
        for item in snapshot.queue.items {
            if running.contains(item.id) {
                rows[item.id] = .running
            } else if let result = latest["\(item.repository)\u{0}\(item.id)"] ?? latest["\u{0}\(item.id)"],
                      let step = result.step, !UnattendedRun.retries(step: step, outcome: result.reported) {
                rows[item.id] = step == .parked ? .parked : .settled
            } else {
                switch board.card(item.id)?.status {
                case .running: rows[item.id] = .running
                case .parked: rows[item.id] = .parked
                case .built, .landingUnconfirmed, .landingPending, .landed, .queued, .held, .gating, .landing:
                    rows[item.id] = .settled
                case .eligible, .waitingOnItem, .waitingOnDecision, .rejected, nil: break
                }
            }
        }
        return rows
    }

    /// The header action's words: Work lane, Work release, Work selection or Work project.
    static func workLabel(_ scope: RunScope?) -> String {
        guard let scope, scope.narrows else { return "workspace.workProject" }
        if scope.version == nil, scope.workType == nil { return "workspace.workLane" }
        if scope.lane == nil, scope.workType == nil { return "workspace.workRelease" }
        return "workspace.workSelection"
    }

    /// The header action's words. S-169: while a trace shows a followed item, Work project names the
    /// open project it reviews, so it cannot be read as the followed item's.
    static func workTitle(_ scope: RunScope?, project: String?, projects: [String], tracing: Bool,
                          bundle: Bundle? = nil) -> String {
        let label = workLabel(scope)
        if tracing, label == "workspace.workProject", let project {
            return PolishProjectsStrings.workProject(ProjectName.short(project, among: projects), bundle: bundle)
        }
        return WorkspaceStrings.text(label, bundle: bundle)
    }

    /// Whether Work project can open run setup: never once a refresh has failed, and in the window
    /// only with a run control behind it.
    static func canWorkProject(status: WorkspaceStatus?, hasRunControl: Bool, capture: Bool) -> Bool {
        (status?.writesEnabled ?? true) && (hasRunControl || capture)
    }

    /// The height one row takes in the list, in points, until the list has measured its rows: a
    /// one-line title's row and the gap below it (S-168).
    static let rowPitch: CGFloat = 59
    /// The list's inset above its first row, less the gap the last row does not need (S-168).
    static let listInset: CGFloat = 6
    /// The pager's line below the list: its least height, one line high.
    static let footerHeight: CGFloat = 44

    /// How many rows a page holds in `height` points of list and pager, each `pitch` points: as many
    /// as are wholly visible, at least one (S-168). The range in the pager counts no row it cuts.
    /// B-39: `footer` is the pager's drawn height, never taken as less than `footerHeight`, so a
    /// next line stacked above the pager takes its rows from the page.
    static func pageSize(for height: CGFloat, pitch: CGFloat = rowPitch, footer: CGFloat = footerHeight) -> Int {
        max(1, Int((height - max(footerHeight, footer) - listInset) / max(1, pitch)))
    }
    /// The pitch to page by once rows at this width have been measured (S-168): the tallest row seen
    /// and the gap below it, never less than a one-line row's. A title that wraps to two lines makes
    /// every page shorter rather than letting a row fall below the pager.
    static func pitch(tallestRow: CGFloat) -> CGFloat {
        max(rowPitch, (tallestRow + rowGap).rounded(.up))
    }
    /// The list's gap between rows.
    static let rowGap: CGFloat = 8

    // MARK: Compact height (S-192)

    /// Below this page height the page is compact: the filters fold into one menu beside the
    /// search, the gaps between header, tabs, find bar and list close up and the bottom margin
    /// narrows, so a 900 × 450 window shows three short rows rather than one.
    static let compactHeight: CGFloat = 520
    /// The gap between the header, the tabs, the find bar and the list.
    static func sectionGap(compact: Bool) -> CGFloat { compact ? 6 : 17 }
    /// The page's margin below the pager.
    static func bottomMargin(compact: Bool) -> CGFloat { compact ? 12 : PageLayout.margin }
    /// Whether a page `height` points high, inside its margins, is compact. Zero is not yet drawn.
    static func isCompact(height: CGFloat) -> Bool { height > 0 && height < compactHeight }

    /// Where an arrow key from `selected` goes when it crosses the edge of its page (S-192): the
    /// next page's first row going down from the page's last, or the previous page's last row going
    /// up from its first, with that page. Nil inside a page, where the list moves the selection
    /// itself, and at either end of the shown rows.
    static func step(from selected: String?, down: Bool, in shown: [String], size: Int) -> (item: String, page: Int)? {
        let size = max(1, size)
        guard let selected, let place = shown.firstIndex(of: selected) else { return nil }
        let target = down ? place + 1 : place - 1
        guard shown.indices.contains(target), target / size != place / size else { return nil }
        return (shown[target], target / size)
    }

    /// Return in a search field (S-132): opens the first row shown, in whichever project holds it.
    /// All projects stay on all projects; nothing is dispatched. S-168: where nothing is shown and
    /// the filters hide the one row the search names exactly, it shows that row, as Show it does.
    static func openFirstMatch(_ model: ProjectsListModel, in navigation: Navigation?) {
        guard let first = model.shown.first else {
            if let hidden = model.hiddenMatches, hidden.rows.count == 1, let row = hidden.rows.first {
                showMatch(row, of: hidden, in: navigation)
            }
            return
        }
        navigation?.item = first.id
    }
    /// Show it (S-168): lifts the filters that hide `row`, keeping the search, and selects it. Back
    /// restores the filters and the row selected before.
    static func showMatch(_ row: ProjectsListModel.Row, of hidden: HiddenMatches, in navigation: Navigation?) {
        let filters = WorkFilters(names: navigation?.place.filters ?? [])
        navigation?.lift(filters.hiding(row), select: row.id)
    }
    /// A page after the queue refreshes (S-168): the one holding the row that was at the top of the
    /// page, wherever the refresh moved it; the same page when that row has gone.
    static func page(refreshing shown: [String], top: String?, at index: Int, size: Int) -> Int {
        guard let top, let place = shown.firstIndex(of: top) else { return index }
        return place / max(1, size)
    }

    private var memory: WorkspaceMemory { navigation?.memory ?? captureMemory ?? WorkspaceMemory() }
    private var place: ProjectPlace { memory.places[memory.placeKey] ?? ProjectPlace() }

    public var body: some View {
        let model = ProjectsListModel(snapshot: snapshot, project: memory.project, query: WorkQuery(place: place))
        let compact = Self.isCompact(height: pageHeight)
        VStack(alignment: .leading, spacing: Self.sectionGap(compact: compact)) {
            header(model)
                .probedFrame("header")
            tabStrip
                .probedFrame("tabs")
            if let stale = model.staleMark {
                StaleBanner(mark: stale)
                    .probedFrame("stale")
            }
            if let empty = model.emptyState {
                BoardEmpty(state: empty)
            } else {
                findBar(model, compact: compact)
                    .probedFrame("find")
                GeometryReader { proxy in
                    let selected = drawsForCapture ? (captureTrace ?? captureFocus ?? place.selection) : navigation?.item
                    // S-167: only what this tab visibly holds, or what was followed or linked,
                    // opens with its actions; any other selection is named with the way back to it.
                    let inspection = inspection(model, selected: selected)
                    // S-184: an opened tab, lane or release shows its summary until an item is chosen.
                    let summary = groupSummary(model, inspection: inspection)
                    let inspector = summary == nil ? ItemInspectorModel(snapshot: snapshot, item: inspection.shown) : nil
                    // S-137: a stored attempt, or a selected row that has left the queue, opens its
                    // saved result; the selection stays where it was rather than moving to row one.
                    let result = inspector == nil && summary == nil
                        ? ResultDetailModel(snapshot: snapshot, selection: inspection.shown) : nil
                    switch Self.columns(width: proxy.size.width, selection: selected,
                                        hasDetail: inspector != nil || result != nil,
                                        listedAt: drawsForCapture && captureListing ? .some(selected) : listedAt) {
                    case let .split(list, detail):
                        HStack(alignment: .top, spacing: Self.inspectorGutter) {
                            tabColumn(model)
                                .frame(width: list)
                            Group {
                                if let summary {
                                    GroupSummaryPanel(subject: summary, projects: model.projects,
                                                      showsProject: model.project == nil,
                                                      hidden: Self.hiddenByTab(inspection),
                                                      handlers: summaryHandlers)
                                } else {
                                    inspectorColumn(inspector, result: result, inspection: inspection,
                                                    projects: model.projects, back: nil)
                                }
                            }
                            .frame(width: detail)
                        }
                    case .detail:
                        // Too narrow for both: the detail replaces the list, with a way back to it
                        // that names the project it keeps (S-163).
                        inspectorColumn(inspector, result: result, inspection: inspection, projects: model.projects,
                                        back: drawsForCapture ? {} : { returnToList() })
                    case .list:
                        tabColumn(model)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
        .padding([.top, .horizontal], PageLayout.margin)
        .padding(.bottom, Self.bottomMargin(compact: compact))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
        .dispatchReview($review, projects: model.projects, snapshot: snapshot)
        .task(id: navigation?.item) {
            // A jump lands here before anyone knows whose row it is: open the project that holds
            // it, which then remembers it. A row the user selected is already remembered.
            if let page = model.pageIndex(of: navigation?.item, size: pageSize) { pageIndex = page }
            // A followed prerequisite (S-134) opens in the inspector alone: no project, page or
            // remembered row moves, so Back returns to exactly the row it left.
            guard let navigation, !navigation.isTracing, let item = navigation.item, navigation.place.selection != item,
                  let owner = ProjectsListModel.project(of: item, in: snapshot) else { return }
            navigation.reveal(item, in: owner)
        }
        .onChange(of: ListedRows(query: model.query, shown: model.shown.map(\.id))) { old, new in
            if old.query != new.query {
                // A new search, filter or sort starts on the selected row's page, else the first.
                pageIndex = model.pageIndex(of: navigation?.item, size: pageSize) ?? 0
            } else {
                // S-168: a refresh keeps the row that was at the top of the page in view.
                let start = pageIndex * max(1, pageSize)
                let top = old.shown.indices.contains(start) ? old.shown[start] : nil
                pageIndex = Self.page(refreshing: new.shown, top: top, at: pageIndex, size: pageSize)
            }
        }
        .onChange(of: navigation?.findRequests) { searchFocused = true }
        .onChange(of: openRelease) { releasePage = 0 }
        .onChange(of: openCount) { releasePage = 0 }
        // S-184: choosing an item, by click, key or link, ends a group's summary.
        .onChange(of: navigation?.item) { summarising = false }
        .onChange(of: memory.project) {
            openLane = nil
            openRelease = nil
            openCount = nil
            openSlices = nil
        }
    }

    /// Show it and Search all states for an exact number the filters hide (S-168).
    private func matchHandlers(_ hidden: HiddenMatches) -> HiddenMatchCallout.Handlers {
        let navigation = navigation
        return HiddenMatchCallout.Handlers(
            show: { Self.showMatch($0, of: hidden, in: navigation) },
            searchAll: { navigation?.lift(hidden.hiding) })
    }
    /// What the list shows, for telling a new query from a refresh of the same one (S-168).
    private struct ListedRows: Equatable {
        let query: WorkQuery
        let shown: [String]
    }
    // MARK: Queue, Lanes and Roadmap (S-135, S-136)

    /// The tab the open project shows, as its place remembers it.
    private var tab: ProjectTab { place.tab }

    /// The tabs drawn, in order.
    static let tabs: [ProjectTab] = [.queue, .lanes, .roadmap]

    /// Queue / Lanes / Roadmap, the open one underlined, above a fine rule. The choice is kept in
    /// the project's place; changing it closes an opened lane or release.
    private var tabStrip: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 24) {
                ForEach(Self.tabs, id: \.self) { item in
                    let selected = item == tab
                    Button {
                        openLane = nil
                        openRelease = nil
                        openCount = nil
                        openSlices = nil
                        summarising = item != .queue
                        navigation?.tab = item
                    } label: {
                        VStack(spacing: 7) {
                            Text(WorkspaceStrings.tab(item))
                                .typeStyle(.body)
                                .fontWeight(selected ? .semibold : .regular)
                                .foregroundStyle(selected ? Palette.textPrimary : Palette.textSecondary)
                            Capsule()
                                .fill(selected ? Color.accentColor : Color.clear)
                                .frame(height: 3)
                        }
                        .fixedSize()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            Divider()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WorkspaceStrings.text("workspace.tabs"))
    }

    @ViewBuilder private func tabColumn(_ model: ProjectsListModel) -> some View {
        if place.results == true {
            resultsColumn(model)
        } else {
            queueTabColumn(model)
        }
    }

    // MARK: Results (S-137)

    /// The Results filter's list: the open project's stored attempts, newest first, with the
    /// search applied. The selected result stays selected whatever the queue holds.
    private func resultsColumn(_ model: ProjectsListModel) -> some View {
        let results = ProjectResultsModel(snapshot: snapshot, project: memory.project, search: place.search)
        let held = HeldLandingGroups(snapshot: snapshot, project: memory.project)
        let navigation = navigation
        return VStack(alignment: .leading, spacing: 12) {
            // S-138: held tracker changes awaiting their combined landing, by project and milestone.
            if !held.groups.isEmpty {
                HeldGroupsCallout(model: held, projects: model.projects,
                                  openResult: drawsForCapture ? nil : { navigation?.open(result: $0, project: navigation?.project) })
            }
            ResultsList(model: results, selection: Self.selection(in: navigation, shown: Set(results.rows.map(\.id))),
                        selected: drawsForCapture ? (captureFocus ?? place.selection) : nil,
                        projects: model.projects)
        }
    }

    /// The Results filter's chip: on, the list holds the project's results; off, its queue.
    private var resultsChip: some View {
        let on = place.results == true
        let chip = ChipLabel(text: WorkspaceStrings.text("workspace.results"), symbol: "clock.arrow.circlepath",
                             active: on, opensMenu: false)
        return Group {
            if drawsForCapture {
                chip
            } else {
                Button {
                    navigation?.showsResults = !on
                } label: {
                    chip
                }
                .buttonStyle(.plain)
                .accessibilityLabel(WorkspaceStrings.text("workspace.results"))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// What a result inspector's buttons do: open the item, the project's results, Inbox,
    /// Sessions or the item's history, or another attempt at the item.
    private func resultHandlers(_ result: ResultDetailModel) -> ResultHandlers {
        guard !drawsForCapture, let navigation else { return ResultHandlers() }
        return ResultHandlers(
            perform: { action in
                switch action {
                case .openItem:
                    // S-163: from a followed result, the item is followed too, so Back still returns.
                    if let item = result.item, navigation.isTracing {
                        navigation.trace(to: item)
                    } else if let item = result.item {
                        navigation.showsResults = false; navigation.item = item
                    }
                case .results: navigation.showsResults = true
                case .inbox:
                    // A built result opens its own acceptance request (S-146); a question the Inbox.
                    if result.destination == .inboxAcceptance, let item = result.item {
                        navigation.open(request: "item:\(item)")
                    } else {
                        navigation.show("inbox")
                    }
                case .sessions: navigation.show(Navigation.sessions)
                case .history: if let item = result.item { navigation.openHistory(item: item) }
                }
            },
            open: { attempt in navigation.open(result: attempt.execution, project: navigation.project) })
    }

    @ViewBuilder private func queueTabColumn(_ model: ProjectsListModel) -> some View {
        switch tab {
        case .lanes: lanesColumn(model)
        case .roadmap: roadmapColumn(model)
        case .queue:
            // S-168: an exact number the filters hide is offered above the list, which keeps the
            // rest of the height for its pages.
            if let hidden = model.hiddenMatches {
                VStack(alignment: .leading, spacing: 10) {
                    HiddenMatchCallout(matches: hidden, filters: model.query.filters,
                                       projects: model.project == nil ? model.projects : nil,
                                       handlers: drawsForCapture ? nil : matchHandlers(hidden))
                    listColumn(model)
                }
            } else {
                listColumn(model)
            }
        }
    }

    /// Every release, or the opened one's slices and open rows with Back to roadmap. A release the
    /// filters or a refresh no longer hold shows every release again.
    private func roadmapColumn(_ model: ProjectsListModel) -> some View {
        let roadmap = ProjectRoadmapModel(list: model, queue: snapshot.queue)
        let opened = roadmap.group(drawsForCapture ? captureRelease : openRelease)
        let selected = drawsForCapture ? (captureFocus ?? place.selection) : navigation?.item
        let handlers = releaseHandlers
        return VStack(alignment: .leading, spacing: 12) {
            if let opened {
                Button {
                    openRelease = nil
                    openCount = nil
                    openSlices = nil
                } label: {
                    Label(WorkspaceStrings.text("workspace.release.back"), systemImage: "chevron.left")
                }
                .buttonStyle(WorkspaceQuietStyle())
                if drawsForCapture {
                    releaseDetail(opened, model: model, selected: selected, handlers: handlers)
                    Spacer(minLength: 0)
                } else {
                    ScrollView {
                        releaseDetail(opened, model: model, selected: selected, handlers: handlers)
                            .padding(.bottom, 12)
                    }
                }
            } else if roadmap.groups.isEmpty {
                noMatches
            } else {
                let content = VStack(alignment: .leading, spacing: 10) {
                    if !roadmap.coverage.isEmpty {
                        RoadmapCoverageCallout(gaps: roadmap.coverage, projects: model.projects)
                    }
                    ForEach(roadmap.groups) { group in
                        ReleaseCard(group: group, showsProject: model.project == nil, projects: model.projects,
                                    narrowed: model.query.narrows, selected: summaryShown ? nil : selected, opens: true,
                                    handlers: handlers)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(WorkspaceStrings.text("workspace.roadmap.list"))
                if drawsForCapture {
                    content
                    Spacer(minLength: 0)
                } else {
                    ScrollView {
                        content
                            .padding(.bottom, 12)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// An opened release: its card, its recorded slices by state, then its open rows, which select
    /// like the queue's.
    private func releaseDetail(
        _ group: ReleaseGroup, model: ProjectsListModel, selected: String?, handlers: ReleaseCardHandlers
    ) -> some View {
        let count = drawsForCapture ? captureCount : openCount
        let state = drawsForCapture ? captureSlices : openSlices
        let rows = group.totals.rows(count)
        let selected = summaryShown ? nil : selected
        return VStack(alignment: .leading, spacing: 12) {
            ReleaseCard(group: group, showsProject: model.project == nil, projects: model.projects,
                        narrowed: model.query.narrows, selected: selected, opens: false, handlers: handlers,
                        shown: .some(count), shownSlices: .some(state))
            if !group.slices.isEmpty {
                if group.slices(state).isEmpty, let state {
                    countEmpty(PolishProjectsStrings.slicesEmpty(state))
                } else {
                    ReleaseSliceList(slices: group.slices(state))
                }
            }
            if rows.isEmpty, let count {
                countEmpty(PolishProjectsStrings.countEmpty(count))
            }
            if !rows.isEmpty {
                // S-163: a release can hold thousands of open rows; draw one page of them, as the
                // queue does, starting on the selected row's page.
                let page = WorkPage.of(rows, index: drawsForCapture ? (capturePage ?? 0) : releasePage, size: pageSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text(WorkspaceStrings.queued(rows.count))
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                    ForEach(page.rows) { row in
                        Button {
                            handlers.select?(row.id)
                        } label: {
                            ProjectRow(row: row, showsProject: model.project == nil, projects: model.projects,
                                       selected: row.id == selected)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(row.id == selected ? .isSelected : [])
                    }
                    if page.count > 1 {
                        HStack(spacing: 12) {
                            Spacer(minLength: 0)
                            pageControls(page, compact: false) { releasePage = $0 }
                        }
                        .frame(minHeight: Self.footerHeight)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(WorkspaceStrings.releaseName(group.key))
            }
        }
    }

    /// Every lane, or the opened one's rows with Back to lanes. A lane the filters or a refresh no
    /// longer hold shows every lane again.
    private func lanesColumn(_ model: ProjectsListModel) -> some View {
        let lanes = ProjectLanesModel(list: model, queue: snapshot.queue)
        let opened = lanes.group(drawsForCapture ? captureLane : openLane)
        let selected = summaryShown ? nil : (drawsForCapture ? (captureFocus ?? place.selection) : navigation?.item)
        let handlers = laneHandlers
        let count = drawsForCapture ? captureCount : openCount
        return VStack(alignment: .leading, spacing: 12) {
            if let opened {
                Button {
                    openLane = nil
                    openCount = nil
                } label: {
                    Label(WorkspaceStrings.text("workspace.lane.back"), systemImage: "chevron.left")
                }
                .buttonStyle(WorkspaceQuietStyle())
                LaneCard(group: opened, showsProject: model.project == nil, projects: model.projects,
                         query: model.query, selected: selected, opens: false, handlers: handlers,
                         explained: lanes.explainedOnce(opened), shown: .some(count))
                if opened.totals.rows(count).isEmpty, let count {
                    countEmpty(PolishProjectsStrings.countEmpty(count))
                }
                laneRows(opened, rows: opened.totals.rows(count), model: model, selected: selected)
            } else if lanes.groups.isEmpty {
                noMatches
            } else {
                lanesOverview(lanes, model: model, selected: selected, handlers: handlers)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func lanesOverview(
        _ lanes: ProjectLanesModel, model: ProjectsListModel, selected: String?, handlers: LaneCardHandlers
    ) -> some View {
        let navigation = navigation
        let content = VStack(alignment: .leading, spacing: 10) {
            if !lanes.coverage.isEmpty {
                LaneCoverageCallout(gaps: lanes.coverage, projects: model.projects,
                                    setUp: drawsForCapture ? nil : { navigation?.follow(.workSource, link: "lanes.setUp") })
            }
            ForEach(lanes.groups) { group in
                LaneCard(group: group, showsProject: model.project == nil, projects: model.projects,
                         query: model.query, selected: selected, opens: true, handlers: handlers,
                         explained: lanes.explainedOnce(group))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WorkspaceStrings.text("workspace.lanes.list"))
        if drawsForCapture {
            content
            Spacer(minLength: 0)
        } else {
            ScrollView {
                content
                    .padding(.bottom, 12)
            }
        }
    }

    /// The opened lane's rows, which select like the queue's, in its own order. S-184: `rows` are the
    /// ones the opened count names, or all of them.
    @ViewBuilder private func laneRows(
        _ group: LaneGroup, rows: [ProjectsListModel.Row], model: ProjectsListModel, selected: String?
    ) -> some View {
        if rows.isEmpty {
            Spacer(minLength: 0)
        } else if drawsForCapture {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { row in
                    ProjectRow(row: row, showsProject: model.project == nil, projects: model.projects,
                               selected: row.id == selected)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(WorkspaceStrings.laneName(group.key))
            Spacer(minLength: 0)
        } else {
            List(rows, selection: memberSelection) { row in
                rowShortcuts(row, ProjectRow(row: row, showsProject: model.project == nil, projects: model.projects, selected: false))
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .accessibilityLabel(WorkspaceStrings.laneName(group.key))
        }
    }

    // MARK: Group summaries and counts (S-184)

    /// Whether the inspector shows the open tab's, lane's or release's summary rather than an item.
    private var summaryShown: Bool {
        guard place.results != true, tab != .queue else { return false }
        return drawsForCapture ? captureSummary : summarising
    }

    /// What a lane card does: open its lane, whole or at one count; choose an item; filter a kind.
    private var laneHandlers: LaneCardHandlers {
        guard !drawsForCapture else { return LaneCardHandlers() }
        let navigation = navigation
        return LaneCardHandlers(
            open: { openLane = $0; openCount = nil; summarising = true },
            select: { summarising = false; navigation?.item = $0 },
            kind: { navigation?.filter(.kind, $0.map { String($0.rawValue) }) },
            count: { openLane = $0; openCount = $1; summarising = true })
    }

    /// What a release card does: open its release, whole, at one count or at one slice state; choose an item.
    private var releaseHandlers: ReleaseCardHandlers {
        guard !drawsForCapture else { return ReleaseCardHandlers() }
        let navigation = navigation
        return ReleaseCardHandlers(
            open: { openRelease = $0; openCount = nil; openSlices = nil; summarising = true },
            select: { summarising = false; navigation?.item = $0 },
            count: { key, count in
                if openRelease != key { openSlices = nil }
                openRelease = key; openCount = count; summarising = true
            },
            slices: { key, state in
                if openRelease != key { openCount = nil }
                openRelease = key; openSlices = state; summarising = true
            })
    }

    /// What the summary's links do: the same as the cards', and the queue for every counted row.
    private var summaryHandlers: GroupSummaryPanel.Handlers {
        guard !drawsForCapture else { return GroupSummaryPanel.Handlers() }
        let navigation = navigation
        return GroupSummaryPanel.Handlers(
            lane: laneHandlers.count, release: releaseHandlers.count, slices: releaseHandlers.slices,
            queue: {
                openLane = nil
                openRelease = nil
                openCount = nil
                openSlices = nil
                navigation?.tab = .queue
            },
            show: { hidden in show(hidden) })
    }

    /// The opened lane's list selection. While its summary shows, the list highlights nothing, so
    /// choosing any row, the remembered one included, is a choice that opens it.
    private var memberSelection: Binding<String?> {
        let navigation = navigation
        let summary = summaryShown
        return Binding(get: { summary ? nil : navigation?.item }, set: { value in
            guard let value else { return }
            summarising = false
            navigation?.item = value
        })
    }

    /// Where an opened count names no row: says so, in place of the list.
    private func countEmpty(_ text: String) -> some View {
        Label(text, systemImage: "tray")
            .typeStyle(.body)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
            .probedFrame("count.empty")
    }

    /// The summary the inspector shows (S-184): the opened lane's or release's, else the tab's, while
    /// one was just opened and no item has been chosen, or while nothing this tab shows is selected.
    private func groupSummary(_ model: ProjectsListModel, inspection: ProjectsInspection) -> GroupSummaryPanel.Subject? {
        let tracing = drawsForCapture ? captureTrace != nil : navigation?.isTracing == true
        guard Self.showsSummary(tab: tab, results: place.results == true, tracing: tracing,
                                summarising: drawsForCapture ? captureSummary : summarising, inspection: inspection)
        else { return nil }
        if tab == .lanes {
            let lanes = ProjectLanesModel(list: model, queue: snapshot.queue)
            if let group = lanes.group(drawsForCapture ? captureLane : openLane) {
                return .lane(group, explained: lanes.explainedOnce(group))
            }
            return lanes.groups.isEmpty ? nil : .lanes(lanes)
        }
        let roadmap = ProjectRoadmapModel(list: model, queue: snapshot.queue)
        if let group = roadmap.group(drawsForCapture ? captureRelease : openRelease) { return .release(group) }
        return roadmap.groups.isEmpty ? nil : .roadmap(roadmap)
    }

    /// Whether the inspector shows a summary in place of an item (S-184): only on Lanes and Roadmap,
    /// never over Results or a followed trace; while a tab, lane or release has just been opened and
    /// no item chosen since, or while the tab draws nothing that is selected.
    static func showsSummary(
        tab: ProjectTab, results: Bool, tracing: Bool, summarising: Bool, inspection: ProjectsInspection
    ) -> Bool {
        guard !results, tab != .queue, !tracing else { return false }
        switch inspection {
        case .prompt: return true
        case .hidden: return summarising || hiddenByTab(inspection) != nil
        case .item, .result: return summarising
        }
    }

    /// A remembered selection the open Lanes or Roadmap tab does not draw, which the summary names.
    static func hiddenByTab(_ inspection: ProjectsInspection) -> ProjectsInspection.Hidden? {
        guard case let .hidden(hidden) = inspection, case .tab = hidden.reason else { return nil }
        return hidden
    }

    // MARK: List and inspector (S-133)

    /// The gap between the list and the inspector.
    static let inspectorGutter: CGFloat = 17
    /// The list's width to the inspector's.
    static let inspectorRatio: CGFloat = 1.38
    /// The narrowest the inspector may be beside the list.
    static let minimumInspector: CGFloat = 270

    /// The list's and the inspector's widths side by side in `width` points, near 1.38 to 1 with a
    /// 17-point gutter, or nil when the inspector would be narrower than 270 points.
    static func inspectorSplit(for width: CGFloat) -> (list: CGFloat, detail: CGFloat)? {
        let detail = ((width - inspectorGutter) / (inspectorRatio + 1)).rounded(.down)
        guard detail >= minimumInspector else { return nil }
        return (width - inspectorGutter - detail, detail)
    }

    /// What Projects draws below its header (S-133, S-163).
    enum Columns: Equatable {
        /// The list and the inspector side by side, at these widths.
        case split(list: CGFloat, detail: CGFloat)
        /// The narrow layout's list alone.
        case list
        /// The narrow layout's detail in place of the list, with Back to it.
        case detail
    }

    /// Side by side where both fit; otherwise the selection's detail in place of the list, until
    /// Back returns to the list at `listedAt`. Choosing another row then opens its detail again,
    /// so the list stays only while the selection is the one Back left on it.
    static func columns(width: CGFloat, selection: String?, hasDetail: Bool, listedAt: String??) -> Columns {
        if let widths = inspectorSplit(for: width) { return .split(list: widths.list, detail: widths.detail) }
        guard hasDetail, listedAt != .some(selection) else { return .list }
        return .detail
    }

    /// A new page size from the list's height (S-163): the page turns to wherever the selected row
    /// now falls, else keeps its first row in view, so a row found on a late page of a long queue
    /// is still the one drawn once the list knows how many rows it holds.
    ///
    /// S-168: only a selection on the page being resized pulls the page to it. One left on another
    /// page by Next or Previous does not, so the page keeps the row at its top.
    static func page(resizedFrom old: Int, to new: Int, at index: Int, selected: Int?) -> Int {
        guard old != new, new > 0 else { return index }
        let start = index * max(1, old)
        if let selected, selected >= start, selected < start + max(1, old) { return selected / new }
        return start / new
    }

    private func resize(to size: Int, _ model: ProjectsListModel) {
        guard size != pageSize else { return }
        let selected = navigation?.item.flatMap { item in model.shown.firstIndex { $0.id == item } }
        pageIndex = Self.page(resizedFrom: pageSize, to: size, at: pageIndex, selected: selected)
        pageSize = size
    }
    /// Records a drawn row's height at `width` (S-168): rows measured at another width start again
    /// from a one-line row.
    private func measured(_ height: CGFloat, width: CGFloat) {
        if width != measuredWidth {
            measuredWidth = width
            tallestRow = 0
        }
        if height > tallestRow { tallestRow = height }
    }

    /// The narrow layout's Back: the whole trace unwinds to the row the list was left from, in its
    /// project, and the list returns on that row's page with the keyboard focus on it.
    private func returnToList() {
        navigation?.returnToList()
        listedAt = .some(navigation?.item)
        focusesList = true
    }

    /// The ranked rows, page by page, with the pager below. S-168: a page holds only the rows wholly
    /// visible at the tallest row measured at this width.
    private func listColumn(_ model: ProjectsListModel) -> some View {
        GeometryReader { proxy in
            let pitch = Self.pitch(tallestRow: measuredWidth == proxy.size.width ? tallestRow : 0)
            let size = Self.pageSize(for: proxy.size.height, pitch: pitch, footer: drawnFooter)
            let page = model.page(drawsForCapture ? (capturePage ?? 0) : pageIndex, size: size)
            VStack(alignment: .leading, spacing: 0) {
                if model.shown.isEmpty {
                    // S-168: the callout above already says what the search found.
                    if model.hiddenMatches == nil { noMatches } else { Spacer(minLength: 0) }
                } else if drawsForCapture {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(page.rows) { row in
                            ProjectRow(row: row, showsProject: model.project == nil, projects: model.projects,
                                       selected: row.id == (captureFocus ?? place.selection))
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                    measured(height, width: proxy.size.width)
                                }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(WorkspaceStrings.text("workspace.list"))
                    Spacer(minLength: 0)
                } else {
                    list(model, page: page, width: proxy.size.width)
                }
                footer(model, page: page)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { drawnFooter = $0 }
                    .probedFrame("footer")
            }
            .onAppear { resize(to: size, model) }
            .onChange(of: size) { resize(to: size, model) }
        }
    }

    /// What the inspector shows for `selected` on the open tab (S-167).
    private func inspection(_ model: ProjectsListModel, selected: String?) -> ProjectsInspection {
        let tracing = drawsForCapture ? captureTrace != nil : navigation?.isTracing == true
        let opened = drawsForCapture ? (captureLinked ? selected : nil) : navigation?.opened
        return ProjectsInspection(
            snapshot: snapshot, list: model, place: place, selection: selected, tracing: tracing, opened: opened,
            lane: drawsForCapture ? captureLane : openLane, release: drawsForCapture ? captureRelease : openRelease,
            count: drawsForCapture ? captureCount : openCount,
            page: drawsForCapture ? nil : (Self.clamped(pageIndex, in: model, size: pageSize), pageSize))
    }
    /// The page the list draws for `index`: past either end, the nearest one.
    static func clamped(_ index: Int, in model: ProjectsListModel, size: Int) -> Int {
        model.page(index, size: size).index
    }

    /// The selected row's full item, or a line saying how to open one. Work this item opens the
    /// review of a single local start (S-139): nothing starts until that review is confirmed.
    /// S-167: a selection the tab does not show opens nothing; a target a link opened outside the
    /// search and filters says so above its detail.
    @ViewBuilder private func inspectorColumn(
        _ inspector: ItemInspectorModel?, result: ResultDetailModel? = nil, inspection: ProjectsInspection,
        projects: [String], back: (() -> Void)?
    ) -> some View {
        if inspection.isLinked, inspector != nil || result != nil {
            VStack(alignment: .leading, spacing: 10) {
                LinkedTargetNote(clear: drawsForCapture ? nil : { navigation?.clearSearchAndFilters() })
                inspectorDetail(inspector, result: result, inspection: inspection, projects: projects, back: back)
            }
        } else {
            inspectorDetail(inspector, result: result, inspection: inspection, projects: projects, back: back)
        }
    }

    @ViewBuilder private func inspectorDetail(
        _ inspector: ItemInspectorModel?, result: ResultDetailModel?, inspection: ProjectsInspection,
        projects: [String], back: (() -> Void)?
    ) -> some View {
        let trail = trail(projects: projects)
        if let trail, trail.missing {
            // S-169: a followed item the refresh dropped stays named; nothing else is offered in its place.
            TraceMissingNote(trail: trail, back: drawsForCapture ? nil : { navigation?.back() },
                             returnToQueue: drawsForCapture ? {} : (back ?? { returnToQueue() }))
        } else if let result {
            // S-163: a result followed from an item's landing goes back along the trace first.
            if let traceBack {
                ResultInspector(model: result, back: traceBack.action, backTitle: traceBack.title,
                                handlers: resultHandlers(result))
            } else if let originBack {
                // B-37: a result Activity opened goes back there, beside the list and in place of it.
                ResultInspector(model: result, back: originBack.action, backTitle: originBack.title,
                                handlers: resultHandlers(result))
            } else {
                ResultInspector(model: result, back: back,
                                backTitle: memory.project.map { WorkspaceStrings.backTo(ProjectName.short($0, among: projects)) },
                                handlers: resultHandlers(result))
            }
        } else if let inspector {
            let trace = ItemTraceModel(snapshot: snapshot, item: inspector.id, writesEnabled: canChange(inspector))
            ItemInspector(model: inspector, back: back,
                          backTitle: memory.project.map { WorkspaceStrings.backTo(ProjectName.short($0, among: projects)) },
                          writesEnabled: status?.writesEnabled ?? true,
                          work: boardActions == nil ? nil : {
                              review = DispatchReviewRequest(item: inspector.id, repository: inspector.repository)
                          },
                          trace: trace, traceBack: traceBack, trail: trail,
                          returnToQueue: back == nil && trail != nil ? (drawsForCapture ? {} : { returnToQueue() }) : nil,
                          traceHandlers: handlers(trace), projects: projects)
        } else if case let .hidden(hidden) = inspection {
            HiddenSelectionPrompt(hidden: hidden, show: drawsForCapture ? nil : { show(hidden) })
        } else if case let .prompt(prompt) = inspection, prompt != .queue {
            SelectionPrompt(prompt: prompt)
        } else {
            ItemInspectorPlaceholder()
        }
    }

    /// Shows a hidden selection where it can be seen (S-167): the queue's search and filters
    /// cleared, or the queue itself from another tab or from Results. Its project, sort and the
    /// selection itself stay, so it opens on its own page with its actions.
    private func show(_ hidden: ProjectsInspection.Hidden) {
        guard let navigation else { return }
        switch hidden.reason {
        case .narrowed:
            navigation.clearSearchAndFilters()
        case .tab:
            openLane = nil
            openRelease = nil
            navigation.tab = .queue
        case .results:
            navigation.showsResults = false
            navigation.item = hidden.key
        case let .page(page):
            // S-168: back to the page that holds it, where its detail and actions open again.
            pageIndex = page - 1
        }
    }

    // MARK: Trace and actions (S-134)

    /// Whether the open row's changes may be sent: a refresh and the queue read both answered, and
    /// in the window something receives them.
    private func canChange(_ inspector: ItemInspectorModel) -> Bool {
        (status?.writesEnabled ?? true) && !inspector.isStale && (boardActions != nil || drawsForCapture)
    }

    /// Back along a trace: its words, naming the row it left and that row's project (S-169), and
    /// the action that returns there. A capture's trace returns to the place's selected row.
    private var traceBack: (title: String, action: () -> Void)? {
        var seen = Set<String>()
        let projects = snapshot.queue.items.map(\.repository).filter { seen.insert($0).inserted }
        guard let trail = trail(projects: projects) else { return nil }
        return (PolishProjectsStrings.back(trail), { navigation?.back() })
    }

    /// Back from a result to the destination that opened it (B-37): its words and the action. A
    /// capture draws the Back its environment names.
    private var originBack: (title: String, action: () -> Void)? {
        if drawsForCapture { return captureResultReturn.map { (WorkspaceStrings.backFromResult(to: $0), {}) } }
        guard let navigation, let back = navigation.returnsFromResult else { return nil }
        return (WorkspaceStrings.backFromResult(to: back.view), { navigation.returnFromResult() })
    }
    /// The open trace's trail (S-169), nil without one. A capture's trace starts from the place's
    /// selected row in the open project.
    private func trail(projects: [String]) -> TraceTrail? {
        if drawsForCapture {
            guard let captureTrace else { return nil }
            return TraceTrail(snapshot: snapshot, trail: [Navigation.TraceStep(project: memory.project, item: place.selection)],
                              target: captureTrace, projects: projects)
        }
        guard let navigation, navigation.isTracing else { return nil }
        return TraceTrail(snapshot: snapshot, trail: navigation.trail, target: navigation.item, projects: projects)
    }

    /// Return to queue beside the list (S-169): the trace unwinds to the row, filters and scroll it
    /// started from, and the list takes the keyboard focus.
    private func returnToQueue() {
        navigation?.returnToList()
        listFocused = true
    }

    private func handlers(_ trace: ItemTraceModel?) -> ItemTraceHandlers {
        guard !drawsForCapture else { return ItemTraceHandlers() }
        let navigation = navigation
        return ItemTraceHandlers(
            follow: { navigation?.trace(to: $0) },
            openRequest: { navigation?.open(request: $0) },
            openAccount: { $0.open(in: navigation) },
            followRoute: { navigation?.follow($0, link: "start.remedy") },
            perform: boardActions.flatMap { actions in
                trace.map { trace in { action in await trace.actions.perform(action, with: actions) } }
            },
            landing: LandingHandlers(
                // S-163: a landing's attempt opens beside the list as a trace, so Back returns to
                // the item and the list keeps its project, page and row.
                openResult: { navigation?.trace(result: $0) },
                openInbox: { navigation?.show("inbox") },
                showResults: { navigation?.showsResults = true }))
    }

    private func list(_ model: ProjectsListModel, page: WorkPage, width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            List(page.rows, selection: Self.selection(in: navigation, shown: Set(page.rows.map(\.id)))) { row in
                rowShortcuts(row, ProjectRow(row: row, showsProject: model.project == nil, projects: model.projects, selected: false))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        measured(height, width: width)
                    }
                    .id(row.id)
                    .onAppear { visible.insert(row.id) }
                    .onDisappear { visible.remove(row.id) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .accessibilityLabel(WorkspaceStrings.text("workspace.list"))
            .probedFrame("list")
            .focused($listFocused)
            // S-192: an arrow at the page's edge turns the page and selects the row beyond it.
            .onKeyPress(.downArrow) { turn(model, down: true) }
            .onKeyPress(.upArrow) { turn(model, down: false) }
            .onAppear {
                restore(model, proxy)
                // S-163: Back from the narrow detail returns the keyboard to the list it left.
                if focusesList {
                    focusesList = false
                    listFocused = true
                }
            }
            .onChange(of: model.project) { restore(model, proxy) }
            // S-168: a turned page opens at its first row, whatever the last page had scrolled to.
            .onChange(of: page.index) {
                if let first = page.rows.first { proxy.scrollTo(first.id, anchor: .top) }
            }
            .onChange(of: visible) {
                guard !restoring, let top = model.topRow(among: visible), top != place.scrollAnchor else { return }
                navigation?.updatePlace { $0.scrollAnchor = top }
            }
        }
    }

    /// A row's drag onto an account card and its context menu of valid changes, while the window
    /// has an engine to send them to; the inspector's visible actions are their equivalents.
    @ViewBuilder private func rowShortcuts(_ row: ProjectsListModel.Row, _ content: some View) -> some View {
        if let boardActions, let item = snapshot.queue.items.first(where: { $0.id == row.id }) {
            let actions = ItemActionsModel(item: item, decisions: snapshot.decisions,
                                           enabled: (status?.writesEnabled ?? true) && snapshot.queue.queueRead.status != .stale)
            content
                .draggableItem(row.id)
                .contextMenu {
                    // S-139: the menu's Work this item leads to the same review as the inspector's.
                    if actions.enabled, row.status == .eligible {
                        Button(WorkspaceStrings.text("workspace.inspector.work")) {
                            review = DispatchReviewRequest(item: item.id, repository: item.repository)
                        }
                    }
                    ItemActionsContextMenu(actions: actions) { action in
                        Task { _ = await actions.perform(action, with: boardActions) }
                    }
                }
        } else {
            content
        }
    }

    /// Turns the page for an arrow key at its edge (S-192); inside a page the list handles the key.
    private func turn(_ model: ProjectsListModel, down: Bool) -> KeyPress.Result {
        guard let step = Self.step(from: navigation?.item, down: down, in: model.shown.map(\.id), size: pageSize) else {
            return .ignored
        }
        pageIndex = step.page
        navigation?.item = step.item
        return .handled
    }

    /// Opens the page holding the project's remembered row, then scrolls to it once the list has
    /// laid its rows out, then starts remembering again once it has settled, so the rows drawn
    /// before the scroll are never taken for the place.
    private func restore(_ model: ProjectsListModel, _ proxy: ScrollViewProxy) {
        restoring = true
        let target = model.scrollTarget(for: place)
        pageIndex = model.pageIndex(of: target, size: pageSize) ?? 0
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            if let target { proxy.scrollTo(target, anchor: .top) }
            try? await Task.sleep(for: .milliseconds(300))
            restoring = false
        }
    }

    private var selection: Binding<String?> { Self.selection(in: navigation) }

    /// The list's selection: the window's selected row, which a click and an arrow key both set.
    /// S-137: a list cannot clear a selection it does not hold, such as a row that has left the
    /// queue, so the inspector keeps that item's saved result rather than going blank.
    static func selection(in navigation: Navigation?, shown: Set<String>? = nil) -> Binding<String?> {
        Binding(get: { navigation?.item }, set: { value in
            if value == nil, let shown, let current = navigation?.item, !shown.contains(current) { return }
            navigation?.item = value
        })
    }

    /// The project's header. S-163: where one line no longer holds it, the counts move under the
    /// title, then the actions below them, so the project's name and the actions' labels never
    /// break inside a word; only a name too long for the whole width wraps.
    private func header(_ model: ProjectsListModel) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                headerTitle(model, fixed: true)
                headerCounts(model)
                Spacer(minLength: 20)
                headerActions(model)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    headerTitle(model, fixed: true)
                    Spacer(minLength: 20)
                    headerActions(model)
                }
                HStack(alignment: .firstTextBaseline, spacing: 14) { headerCounts(model) }
            }
            VStack(alignment: .leading, spacing: 10) {
                headerTitle(model, fixed: false)
                HStack(alignment: .firstTextBaseline, spacing: 14) { headerCounts(model) }
                HStack(alignment: .firstTextBaseline, spacing: 14) { headerActions(model) }
            }
        }
    }

    @ViewBuilder private func headerTitle(_ model: ProjectsListModel, fixed: Bool) -> some View {
        projectPicker(model)
            .fixedSize(horizontal: fixed, vertical: false)
            .probedFrame("header.title")
    }

    @ViewBuilder private func headerCounts(_ model: ProjectsListModel) -> some View {
        Text(WorkspaceStrings.items(model.total))
            .typeStyle(.body)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize()
            .probedFrame("header.items")
        Label(WorkspaceStrings.ready(model.ready), systemImage: BoardStatus.eligible.symbol)
            .typeStyle(.body)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize()
            .probedFrame("header.ready")
        Label(WorkspaceStrings.waiting(model.waiting), systemImage: BoardStatus.waitingOnItem.symbol)
            .typeStyle(.body)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize()
            .probedFrame("header.waiting")
    }

    @ViewBuilder private func headerActions(_ model: ProjectsListModel) -> some View {
        if let project = model.project {
            pinButton(project)
                .fixedSize()
                .probedFrame("header.pin")
        }
        let scope = currentScope(model)
        let reach = Self.workReach(model, scope: scope, queue: snapshot.queue,
                                   bound: runControl?.bound ?? snapshot.runControl.map(Self.bound) ?? .items(1),
                                   selected: drawsForCapture ? captureFocus : navigation?.item)
        Button {
            showsRunSetup.toggle()
        } label: {
            Label(Self.workTitle(scope, project: model.project, projects: model.projects,
                                 tracing: drawsForCapture ? captureTrace != nil : navigation?.isTracing == true),
                  systemImage: "play.fill")
        }
        .buttonStyle(WorkspaceActionStyle())
        .fixedSize()
        .probedFrame("header.work")
        // S-193: how far the action reaches, and how that differs from Work this item, on hover and
        // to VoiceOver, before anything opens.
        .help(reach.joined(separator: "\n"))
        .accessibilityHint(reach.joined(separator: ". "))
        .disabled(!Self.canWorkProject(status: status, hasRunControl: runControl != nil, capture: drawsForCapture))
        .popover(isPresented: $showsRunSetup) {
            if let runControl {
                runSetup(runControl, scope: scope, projects: model.projects, reach: reach)
            }
        }
        .onChange(of: showsRunSetup) { _, shown in
            if !shown { runControl?.dismissReview() }
        }
    }

    /// The selection Work project reviews: the open project, lane or release and the narrowing filters.
    private func currentScope(_ model: ProjectsListModel) -> RunScope? {
        Self.runScope(
            project: model.project, filters: model.query.filters,
            lane: drawsForCapture ? captureLane : openLane, release: drawsForCapture ? captureRelease : openRelease)
    }

    /// S-172: the warning beside the filters while search or the state filter list fewer of the
    /// rows than a run of the open selection covers, and what VoiceOver reads for it; nil otherwise.
    static func listScopeWarning(
        _ model: ProjectsListModel, scope: RunScope?, queue: QueueState, bundle: Bundle? = nil,
        locale: Locale = .current
    ) -> (text: String, spoken: String)? {
        guard let scope, !model.query.terms.isEmpty || model.query.filters.state != nil else { return nil }
        let covered = Set(queue.items.filter(scope.contains).map(\.id))
        guard covered.count > model.shown.filter({ covered.contains($0.id) }).count else { return nil }
        let work = workTitle(scope, project: model.project, projects: model.projects, tracing: false, bundle: bundle)
        let text = PolishProjectsStrings.listScope(work, covers: covered.count, bundle: bundle, locale: locale)
        let name = RunScopeReviewModel.target(scope, projects: model.projects, bundle: bundle).last ?? ""
        return (text, PolishProjectsStrings.listScopeSpoken(name, warning: text, bundle: bundle))
    }

    /// S-193: what each Work action reaches, said before run setup opens: the header's action over
    /// every row its selection holds, whatever the list shows, with the run's limit, and, for a
    /// selected row that can start, that Work this item starts that row alone. Empty with no project.
    static func workReach(
        _ model: ProjectsListModel, scope: RunScope?, queue: QueueState, bound: RunBound, selected: String?,
        bundle: Bundle? = nil, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> [String] {
        guard let scope else { return [] }
        let covered = queue.items.filter(scope.contains).count
        let work = workTitle(scope, project: model.project, projects: model.projects, tracing: false, bundle: bundle)
        let name = RunScopeReviewModel.target(scope, projects: model.projects, bundle: bundle).last ?? ""
        let reach = RecoveryStrings.reachScope(work, count: covered, in: name, bundle: bundle, locale: locale)
        var lines = [reach + " · " + RunScopeReviewModel.limit(bound, bundle: bundle, locale: locale, timeZone: timeZone)]
        if let selected, let row = model.shown.first(where: { $0.id == selected }), row.status == .eligible {
            lines.append(RecoveryStrings.reachItem(row.number, bundle: bundle))
        }
        return lines
    }

    /// The bound a saved run control state sets, where no live run control is behind the window.
    static func bound(_ state: RunControlState) -> RunBound {
        if state.boundKind == .until, let deadline = state.deadline { return .until(deadline) }
        return .items(state.itemCount)
    }

    /// Run setup: the run control, and for a selection its review before anything starts (S-140).
    @ViewBuilder private func runSetup(_ runControl: RunControlModel, scope: RunScope?, projects: [String],
                                       reach: [String]) -> some View {
        if let review = runControl.review {
            // S-172: checked against every refresh, so a changed queue makes the review stale
            // rather than silently different. S-193: checked against the open selection too, so a
            // changed project, lane, release or filter leaves the review in place but starts nothing,
            // and reviewing again reads the open selection.
            RunScopeReviewView(
                model: RunScopeReviewModel(review: review, mode: runControl.reviewMode, bound: runControl.bound,
                                           projects: projects,
                                           check: RunScopeCheck.check(review, in: snapshot, status: status, within: scope)),
                start: {
                    await runControl.startReviewed(within: scope)
                    if runControl.problem == nil, runControl.review == nil { showsRunSetup = false }
                },
                // Cancel and Escape claim nothing and close setup, leaving the list as it was.
                cancel: { showsRunSetup = false }, canStart: runControl.canStartReviewed,
                problem: runControl.problem,
                reviewAgain: {
                    await runControl.review(scope ?? review.scope, in: snapshot.queue,
                                            unavailable: Self.unavailable(in: snapshot))
                })
        } else {
            VStack(alignment: .leading, spacing: 10) {
                WorkReachLines(lines: reach)
                RunControl(model: runControl, ledger: ledger, reviewSelection: scope.map { scope in
                    { Task { await runControl.review(scope, in: snapshot.queue, unavailable: Self.unavailable(in: snapshot)) } }
                })
            }
            .padding(14)
        }
    }

    /// The header's title, beside the control that opens one project or all of them. The menu
    /// holds only the symbol: AppKit draws a menu's label in its own type, never the title's.
    private func projectPicker(_ model: ProjectsListModel) -> some View {
        let title = model.project.map { ProjectName.short($0, among: model.projects) }
            ?? WorkspaceStrings.text("workspace.projects")
        let chooser = Image(systemName: "chevron.up.chevron.down")
            .font(.callout.weight(.semibold))
            .foregroundStyle(Palette.textSecondary)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: title)
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            if drawsForCapture {
                chooser
            } else {
                Menu {
                    Button(WorkspaceStrings.text("workspace.allProjects")) { navigation?.open(project: nil) }
                    Divider()
                    ForEach(model.projects, id: \.self) { repository in
                        Button(ProjectName.short(repository, among: model.projects)) { navigation?.open(project: repository) }
                    }
                } label: {
                    chooser
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(WorkspaceStrings.text("workspace.project.choose"))
                .accessibilityValue(title)
            }
        }
    }

    private func pinButton(_ project: String) -> some View {
        let pinned = memory.pinned.contains(project)
        return Button {
            if pinned { navigation?.unpin(project) } else { navigation?.pin(project) }
        } label: {
            Label(WorkspaceStrings.text(pinned ? "workspace.unpin" : "workspace.pin"),
                  systemImage: pinned ? "pin.slash" : "pin")
        }
        .buttonStyle(WorkspaceQuietStyle())
    }

    // MARK: Find, filter, sort and page (S-132)

    /// The search field, each filter, the sort and, while anything narrows the list, how many rows
    /// match and the action that clears them. Above the list, so paging never moves it.
    /// One line where it fits; otherwise the count and the clearing action take a second line.
    @ViewBuilder private func findBar(_ model: ProjectsListModel, compact: Bool = false) -> some View {
        if compact {
            compactFindBar(model)
        } else {
            wideFindBar(model)
        }
    }

    /// The compact page's find bar (S-192): the search, one Filters menu holding every filter, the
    /// sort and Results on one line, with the outcome beside them where it fits, else below.
    private func compactFindBar(_ model: ProjectsListModel) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                compactControls(model)
                outcome(model)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 10) {
                    compactControls(model)
                    Spacer(minLength: 0)
                }
                HStack(alignment: .center, spacing: 10) {
                    outcome(model)
                    Spacer(minLength: 0)
                }
            }
            wideFindBar(model)
        }
    }

    @ViewBuilder private func compactControls(_ model: ProjectsListModel) -> some View {
        searchField
        filtersMenu(model)
        sortChip(model.query.sort)
        resultsChip
    }

    /// Every filter in one menu (S-192): its face counts the filters that narrow the list, and each
    /// filter is a submenu of the values the list holds, as its own chip's menu is.
    private func filtersMenu(_ model: ProjectsListModel) -> some View {
        let active = WorkFilters.Dimension.allCases.filter { model.query.filters.value($0) != nil }.count
        let chip = ChipLabel(text: RecoveryStrings.filters(active), symbol: "line.3.horizontal.decrease", active: active > 0)
        return Group {
            if drawsForCapture {
                chip
            } else {
                Menu {
                    ForEach(WorkFilters.Dimension.allCases, id: \.self) { dimension in
                        let current = model.query.filters.value(dimension)
                        Menu(WorkspaceStrings.filter(dimension, value: current)) {
                            Button(WorkspaceStrings.text("workspace.filter.any")) { navigation?.filter(dimension, nil) }
                            Divider()
                            ForEach(model.options(dimension), id: \.self) { value in
                                Button(WorkspaceStrings.filterValue(dimension, value)) { navigation?.filter(dimension, value) }
                            }
                        }
                    }
                } label: {
                    chip
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .accessibilityLabel(RecoveryStrings.text("recovery.filters.name"))
        .accessibilityValue(RecoveryStrings.filtersSpoken(active))
        .probedFrame("find.filters")
    }

    private func wideFindBar(_ model: ProjectsListModel) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                controls(model)
                outcome(model)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    controls(model)
                    Spacer(minLength: 0)
                }
                HStack(alignment: .center, spacing: 10) {
                    outcome(model)
                    Spacer(minLength: 0)
                }
            }
            // A narrow window (S-133): the search and sort, then the filters, then the outcome.
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    searchField
                    sortChip(model.query.sort)
                    resultsChip
                    Spacer(minLength: 0)
                }
                HStack(alignment: .center, spacing: 10) {
                    ForEach(WorkFilters.Dimension.allCases, id: \.self) { dimension in
                        filterChip(model, dimension)
                    }
                    Spacer(minLength: 0)
                }
                HStack(alignment: .center, spacing: 10) {
                    outcome(model)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @ViewBuilder private func controls(_ model: ProjectsListModel) -> some View {
        searchField
        ForEach(WorkFilters.Dimension.allCases, id: \.self) { dimension in
            filterChip(model, dimension)
        }
        sortChip(model.query.sort)
        resultsChip
    }

    @ViewBuilder private func outcome(_ model: ProjectsListModel) -> some View {
        if !drawsForCapture, let lifted = navigation?.liftedHere.map({ WorkFilters(names: $0.filters) }) {
            // S-168: filters lifted to show a hidden match come back, with the search as it is.
            Button {
                navigation?.restoreFilters()
            } label: {
                Label(PolishProjectsStrings.restore(lifted), systemImage: "chevron.left")
                    .lineLimit(1)
            }
            .buttonStyle(WorkspaceQuietStyle())
            .fixedSize()
            .probedFrame("lifted.back")
        }
        if model.query.narrows {
            Text(WorkspaceStrings.matches(model.shown.count))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .fixedSize()
            if !model.shown.isEmpty {
                clearButton
            }
            if let warning = Self.listScopeWarning(model, scope: currentScope(model), queue: snapshot.queue) {
                Label(warning.text, systemImage: StatusRole.attention.symbol)
                    .typeStyle(.body)
                    .foregroundStyle(StatusRole.attention.role)
                    // Wraps rather than clips once the find bar has fallen back to its own line.
                    .fixedSize(horizontal: false, vertical: true)
                    .help(warning.spoken)
                    .accessibilityLabel(warning.spoken)
                    .probedFrame("list.scopeWarning")
            }
        }
    }

    private var searchField: some View {
        let text = place.search ?? ""
        return HStack(spacing: 6) {
            if drawsForCapture {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.textSecondary)
                Text(verbatim: text.isEmpty ? WorkspaceStrings.text("workspace.search.prompt") : text)
                    .typeStyle(.body)
                    .foregroundStyle(text.isEmpty ? Palette.textSecondary : Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            } else {
                Button {
                    navigation?.find()
                    searchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Palette.textSecondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel(WorkspaceStrings.text("workspace.find"))
                .help(WorkspaceStrings.text("workspace.find"))
                TextField(
                    WorkspaceStrings.text("workspace.search.label"),
                    text: Binding(get: { navigation?.search ?? "" }, set: { navigation?.search = $0 }),
                    prompt: Text(WorkspaceStrings.text("workspace.search.prompt")))
                    .textFieldStyle(.plain)
                    .typeStyle(.body)
                    .focused($searchFocused)
                    .onSubmit {
                        Self.openFirstMatch(
                            ProjectsListModel(snapshot: snapshot, project: memory.project, query: WorkQuery(place: place)),
                            in: navigation)
                    }
                    .onExitCommand { searchFocused = false }
                if !text.isEmpty {
                    Button {
                        navigation?.search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(WorkspaceStrings.text("workspace.search.clear"))
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(width: 230)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WorkspaceStrings.text("workspace.search.label"))
    }

    /// One filter: its name and value; in the window a menu of the values the list holds.
    private func filterChip(_ model: ProjectsListModel, _ dimension: WorkFilters.Dimension) -> some View {
        let current = model.query.filters.value(dimension)
        let label = WorkspaceStrings.filter(dimension, value: current)
        let chip = ChipLabel(text: label, symbol: nil, active: current != nil)
        return Group {
            if drawsForCapture {
                chip
            } else {
                Menu {
                    Button(WorkspaceStrings.text("workspace.filter.any")) { navigation?.filter(dimension, nil) }
                    Divider()
                    ForEach(model.options(dimension), id: \.self) { value in
                        Button(WorkspaceStrings.filterValue(dimension, value)) { navigation?.filter(dimension, value) }
                    }
                } label: {
                    chip
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .accessibilityLabel(WorkspaceStrings.text("workspace.filter.\(dimension.rawValue)"))
        .accessibilityValue(current.map { WorkspaceStrings.filterValue(dimension, $0) } ?? WorkspaceStrings.text("workspace.filter.any"))
    }

    private func sortChip(_ sort: WorkSort) -> some View {
        let chip = ChipLabel(text: WorkspaceStrings.sort(sort), symbol: sort.reversed ? "arrow.up" : "arrow.down",
                             active: sort != WorkSort())
        return Group {
            if drawsForCapture {
                chip
            } else {
                Menu {
                    ForEach(WorkSort.Key.allCases, id: \.self) { key in
                        Toggle(WorkspaceStrings.text("workspace.sort.\(key.rawValue)"), isOn: Binding(
                            get: { sort.key == key },
                            set: { if $0 { navigation?.sort = WorkSort(key, reversed: sort.reversed) } }))
                    }
                    Divider()
                    Toggle(WorkspaceStrings.text("workspace.sort.reverse"), isOn: Binding(
                        get: { sort.reversed },
                        set: { navigation?.sort = WorkSort(sort.key, reversed: $0) }))
                } label: {
                    chip
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .accessibilityLabel(WorkspaceStrings.text("workspace.sort"))
        .accessibilityValue(WorkspaceStrings.sortValue(sort))
    }

    private var clearButton: some View {
        Button {
            navigation?.clearSearchAndFilters()
        } label: {
            Label(WorkspaceStrings.text("workspace.filter.clear"), systemImage: "xmark")
                .lineLimit(1)
        }
        .buttonStyle(WorkspaceQuietStyle())
        .fixedSize()
    }

    /// Nothing matches: say so, with the one action that brings every row back.
    private var noMatches: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: TypeScale.numeral, weight: .regular))
                .foregroundStyle(Palette.textSecondary)
            Text(WorkspaceStrings.text("workspace.matches.none"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(.center)
            Button {
                navigation?.clearSearchAndFilters()
            } label: {
                Label(WorkspaceStrings.text("workspace.filter.clear"), systemImage: "xmark")
            }
            .buttonStyle(WorkspaceActionStyle())
        }
        .frame(maxWidth: 420)
        .surface(.surface, padding: 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The service's next dispatch, then the page's range and its previous and next actions. Beside
    /// the inspector (S-133) the actions keep only their symbols where their words do not fit, and
    /// where the whole next line still does not fit beside them it moves above the pager (B-39),
    /// wrapping to a second line rather than cutting the rank, item or project it names.
    private func footer(_ model: ProjectsListModel, page: WorkPage) -> some View {
        let compact = Self.isCompact(height: pageHeight)
        return ViewThatFits(in: .horizontal) {
            footerLine(model, page: page, compact: false)
            footerLine(model, page: page, compact: true)
            VStack(alignment: .leading, spacing: 6) {
                nextLine(model, wraps: true)
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    pageControls(page, compact: true, whole: !model.query.narrows) { pageIndex = $0 }
                }
            }
            // S-192: the compact page keeps the line and the pager closer to the rows above.
            .padding(.vertical, compact ? 2 : 6)
        }
        .frame(minHeight: Self.footerHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A pager action's face: its symbol and words, or only the symbol where space is short. The
    /// words stay its accessible name either way.
    @ViewBuilder private func pageLabel(_ key: String, symbol: String, compact: Bool) -> some View {
        if compact {
            Label(WorkspaceStrings.text(key), systemImage: symbol)
                .labelStyle(.iconOnly)
        } else {
            Label(WorkspaceStrings.text(key), systemImage: symbol)
        }
    }

    /// The next line and the pager on one line, the next line whole or not at all.
    private func footerLine(_ model: ProjectsListModel, page: WorkPage, compact: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            nextLine(model, wraps: false)
            Spacer(minLength: 12)
            pageControls(page, compact: compact, whole: !model.query.narrows) { pageIndex = $0 }
        }
    }

    /// "Next to dispatch: rank 1, B-41 in alpha", naming the project in all projects: on one line, or
    /// above the pager in up to two (B-39).
    @ViewBuilder private func nextLine(_ model: ProjectsListModel, wraps: Bool) -> some View {
        if let next = model.next {
            let project = model.project == nil ? ProjectName.short(next.repository, among: model.projects) : nil
            let line = WorkspaceStrings.next(next, project: project)
            Label(line, systemImage: "arrow.forward.circle")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(wraps ? 2 : 1)
                .fixedSize(horizontal: !wraps, vertical: true)
                .help(line)
                .accessibilityLabel(line)
                .probedFrame("footer.next")
        }
    }

    /// A page's range and its named previous and next actions, which turn to the page given.
    /// S-168: `whole` says the queue's range is the whole queue, nothing searched or filtered out.
    @ViewBuilder private func pageControls(
        _ page: WorkPage, compact: Bool, whole: Bool = false, turn: @escaping (Int) -> Void
    ) -> some View {
        if page.total > 0 {
            let range = whole ? PolishProjectsStrings.wholeQueue(page) : WorkspaceStrings.pageRange(page)
            Text(range)
                .typeStyle(.body)
                .monospacedDigit()
                .foregroundStyle(Palette.textSecondary)
                .fixedSize()
            Button {
                turn(page.index - 1)
            } label: {
                pageLabel("workspace.page.previous", symbol: "chevron.left", compact: compact)
            }
            .buttonStyle(WorkspaceQuietStyle())
            .disabled(!page.hasPrevious)
            .probedFrame("page.previous")
            Button {
                turn(page.index + 1)
            } label: {
                pageLabel("workspace.page.next", symbol: "chevron.right", compact: compact)
            }
            .buttonStyle(WorkspaceQuietStyle())
            .disabled(!page.hasNext)
            .probedFrame("page.next")
        }
    }
}


/// A filter's or the sort's face: its words, a symbol where it has one, tinted while it narrows or
/// reorders the list. Drawn without an AppKit backing view so captures show it.
private struct ChipLabel: View {
    let text: String
    let symbol: String?
    let active: Bool
    /// Whether the chip opens a menu, marked by a chevron; a lane's kind chip (S-135) toggles instead.
    var opensMenu = true

    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: text)
                .lineLimit(1)
            if let symbol {
                Image(systemName: symbol)
            }
            if opensMenu {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .font(.callout.weight(active ? .semibold : .regular))
        .foregroundStyle(active ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Palette.textPrimary))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .fixedSize()
    }
}

extension WorkspaceStrings {
    /// S-132's keys in the `Workspace` table: find, filter, sort and page.
    public static let findKeys = [
        "workspace.find", "workspace.search.label", "workspace.search.prompt", "workspace.search.clear",
        "workspace.filter.lane", "workspace.filter.version", "workspace.filter.state", "workspace.filter.kind",
        "workspace.filter.any", "workspace.filter.value", "workspace.filter.clear", "workspace.sort",
        "workspace.sort.rank", "workspace.sort.title", "workspace.sort.number", "workspace.sort.lane",
        "workspace.sort.reverse", "workspace.sort.reversed", "workspace.count.matches", "workspace.matches.none",
        "workspace.page.range", "workspace.page.previous", "workspace.page.next", "workspace.next",
    ]

    /// "No matches", "1 match", "3 matches".
    public static func matches(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.count.matches", bundle: bundle), locale: locale, count)
    }

    /// A filter value's words: a state's or work kind's name, a lane or version as given.
    /// `boardBundle` holds the state and kind words, in the `Board` tables.
    public static func filterValue(
        _ dimension: WorkFilters.Dimension, _ value: String, boardBundle: Bundle? = nil
    ) -> String {
        switch dimension {
        case .lane, .version:
            return value
        case .state:
            guard let status = BoardStatus(rawValue: value) else { return value }
            return boardBundle.map { status.word(bundle: $0) } ?? status.word
        case .kind:
            guard let kind = Int(value).flatMap(QueueItem.ItemClass.init(rawValue:)) else { return value }
            return BoardStrings.className(kind, bundle: boardBundle)
        }
    }

    /// A filter's face: "Lane: CHART", or "Lane: Any".
    public static func filter(
        _ dimension: WorkFilters.Dimension, value: String?, bundle: Bundle? = nil, boardBundle: Bundle? = nil
    ) -> String {
        let shown = value.map { filterValue(dimension, $0, boardBundle: boardBundle) }
            ?? text("workspace.filter.any", bundle: bundle)
        return String(format: text("workspace.filter.value", bundle: bundle),
                      text("workspace.filter.\(dimension.rawValue)", bundle: bundle), shown)
    }

    /// The sort's spoken value: "Title", or "Title, reversed".
    public static func sortValue(_ sort: WorkSort, bundle: Bundle? = nil) -> String {
        let name = text("workspace.sort.\(sort.key.rawValue)", bundle: bundle)
        return sort.reversed ? String(format: text("workspace.sort.reversed", bundle: bundle), name) : name
    }

    /// The sort's face: "Sort: Queue rank".
    public static func sort(_ sort: WorkSort, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.filter.value", bundle: bundle), text("workspace.sort", bundle: bundle),
               text("workspace.sort.\(sort.key.rawValue)", bundle: bundle))
    }

    /// "4–6 of 7".
    public static func pageRange(_ page: WorkPage, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.page.range", bundle: bundle), locale: locale, page.first, page.last, page.total)
    }

    /// "Next to dispatch: rank 3, S-131", naming its project in all projects: "B-26 in alpha".
    public static func next(
        _ row: ProjectsListModel.Row, project: String? = nil, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        let number = project.map { String(format: text("workspace.row.project", bundle: bundle), row.number, $0) } ?? row.number
        return String(format: text("workspace.next", bundle: bundle), locale: locale, row.rank, number)
    }
}

private struct CaptureListingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether a narrow capture draws the list its Back returned to (S-163), with the place's row
    /// selected, rather than that row's detail.
    public var captureListing: Bool {
        get { self[CaptureListingKey.self] }
        set { self[CaptureListingKey.self] = newValue }
    }
}

extension WorkPage {
    /// `rows`' page `index`, `size` rows to a page; an index past either end gives the nearest page.
    static func of(_ rows: [ProjectsListModel.Row], index: Int, size: Int) -> WorkPage {
        let size = max(1, size)
        let count = max(1, (rows.count + size - 1) / size)
        let index = min(max(0, index), count - 1)
        let start = index * size
        let end = min(rows.count, start + size)
        return WorkPage(rows: Array(rows[start..<end]), index: index, count: count,
                        first: end > start ? start + 1 : 0, last: end, total: rows.count)
    }
}

/// One ranked row: rank, then the title first, with ID, lane and state below; in all projects the
/// project too, since two projects can show the same number. A selected row in a capture is tinted
/// with a leading accent, as the list draws it in the window.
private struct ProjectRow: View {
    let row: ProjectsListModel.Row
    let showsProject: Bool
    let projects: [String]
    let selected: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: "\(row.rank)")
                .typeStyle(.body)
                .monospacedDigit()
                .foregroundStyle(Palette.textSecondary)
                .frame(minWidth: 24, alignment: .trailing)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.title)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
                // S-170: the status moves below where one line cannot hold it whole.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        place
                        StatusLine(status: row.status).fixedSize().probedFrame("row.\(row.id).status")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) { place }
                        StatusLine(status: row.status).probedFrame("row.\(row.id).status")
                    }
                }
                .probedFrame("row.\(row.id).meta")
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Palette.raised)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.accentColor).frame(width: 3).padding(.vertical, 6)
                    }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WorkspaceStrings.row(row, project: showsProject ? ProjectName.short(row.repository, among: projects) : nil))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .probedRow(row.id)
        .probedFrame("row.\(row.id)")
    }
    /// The row's number, project and lane.
    @ViewBuilder private var place: some View {
        Text(verbatim: row.number)
            .typeStyle(.detail)
            .monospacedDigit()
            .foregroundStyle(Palette.textSecondary)
            .fixedSize()
        if showsProject {
            Label(ProjectName.short(row.repository, among: projects), systemImage: "folder")
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
        }
        Text(verbatim: row.lane)
            .typeStyle(.detail)
            .foregroundStyle(Palette.textSecondary)
            .lineLimit(1)
    }
}

/// Projects' secondary action (Pin, Unpin): text and symbol on the panel, no fill.
private struct WorkspaceQuietStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

/// Projects' action, drawn without an AppKit backing view so captures show it.
private struct WorkspaceActionStyle: ButtonStyle {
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

// MARK: Blockers and available actions (S-134)

/// Another queue row the inspector names: a prerequisite the open item waits on, or an item it
/// unblocks. Named by queue key, so following it reaches that row in its own repository.
public struct TraceLink: Identifiable, Equatable, Sendable {
    /// The queue key.
    public let id: String
    /// The project's own number, or the queue key when it gives none.
    public let number: String
    public let title: String
    public let repository: String
    public let status: BoardStatus
}

/// What the open item waits on, what it unblocks, the step that would free it and what may be
/// done to it now (S-134). All from the snapshot: the queue's waits, the work source's owed
/// decisions, the accounts and the decision log. Queue eligibility (does anything hold the item
/// back?) stays apart from whether an account can start it now.
public struct ItemTraceModel: Equatable, Sendable {
    /// One thing the item waits on.
    public enum Wait: Identifiable, Equatable, Sendable {
        /// A prerequisite still in the queue.
        case item(TraceLink)
        /// A prerequisite the queue does not hold: named, never followed.
        case missing(String)
        /// A decision; `request` is its Inbox entry while the work source lists it as owed.
        case ruling(String, request: String?)

        public var id: String {
            switch self {
            case .item(let link): "item:\(link.id)"
            case .missing(let key): "missing:\(key)"
            case .ruling(let decision, _): "ruling:\(decision)"
            }
        }
    }

    /// The one step that would free a waiting item, found by following its first open wait down
    /// the chain until something can act.
    public enum NextStep: Equatable, Sendable {
        /// Rule on `decision`; `request` opens it while it is owed.
        case answer(decision: String, request: String?)
        /// The chain ends at a ready row: work it first.
        case work(TraceLink)
        /// The chain ends at a row nobody can act on now, such as one running: wait for it.
        case waitFor(TraceLink)
        /// The chain names a row the queue does not hold.
        case missing(String)
        /// The chain comes back on itself: these rows wait on each other, in order.
        case cycle([String])
    }

    /// Why one account cannot start work now: the reasons its Accounts card gives (S-152).
    public typealias AccountReason = AccountReadinessReason

    public struct AccountBlock: Equatable, Sendable {
        public let provider: Provider
        public let reason: AccountReason
    }

    public let item: String
    public let repository: String
    public let status: BoardStatus
    /// Decisions first, then items, in the source's order.
    public let waits: [Wait]
    /// Rows in the queue that wait on this one, in queue order.
    public let unblocks: [TraceLink]
    /// Set for an item that waits.
    public let nextStep: NextStep?
    /// S-163: the prerequisites the queue no longer holds that left a saved result, which the
    /// inspector follows to that result rather than leaving a dead end.
    public let savedWaits: Set<String>
    /// For a ready item that no account can start now: every account's reason. Nil when an
    /// account can, or when the item is not ready.
    public let noAccount: [AccountBlock]?
    /// S-171: for a ready item, what stops a start and what is unknown, read from the snapshot.
    /// Nil for an item that is not ready.
    public let start: StartCheck?
    public let actions: ItemActionsModel
    /// S-138: the item's way to master once its worker reported one, and what the evidence says.
    public let landing: LandingDetailModel?
    /// S-170: the numbers more than one project's rows show, which Next names project first.
    public let sharedNumbers: Set<String>

    /// The trace of `id` in `snapshot`, or nil when the queue does not hold it.
    /// - Parameter writesEnabled: false after a failed refresh, or without anything to send
    ///   changes to; the actions are then off.
    public init?(snapshot: CroisquesseinSnapshot, item id: String?, writesEnabled: Bool = true) {
        guard let id, let item = snapshot.queue.items.first(where: { $0.id == id }) else { return nil }
        let board = BoardViewModel(queue: snapshot.queue, now: snapshot.now, journeys: snapshot.journeys, landing: snapshot.landing)
        let items = Dictionary(snapshot.queue.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func link(_ row: QueueItem) -> TraceLink {
            TraceLink(id: row.id, number: row.shownID, title: row.title, repository: row.repository,
                      status: board.card(row.id)?.status ?? .eligible)
        }
        func request(_ decision: String, in repository: String) -> String? {
            snapshot.queue.decisions.contains { $0.id == decision && $0.repository == repository }
                ? "decision:\(repository):\(decision)" : nil
        }
        self.item = item.id
        repository = item.repository
        status = board.card(item.id)?.status ?? .eligible
        waits = item.waitsOnDecisions.map { .ruling($0, request: request($0, in: item.repository)) }
            + item.waitsOnItems.filter { $0 != item.id }.map { key in items[key].map { .item(link($0)) } ?? .missing(key) }
        unblocks = snapshot.queue.items.filter { $0.id != item.id && $0.waitsOnItems.contains(item.id) }.map(link)
        savedWaits = Set(waits.compactMap { wait -> String? in
            guard case .missing(let key) = wait, snapshot.results?.results(item: key).isEmpty == false else { return nil }
            return key
        })

        if status == .waitingOnItem || status == .waitingOnDecision {
            nextStep = Self.nextStep(from: item, items: items, link: link, request: request)
        } else {
            nextStep = nil
        }
        if status == .eligible {
            // S-152: each account's first reason from its card, so Projects and Accounts agree.
            let cards = AccountsViewModel(snapshot: snapshot).cards
            let blocks = cards.map { card -> AccountBlock? in
                card.readiness.first.map { AccountBlock(provider: card.provider, reason: $0) }
            }
            noAccount = !blocks.isEmpty && blocks.allSatisfy { $0 != nil } ? blocks.compactMap { $0 } : nil
            // S-171: and what else stops a start, from the same snapshot, before any review.
            start = StartCheck(snapshot: snapshot, item: item, cards: cards)
        } else {
            noAccount = nil
            start = nil
        }
        actions = ItemActionsModel(item: item, decisions: snapshot.decisions, enabled: writesEnabled)
        landing = LandingDetailModel(snapshot: snapshot, item: item.id, repository: item.repository)
        sharedNumbers = Set(Dictionary(grouping: snapshot.queue.items, by: \.shownID)
            .filter { Set($0.value.map(\.repository)).count > 1 }.keys)
    }

    /// Follows the first open wait from `item` until a decision, a ready or busy row, a row the
    /// queue does not hold, or a row already passed. Every step visits a new row, so it ends.
    static func nextStep(
        from item: QueueItem, items: [String: QueueItem], link: (QueueItem) -> TraceLink,
        request: (String, String) -> String?
    ) -> NextStep? {
        var path = [item.id]
        var current = item
        while true {
            if let decision = current.waitsOnDecisions.first {
                return .answer(decision: decision, request: request(decision, current.repository))
            }
            // A landed prerequisite holds nothing back.
            let open = current.waitsOnItems.first { key in
                key != current.id && (items[key].map { link($0).status != .landed } ?? true)
            }
            guard let key = open else {
                if current.id == item.id { return nil }
                let end = link(current)
                return end.status == .eligible ? .work(end) : .waitFor(end)
            }
            if let start = path.firstIndex(of: key) {
                return .cycle(path[start...].map { items[$0]?.shownID ?? $0 })
            }
            guard let next = items[key] else { return .missing(key) }
            path.append(key)
            current = next
        }
    }
}

/// The changes the inspector and a row's context menu may send for the selected row (S-134):
/// park or unpark, whichever is the opposite of its state now, and a numeric tier other than its
/// own. Each names the row by its queue key, which is that repository's alone, so a change never
/// reaches another project's row that shows the same number.
public struct ItemActionsModel: Equatable, Sendable {
    public enum Action: Hashable, Sendable {
        case park, unpark
        case tier(Int)
    }

    public let item: String
    public let repository: String
    /// Parked by hand: the decision log's latest park or unpark for this row says so.
    public let parked: Bool
    /// The row's own tier, when it has one.
    public let tier: Int?
    /// False after a failed refresh or with nothing to send changes to.
    public let enabled: Bool

    public init(item: QueueItem, decisions: DecisionsState, enabled: Bool) {
        self.item = item.id
        repository = item.repository
        let latest = decisions.decisions.last {
            $0.item == item.id && $0.repository == item.repository && ($0.kind == .park || $0.kind == .unpark)
        }
        parked = latest?.kind == .park
        if case .tier(let number) = item.tier { tier = number } else { tier = nil }
        self.enabled = enabled
    }

    /// The numeric tiers the row may change to.
    public var tiers: [Int] { QueueItem.Tier.allowed.filter { $0 != tier } }

    /// Every action that may be sent now, in the order they are offered.
    public var available: [Action] {
        guard enabled else { return [] }
        return [parked ? .unpark : .park] + tiers.map(Action.tier)
    }

    public func allows(_ action: Action) -> Bool { available.contains(action) }

    /// Sends `action` for this row when it is allowed, and gives back what the service answered;
    /// nil, with nothing sent, when it is not.
    public func perform(_ action: Action, with actions: any BoardActions) async -> String? {
        guard allows(action) else { return nil }
        switch action {
        case .park: return await actions.setParked(item, true)
        case .unpark: return await actions.setParked(item, false)
        case .tier(let number): return await actions.setTier(item, to: number)
        }
    }
}

extension WorkspaceStrings {
    /// S-134's keys in the `Workspace` table: blockers, unlocks, the next step, accounts and actions.
    public static let traceKeys = [
        "workspace.trace.waits", "workspace.trace.unblocks", "workspace.trace.count.waits",
        "workspace.trace.count.unblocks", "workspace.trace.open", "workspace.trace.missing",
        "workspace.trace.ruling", "workspace.trace.ruling.open", "workspace.trace.ruling.none",
        "workspace.trace.next", "workspace.trace.next.answer", "workspace.trace.next.answer.unasked",
        "workspace.trace.next.work",
        "workspace.trace.next.wait", "workspace.trace.next.missing", "workspace.trace.next.cycle",
        "workspace.trace.back", "workspace.accounts.none", "workspace.accounts.paused",
        "workspace.accounts.cooling", "workspace.accounts.cooling.unknown", "workspace.accounts.unconfigured",
        "workspace.accounts.open", "workspace.actions", "workspace.actions.park", "workspace.actions.unpark",
        "workspace.actions.tier", "workspace.actions.tier.item", "workspace.actions.parked",
        "workspace.actions.off",
    ]

    /// "Waits on nothing", "Waits on 1 item", "Waits on 3 items".
    public static func waitCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.trace.count.waits", bundle: bundle), locale: locale, count)
    }

    /// "Unblocks nothing", "Unblocks 1 item", "Unblocks 3 items".
    public static func unblockCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.trace.count.unblocks", bundle: bundle), locale: locale, count)
    }

    /// A linked row's number, with its project where another project may show the same number.
    public static func traceNumber(_ link: TraceLink, among projects: [String] = [], bundle: Bundle? = nil) -> String {
        String(format: text("workspace.row.project", bundle: bundle), link.number,
               ProjectName.short(link.repository, among: projects))
    }

    /// A link's spoken name: "Open S-139 in alpha, Waiting on an item".
    public static func traceOpen(_ link: TraceLink, among projects: [String] = [], bundle: Bundle? = nil,
                                 boardBundle: Bundle? = nil) -> String {
        let state = boardBundle.map { link.status.word(bundle: $0) } ?? link.status.word
        return String(format: text("workspace.trace.open", bundle: bundle), traceNumber(link, among: projects, bundle: bundle), state)
    }

    /// The words for a wait the inspector cannot follow, or a ruling's line.
    public static func wait(_ wait: ItemTraceModel.Wait, bundle: Bundle? = nil) -> String {
        switch wait {
        case .item(let link): link.title
        case .missing(let key): String(format: text("workspace.trace.missing", bundle: bundle), key)
        case .ruling(let decision, let request):
            String(format: text(request == nil ? "workspace.trace.ruling.none" : "workspace.trace.ruling", bundle: bundle), decision)
        }
    }

    /// Next's target: "B-26 in beta", or where another project shows the same number (`shared`),
    /// the project first, "beta B-26" (S-170).
    public static func nextTarget(_ link: TraceLink, among projects: [String] = [], shared: Set<String> = [],
                                  bundle: Bundle? = nil) -> String {
        shared.contains(link.number)
            ? PolishProjectsStrings.nextTarget(link, among: projects, bundle: bundle)
            : traceNumber(link, among: projects, bundle: bundle)
    }
    /// The next step in words: "Answer D-12 to free this item", "Work B-26 in beta first: it is ready";
    /// S-170: "Work beta B-26 first: it is ready" where alpha also has a B-26.
    public static func nextStep(
        _ step: ItemTraceModel.NextStep, among projects: [String] = [], shared: Set<String> = [], bundle: Bundle? = nil,
        boardBundle: Bundle? = nil
    ) -> String {
        switch step {
        case .answer(let decision, _?):
            return String(format: text("workspace.trace.next.answer", bundle: bundle), decision)
        case .answer(let decision, nil):
            // B-42: no Inbox request is open, so there is nothing to answer yet.
            return String(format: text("workspace.trace.next.answer.unasked", bundle: bundle), decision)
        case .work(let link):
            return String(format: text("workspace.trace.next.work", bundle: bundle),
                          nextTarget(link, among: projects, shared: shared, bundle: bundle))
        case .waitFor(let link):
            let state = boardBundle.map { link.status.word(bundle: $0) } ?? link.status.word
            return String(format: text("workspace.trace.next.wait", bundle: bundle),
                          nextTarget(link, among: projects, shared: shared, bundle: bundle), state)
        case .missing(let key):
            return String(format: text("workspace.trace.next.missing", bundle: bundle), key)
        case .cycle(let numbers):
            // The loop in order, back to where it began: "S-20 → S-21 → S-20".
            return String(format: text("workspace.trace.next.cycle", bundle: bundle),
                          (numbers + numbers.prefix(1)).joined(separator: " → "))
        }
    }

    /// One account's reason it cannot start work now: "Codex is cooling for 2 hours".
    public static func accountBlock(
        _ block: ItemTraceModel.AccountBlock, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        let name = block.provider.displayName
        switch block.reason {
        case .paused:
            return String(format: text("workspace.accounts.paused", bundle: bundle), name)
        case .cooling(let remaining?):
            return String(format: text("workspace.accounts.cooling", bundle: bundle), locale: locale, name,
                          BoardStrings.duration(remaining, locale: locale))
        case .cooling(nil):
            return String(format: text("workspace.accounts.cooling.unknown", bundle: bundle), name)
        case .unconfigured:
            return String(format: text("workspace.accounts.unconfigured", bundle: bundle), name)
        case .reserve(let window, let used, let reserve):
            return String(format: text("workspace.accounts.reserve", bundle: bundle), locale: locale, name,
                          AccountsStrings.percent(used, locale: locale),
                          AccountsStrings.percent(Double(reserve), locale: locale),
                          WorkspaceStrings.windowName(window, bundle: bundle))
        case .pacing(let used, let pace):
            return String(format: text("workspace.accounts.pacing", bundle: bundle), locale: locale, name,
                          AccountsStrings.percent(used, locale: locale), AccountsStrings.percent(pace, locale: locale))
        case .unreadable:
            return String(format: text("workspace.accounts.unreadable", bundle: bundle), name)
        }
    }

    /// An action's words: "Park", "Unpark", "Tier 2".
    public static func action(_ action: ItemActionsModel.Action, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        switch action {
        case .park: text("workspace.actions.park", bundle: bundle)
        case .unpark: text("workspace.actions.unpark", bundle: bundle)
        case .tier(let number): String(format: text("workspace.actions.tier.item", bundle: bundle), locale: locale, number)
        }
    }

    /// A saved result's link from the wait it ended (S-163): "View the saved result of alpha/S-161".
    public static func savedResult(_ key: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.trace.result.spoken", bundle: bundle), key)
    }

    /// "Back to S-140".
    public static func traceBack(_ number: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.trace.back", bundle: bundle), number)
    }
}

/// What the inspector's trace does in the window (S-134). A capture passes none: everything is
/// drawn, nothing acts.
struct ItemTraceHandlers {
    /// Opens a prerequisite's or an unlocked row's detail, with Back to the row open now.
    var follow: ((String) -> Void)?
    /// Opens an Inbox request, such as an owed ruling.
    var openRequest: ((String) -> Void)?
    /// S-152: opens one blocker, its account's card or its setup check, with Projects keeping the row.
    var openAccount: ((AccountLink) -> Void)?
    /// S-171: opens a start blocker's remedy, the exact setting, with Back to this item.
    var followRoute: ((SettingRoute) -> Void)?
    /// Sends an action for the open row and gives back what the service answered.
    var perform: ((ItemActionsModel.Action) async -> String?)?
    /// S-138: the landing page's links.
    var landing = LandingHandlers()
}

/// Below the title: the item's landing once its worker reported one (S-138), then a waiting
/// item's next step, or why no account can start a ready one now.
struct ItemTraceCallout: View {
    let trace: ItemTraceModel
    let projects: [String]
    let handlers: ItemTraceHandlers

    var body: some View {
        if let landing = trace.landing {
            LandingCallout(model: landing, handlers: handlers.landing)
        }
        next
    }

    @ViewBuilder private var next: some View {
        if let step = trace.nextStep {
            callout(symbol: "arrow.turn.down.right", title: WorkspaceStrings.text("workspace.trace.next"),
                    lines: [WorkspaceStrings.nextStep(step, among: projects, shared: trace.sharedNumbers)]) {
                switch step {
                case .answer(_, let request?):
                    TraceActionButton(WorkspaceStrings.text("workspace.trace.ruling.open"), symbol: "tray") {
                        handlers.openRequest?(request)
                    }
                case .work(let link), .waitFor(let link):
                    TraceActionButton(WorkspaceStrings.nextTarget(link, among: projects, shared: trace.sharedNumbers),
                                      symbol: "arrow.right.circle") {
                        handlers.follow?(link.id)
                    }
                    .probedFrame("inspector.next.follow")
                    .accessibilityLabel(WorkspaceStrings.traceOpen(link, among: projects))
                case .answer, .missing, .cycle:
                    EmptyView()
                }
            }
        } else if let start = trace.start, start.isBlocked || !start.unknowns.isEmpty {
            // S-171: every reason a start would be refused, each with its remedy and a route to the
            // exact setting, with Back to this item; S-152's account links are among them.
            StartBlockersCallout(check: start, follow: handlers.followRoute)
        } else if let blocks = trace.noAccount {
            // S-152: each blocker is its own link, to the account's card or its setup check.
            callout(symbol: StatusRole.waiting.symbol, title: WorkspaceStrings.text("workspace.accounts.none"),
                    lines: []) {
                ForEach(blocks, id: \.provider) { block in
                    AccountBlockLink(block: block) { handlers.openAccount?($0) }
                }
            }
        }
    }

    private func callout<Action: View>(
        symbol: String, title: String, lines: [String], @ViewBuilder action: () -> Action
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(verbatim: title)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(StatusRole.waiting.role)
            }
            .typeStyle(.body)
            ForEach(lines, id: \.self) { line in
                Text(verbatim: line)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            action()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// Waiting for and Unblocks: each row it names, followed in one click; a ruling opens its request;
/// a row the queue does not hold is named and never followed.
struct ItemTraceLists: View {
    let trace: ItemTraceModel
    let projects: [String]
    let handlers: ItemTraceHandlers

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !trace.waits.isEmpty {
                section("workspace.trace.waits", count: WorkspaceStrings.waitCount(trace.waits.count)) {
                    ForEach(trace.waits) { wait in
                        switch wait {
                        case .item(let link):
                            linkRow(link)
                        case .ruling(_, let request):
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: StatusRole.attention.symbol)
                                    .foregroundStyle(StatusRole.attention.role)
                                    .accessibilityHidden(true)
                                Text(verbatim: WorkspaceStrings.wait(wait))
                                    .foregroundStyle(Palette.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 6)
                                if let request {
                                    TraceActionButton(WorkspaceStrings.text("workspace.trace.ruling.open"), symbol: "tray") {
                                        handlers.openRequest?(request)
                                    }
                                }
                            }
                            .typeStyle(.body)
                        case .missing(let key):
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Label(WorkspaceStrings.wait(wait), systemImage: "questionmark.circle")
                                    .italic()
                                    .foregroundStyle(Palette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 6)
                                // S-163: a prerequisite that has left the queue opens its saved result.
                                if trace.savedWaits.contains(key) {
                                    TraceActionButton(WorkspaceStrings.text("workspace.result.view"), symbol: "clock.arrow.circlepath") {
                                        handlers.follow?(key)
                                    }
                                    .accessibilityLabel(WorkspaceStrings.savedResult(key))
                                }
                            }
                            .typeStyle(.body)
                        }
                    }
                }
            }
            if !trace.unblocks.isEmpty {
                section("workspace.trace.unblocks", count: WorkspaceStrings.unblockCount(trace.unblocks.count)) {
                    ForEach(trace.unblocks) { linkRow($0) }
                }
            }
        }
    }

    private func section<Content: View>(_ key: String, count: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(WorkspaceStrings.text(key))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(count)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One named row: its number and project, title and state, opened in place by one click.
    private func linkRow(_ link: TraceLink) -> some View {
        Button {
            handlers.follow?(link.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(verbatim: WorkspaceStrings.traceNumber(link, among: projects))
                        .typeStyle(.detail)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(Color.accentColor)
                    StatusLine(status: link.status)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.textSecondary)
                }
                Text(verbatim: link.title)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WorkspaceStrings.traceOpen(link, among: projects))
        .accessibilityAddTraits(.isButton)
    }
}

/// The open row's changes as visible actions, the equivalents of its context menu: Park or
/// Unpark, and a numeric tier. What the service answered shows below them.
struct ItemTraceActions: View {
    let actions: ItemActionsModel
    let handlers: ItemTraceHandlers
    @State private var result: String?
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(WorkspaceStrings.text("workspace.actions"))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if actions.parked {
                Label(WorkspaceStrings.text("workspace.actions.parked"), systemImage: BoardStatus.parked.symbol)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // S-170: the two actions stack where one line cannot hold both.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    buttons
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 8) { buttons }
            }
            if !actions.enabled {
                Text(WorkspaceStrings.text("workspace.actions.off"))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let result {
                Text(verbatim: result)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: actions.item) { result = nil }
    }

    @ViewBuilder private var buttons: some View {
        let park: ItemActionsModel.Action = actions.parked ? .unpark : .park
        TraceActionButton(WorkspaceStrings.action(park), symbol: actions.parked ? "play.circle" : "parkingsign.circle") {
            run(park)
        }
        .disabled(!actions.allows(park))
        tierMenu
    }
    /// Change tier: a menu of the other numeric tiers, drawn as its face in a capture.
    @ViewBuilder private var tierMenu: some View {
        let title = WorkspaceStrings.text("workspace.actions.tier")
        let face = TraceActionFace(title: title, symbol: "dial.medium")
        if drawsForCapture {
            face.opacity(actions.enabled ? 1 : 0.45)
        } else {
            Menu {
                ForEach(actions.tiers, id: \.self) { tier in
                    Button(WorkspaceStrings.action(.tier(tier))) { run(.tier(tier)) }
                }
            } label: {
                face
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!actions.enabled)
            .accessibilityLabel(title)
        }
    }

    private func run(_ action: ItemActionsModel.Action) {
        guard let perform = handlers.perform else { return }
        Task { @MainActor in
            if let answer = await perform(action) { result = answer }
        }
    }
}

/// S-152: one account's reason it cannot start the item, as a link that wraps: to the account's
/// card, or to its setup check when that is the reason. Its spoken hint says where it goes.
struct AccountBlockLink: View {
    let block: ItemTraceModel.AccountBlock
    let open: (AccountLink) -> Void

    var body: some View {
        let link = AccountLink(block)
        Button { open(link) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: link.symbol)
                    .foregroundStyle(Color.accentColor)
                Text(verbatim: WorkspaceStrings.accountBlock(block))
                    .foregroundStyle(Palette.textPrimary)
                    .underline()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .typeStyle(.body)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(verbatim: WorkspaceStrings.accountLink(link)))
        .accessibilityIdentifier("blocker.\(block.provider.rawValue)")
    }
}

/// A secondary action in the inspector: words and symbol on the raised panel, no fill.
struct TraceActionButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            TraceActionFace(title: title, symbol: symbol)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

private struct TraceActionFace: View {
    let title: String
    let symbol: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Label(title, systemImage: symbol)
            .lineLimit(1)
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.accentColor.opacity(0.35)))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// A Projects row's context menu (S-134): the same changes the inspector offers, valid ones only.
struct ItemActionsContextMenu: View {
    let actions: ItemActionsModel
    let perform: (ItemActionsModel.Action) -> Void

    var body: some View {
        if actions.allows(.park) {
            Button(WorkspaceStrings.action(.park)) { perform(.park) }
        }
        if actions.allows(.unpark) {
            Button(WorkspaceStrings.action(.unpark)) { perform(.unpark) }
        }
        if actions.enabled {
            Menu(WorkspaceStrings.text("workspace.actions.tier")) {
                ForEach(actions.tiers, id: \.self) { tier in
                    Button(WorkspaceStrings.action(.tier(tier))) { perform(.tier(tier)) }
                }
            }
        }
    }
}

// MARK: Lanes (S-135)

/// What a lane card does in the window. A capture passes none: everything is drawn, nothing acts.
struct LaneCardHandlers {
    /// Opens the lane's rows.
    var open: ((LaneKey) -> Void)?
    /// Selects a row, which the inspector then shows.
    var select: ((String) -> Void)?
    /// Sets the kind filter every lane shares, or clears it with nil.
    var kind: ((QueueItem.ItemClass?) -> Void)?
    /// S-184: opens the lane showing exactly the rows one count names, or all of them for nil.
    var count: ((LaneKey, OpenCount?) -> Void)?
}

/// One lane: its name and project, its owner (always said, even when missing), how many items it
/// holds and how many are ready or waiting, a filter for each kind it holds, and its next eligible
/// item, which opens in the inspector.
struct LaneCard: View {
    let group: LaneGroup
    let showsProject: Bool
    let projects: [String]
    let query: WorkQuery
    let selected: String?
    /// Whether the card opens its lane: the overview's cards do, the opened lane's own does not.
    let opens: Bool
    let handlers: LaneCardHandlers
    /// S-184: whether the lane's repository declares no lanes, which the callout above says once, so
    /// the card repeats neither that its lane is undeclared nor that its owner is unknown.
    var explained = false
    /// S-184: in the opened lane, the count whose rows are listed (nil for all of them).
    var shown: OpenCount??

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: PolishProjectsStrings.laneName(group.key))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                if showsProject {
                    Label(ProjectName.short(group.key.repository, among: projects), systemImage: "folder")
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                }
                if !group.declared, !group.key.isUnassigned, !explained {
                    Label(WorkspaceStrings.text("workspace.lane.undeclared"), systemImage: "questionmark.square.dashed")
                        .typeStyle(.detail)
                        .foregroundStyle(StatusRole.attention.role)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if opens {
                    Button {
                        handlers.open?(group.key)
                    } label: {
                        Label(WorkspaceStrings.text("workspace.lane.open.short"), systemImage: "chevron.right")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(WorkspaceQuietStyle())
                    .accessibilityLabel(WorkspaceStrings.laneOpen(group.key))
                }
            }
            if !group.key.isUnassigned, !explained {
                owner
            }
            OpenTotalsChips(totals: group.totals, scope: PolishProjectsStrings.laneName(group.key), shown: shown,
                            open: handlers.count.map { count in { count(group.key, $0) } })
            if !group.kinds.isEmpty {
                HStack(spacing: 8) {
                    ForEach(group.kinds, id: \.kind) { kind in
                        kindChip(kind)
                    }
                }
            }
            next
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PolishProjectsStrings.laneSummary(
            group, project: showsProject ? ProjectName.short(group.key.repository, among: projects) : nil,
            narrowed: query.narrows, explained: explained))
    }

    /// The owner, or in amber that no one is named or the source does not say.
    private var owner: some View {
        let named: Bool = if case .named = group.owner { true } else { false }
        return Label(WorkspaceStrings.laneOwner(group.owner), systemImage: named ? "person.crop.circle" : "person.crop.circle.badge.questionmark")
            .typeStyle(.body)
            .foregroundStyle(named ? Palette.textPrimary : StatusRole.attention.role)
            .lineLimit(1)
    }

    /// A kind the lane holds, with its count: choosing it filters every lane by that kind, and
    /// choosing the active one clears the filter.
    private func kindChip(_ entry: LaneGroup.KindCount) -> some View {
        let active = query.filters.kind == entry.kind
        return Button {
            handlers.kind?(active ? nil : entry.kind)
        } label: {
            ChipLabel(text: WorkspaceStrings.laneKind(entry), symbol: active ? "line.3.horizontal.decrease" : nil, active: active,
                      opensMenu: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(active ? WorkspaceStrings.text("workspace.lane.kind.clear")
                                   : WorkspaceStrings.laneKindFilter(entry.kind))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// The first eligible row in source order, which opens in the inspector; or why there is none.
    @ViewBuilder private var next: some View {
        if let row = group.next {
            Button {
                handlers.select?(row.id)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.forward.circle")
                        .foregroundStyle(StatusRole.landed.role)
                    Text(WorkspaceStrings.laneNext(row))
                        .foregroundStyle(Palette.textPrimary)
                        .fontWeight(row.id == selected ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .typeStyle(.body)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(WorkspaceStrings.laneNext(row))
            .accessibilityAddTraits(row.id == selected ? .isSelected : [])
        } else {
            Label(WorkspaceStrings.laneNoNext(group, narrowed: query.narrows), systemImage: "minus.circle")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(2)
        }
    }
}

/// What the lanes cannot vouch for: repositories that declare no lanes, lanes only rows name,
/// work with no lane and lane entries that could not be read.
struct LaneCoverageCallout: View {
    let gaps: [LaneCoverageGap]
    let projects: [String]
    /// S-184: opens the work source's settings, which supply the lanes; nil in a capture.
    var setUp: (() -> Void)?
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        // S-184: repositories that declare no lanes are named in one line, with one way to set them up.
        let undeclared = gaps.compactMap { if case let .notDeclared(repository) = $0 { repository } else { nil } }
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(WorkspaceStrings.text("workspace.lanes.coverage"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
            } icon: {
                Image(systemName: StatusRole.attention.symbol)
                    .foregroundStyle(StatusRole.attention.role)
            }
            .typeStyle(.body)
            if !undeclared.isEmpty {
                Text(PolishProjectsStrings.undeclared(undeclared.map { ProjectName.short($0, among: projects) }))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .probedFrame("lanes.undeclared")
            }
            ForEach(gaps.filter { if case .notDeclared = $0 { false } else { true } }, id: \.self) { gap in
                Text(WorkspaceStrings.laneCoverage(gap, among: projects))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !undeclared.isEmpty {
                Button {
                    setUp?()
                } label: {
                    Label(PolishProjectsStrings.text("projects.lanes.setUp"), systemImage: "gearshape")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(WorkspaceQuietStyle())
                .disabled(setUp == nil && !drawsForCapture)
                .padding(.top, 2)
                .probedFrame("lanes.setUp")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WorkspaceStrings.text("workspace.lanes.coverage"))
    }
}

extension WorkspaceStrings {
    /// S-135's keys in the `Workspace` table: the tabs, each lane's parts and the coverage gaps.
    public static let laneKeys = [
        "workspace.tabs", "workspace.tab.queue", "workspace.tab.lanes", "workspace.lanes.list",
        "workspace.lane.unassigned", "workspace.lane.owner", "workspace.lane.owner.none",
        "workspace.lane.owner.notSupplied", "workspace.lane.undeclared", "workspace.lane.next",
        "workspace.lane.next.none", "workspace.lane.empty", "workspace.lane.empty.filtered", "workspace.lane.kind",
        "workspace.lane.kind.filter", "workspace.lane.kind.clear", "workspace.lane.open", "workspace.lane.open.short",
        "workspace.lane.back", "workspace.lane.withOwner", "workspace.lane.summary", "workspace.lanes.coverage",
        "workspace.lanes.coverage.notDeclared", "workspace.lanes.coverage.undeclared",
        "workspace.lanes.coverage.unassigned", "workspace.lanes.coverage.refused",
    ]

    /// "Queue", "Lanes".
    public static func tab(_ tab: ProjectTab, bundle: Bundle? = nil) -> String {
        text("workspace.tab.\(tab.rawValue)", bundle: bundle)
    }

    /// The lane's name as the source gives it, or "No lane" for work with none.
    public static func laneName(_ key: LaneKey, bundle: Bundle? = nil) -> String {
        key.isUnassigned ? text("workspace.lane.unassigned", bundle: bundle) : key.lane
    }

    /// "Owner: Ana", "No owner named", "Owner not supplied by the source".
    public static func laneOwner(_ owner: LaneGroup.Owner, bundle: Bundle? = nil) -> String {
        switch owner {
        case .named(let name): String(format: text("workspace.lane.owner", bundle: bundle), name)
        case .unnamed: text("workspace.lane.owner.none", bundle: bundle)
        case .notSupplied: text("workspace.lane.owner.notSupplied", bundle: bundle)
        }
    }

    /// "Next: S-139 Record each landing route".
    public static func laneNext(_ row: ProjectsListModel.Row, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.lane.next", bundle: bundle), row.number, row.title)
    }

    /// Why a lane has no next item: it is empty, nothing in it matches, or nothing in it is ready.
    public static func laneNoNext(_ group: LaneGroup, narrowed: Bool, bundle: Bundle? = nil) -> String {
        guard group.rows.isEmpty else { return text("workspace.lane.next.none", bundle: bundle) }
        return text(narrowed ? "workspace.lane.empty.filtered" : "workspace.lane.empty", bundle: bundle)
    }

    /// A kind's chip: "Slice 2". `boardBundle` holds the kind's name, in the `Board` table.
    public static func laneKind(
        _ entry: LaneGroup.KindCount, bundle: Bundle? = nil, boardBundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        String(format: text("workspace.lane.kind", bundle: bundle), locale: locale,
               BoardStrings.className(entry.kind, bundle: boardBundle), entry.count)
    }

    /// A kind chip's spoken name: "Show only Slice in every lane".
    public static func laneKindFilter(
        _ kind: QueueItem.ItemClass, bundle: Bundle? = nil, boardBundle: Bundle? = nil
    ) -> String {
        String(format: text("workspace.lane.kind.filter", bundle: bundle), BoardStrings.className(kind, bundle: boardBundle))
    }

    /// The open action's spoken name: "Open lane LOOP".
    public static func laneOpen(_ key: LaneKey, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.lane.open", bundle: bundle), laneName(key, bundle: bundle))
    }

    /// A lane's spoken summary: "LOOP in alpha. Owner: Ana. 3 items, 1 ready, 1 waiting. Next: …".
    public static func laneSummary(
        _ group: LaneGroup, project: String? = nil, narrowed: Bool = false, bundle: Bundle? = nil,
        locale: Locale = .current
    ) -> String {
        let name = laneName(group.key, bundle: bundle)
        var title = project.map { String(format: text("workspace.row.project", bundle: bundle), name, $0) } ?? name
        if !group.key.isUnassigned {
            title = String(format: text("workspace.lane.withOwner", bundle: bundle), title, laneOwner(group.owner, bundle: bundle))
        }
        let next = group.next.map { laneNext($0, bundle: bundle) } ?? laneNoNext(group, narrowed: narrowed, bundle: bundle)
        return String(format: text("workspace.lane.summary", bundle: bundle), title,
                      items(group.total, bundle: bundle, locale: locale), ready(group.ready, bundle: bundle, locale: locale),
                      waiting(group.waiting, bundle: bundle, locale: locale), next)
    }

    /// One coverage gap in words.
    public static func laneCoverage(
        _ gap: LaneCoverageGap, among projects: [String] = [], bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        switch gap {
        case .notDeclared(let repository):
            String(format: text("workspace.lanes.coverage.notDeclared", bundle: bundle),
                   ProjectName.short(repository, among: projects))
        case .undeclared(let count):
            String(format: text("workspace.lanes.coverage.undeclared", bundle: bundle), locale: locale, count)
        case .unassigned(let count):
            String(format: text("workspace.lanes.coverage.unassigned", bundle: bundle), locale: locale, count)
        case .refused(let count):
            String(format: text("workspace.lanes.coverage.refused", bundle: bundle), locale: locale, count)
        }
    }
}

// MARK: Roadmap (S-136)

/// What a release card does in the window. A capture passes none: everything is drawn, nothing acts.
struct ReleaseCardHandlers {
    /// Opens the release's slices and rows.
    var open: ((ReleaseKey) -> Void)?
    /// Selects a row, which the inspector then shows.
    var select: ((String) -> Void)?
    /// S-184: opens the release showing exactly the open rows one count names, or all for nil.
    var count: ((ReleaseKey, OpenCount?) -> Void)?
    /// S-184: opens the release showing exactly its recorded slices in one state, or all for nil.
    var slices: ((ReleaseKey, SliceRecord.State?) -> Void)?
}

/// One release: its version, where it stands and its project; its recorded slices as landed,
/// parked and open, read from the source and never from the queue; how much history that is; its
/// features; then the open queue's share, kept apart, and its next candidate or why there is none.
struct ReleaseCard: View {
    let group: ReleaseGroup
    let showsProject: Bool
    let projects: [String]
    let narrowed: Bool
    let selected: String?
    /// Whether the card opens its release: the overview's cards do, the opened release's own does not.
    let opens: Bool
    let handlers: ReleaseCardHandlers
    /// S-184: in the opened release, the count whose rows are listed (nil for all of them).
    var shown: OpenCount??
    /// S-184: in the opened release, the slice state listed (nil for every slice).
    var shownSlices: SliceRecord.State??

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: WorkspaceStrings.releaseName(group.key))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                if group.kind != .unversioned {
                    Label(WorkspaceStrings.releaseKind(group.kind), systemImage: Self.symbol(group.kind))
                        .typeStyle(.detail)
                        .foregroundStyle(group.kind == .current ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Palette.textSecondary))
                        .lineLimit(1)
                }
                if showsProject {
                    Label(ProjectName.short(group.key.repository, among: projects), systemImage: "folder")
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if opens {
                    Button {
                        handlers.open?(group.key)
                    } label: {
                        Label(WorkspaceStrings.text("workspace.lane.open.short"), systemImage: "chevron.right")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(WorkspaceQuietStyle())
                    .accessibilityLabel(WorkspaceStrings.releaseOpen(group.key))
                }
            }
            // S-184: what the release's history counts out of, apart from the open queue below it.
            ReleaseHistoryCounts(group: group, shown: shownSlices,
                                 open: handlers.slices.map { slices in { slices(group.key, $0) } })
            if let history = WorkspaceStrings.releaseHistory(group.history) {
                attention(history, symbol: "clock.badge.questionmark")
            }
            if group.stale {
                attention(WorkspaceStrings.text("workspace.release.stale"), symbol: StatusRole.attention.symbol)
            }
            ForEach(group.features, id: \.id) { feature in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: [feature.id, feature.title].compactMap { $0 }.joined(separator: " "))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(WorkspaceStrings.releaseFeature(feature))
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                .typeStyle(.detail)
                .accessibilityElement(children: .combine)
            }
            Text(PolishProjectsStrings.text("projects.totals.queue"))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            OpenTotalsChips(totals: group.totals, scope: WorkspaceStrings.releaseName(group.key), shown: shown,
                            stale: group.stale, open: handlers.count.map { count in { count(group.key, $0) } })
            next
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PolishProjectsStrings.releaseSummary(
            group, project: showsProject ? ProjectName.short(group.key.repository, among: projects) : nil,
            narrowed: narrowed))
    }

    static func symbol(_ kind: ReleaseGroup.Kind) -> String {
        switch kind {
        case .current: "flag.fill"
        case .upcoming: "calendar"
        case .parked: "pause.circle"
        case .unversioned: "tray"
        }
    }

    private func attention(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .typeStyle(.body)
            .foregroundStyle(StatusRole.attention.role)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The first eligible row in source order, which opens in the inspector; or why there is none.
    @ViewBuilder private var next: some View {
        if let row = group.next {
            Button {
                handlers.select?(row.id)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.forward.circle")
                        .foregroundStyle(StatusRole.landed.role)
                    Text(WorkspaceStrings.laneNext(row))
                        .foregroundStyle(Palette.textPrimary)
                        .fontWeight(row.id == selected ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .typeStyle(.body)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(WorkspaceStrings.laneNext(row))
            .accessibilityAddTraits(row.id == selected ? .isSelected : [])
        } else if let reason = group.noNext(narrowed: narrowed) {
            Label(WorkspaceStrings.releaseNoNext(reason), systemImage: "minus.circle")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(2)
        }
    }
}

/// A release's slices as one bar: landed in green, parked in lavender, open as an outline. The
/// words beside it carry the same counts.
struct ReleaseProgressBar: View {
    let progress: ReleaseGroup.Progress

    var body: some View {
        GeometryReader { proxy in
            let total = max(1, progress.total)
            let unit = proxy.size.width / CGFloat(total)
            HStack(spacing: 0) {
                Rectangle().fill(StatusRole.landed.role).frame(width: unit * CGFloat(progress.landed))
                Rectangle().fill(StatusRole.waiting.role).frame(width: unit * CGFloat(progress.parked))
                Spacer(minLength: 0)
            }
            .clipShape(Capsule())
            .background(Capsule().strokeBorder(Palette.textSecondary, lineWidth: 1))
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// An opened release's recorded slices, each with its state in words and a symbol.
struct ReleaseSliceList: View {
    let slices: [SliceRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(WorkspaceStrings.text("workspace.release.slices.header"))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            ForEach(slices, id: \.id) { slice in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: Self.symbol(slice.state))
                        .foregroundStyle(slice.state == .landed ? StatusRole.landed.role : Palette.textSecondary)
                    Text(verbatim: slice.shownID)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textSecondary)
                    Text(verbatim: slice.title ?? "")
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(WorkspaceStrings.sliceState(slice.state))
                        .foregroundStyle(Palette.textSecondary)
                }
                .typeStyle(.body)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(WorkspaceStrings.sliceSummary(slice))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    static func symbol(_ state: SliceRecord.State) -> String {
        switch state {
        case .landed: StatusRole.landed.symbol
        case .parked: "pause.circle"
        case .open: "circle.dashed"
        }
    }
}

/// What the roadmap cannot vouch for: repositories that send no release records, versions with no
/// record and release entries that could not be read.
struct RoadmapCoverageCallout: View {
    let gaps: [RoadmapCoverageGap]
    let projects: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(WorkspaceStrings.text("workspace.roadmap.coverage"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
            } icon: {
                Image(systemName: StatusRole.attention.symbol)
                    .foregroundStyle(StatusRole.attention.role)
            }
            .typeStyle(.body)
            ForEach(gaps, id: \.self) { gap in
                Text(WorkspaceStrings.roadmapCoverage(gap, among: projects))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

extension WorkspaceStrings {
    /// S-136's keys in the `Workspace` table: the Roadmap tab, each release's parts and the gaps.
    public static let releaseKeys = [
        "workspace.tab.roadmap", "workspace.roadmap.list", "workspace.release.unversioned",
        "workspace.release.kind.current", "workspace.release.kind.upcoming", "workspace.release.kind.parked",
        "workspace.release.withKind", "workspace.release.count.slices", "workspace.release.count.landed",
        "workspace.release.count.parked", "workspace.release.count.open", "workspace.release.count.queued",
        "workspace.release.feature", "workspace.release.history.partial", "workspace.release.history.unavailable",
        "workspace.release.stale", "workspace.release.next.stale", "workspace.release.next.empty",
        "workspace.release.next.parked", "workspace.release.next.filtered", "workspace.release.next.notReady",
        "workspace.release.open", "workspace.release.back", "workspace.release.slices.header",
        "workspace.release.slice.landed", "workspace.release.slice.open", "workspace.release.slice.parked",
        "workspace.release.slice.summary", "workspace.release.progress", "workspace.release.queueLine",
        "workspace.release.summary",
        "workspace.roadmap.coverage", "workspace.roadmap.coverage.notSupplied", "workspace.roadmap.coverage.unrecorded",
        "workspace.roadmap.coverage.refused",
    ]

    /// The release's version as the source gives it, or "No version" for work with none.
    public static func releaseName(_ key: ReleaseKey, bundle: Bundle? = nil) -> String {
        key.isUnversioned ? text("workspace.release.unversioned", bundle: bundle) : key.version
    }

    /// "Current release", "Upcoming", "Parked"; unversioned work has its name instead.
    public static func releaseKind(_ kind: ReleaseGroup.Kind, bundle: Bundle? = nil) -> String {
        kind == .unversioned ? text("workspace.release.unversioned", bundle: bundle)
            : text("workspace.release.kind.\(kind.rawValue)", bundle: bundle)
    }

    /// "No slices recorded", "1 slice", "7 slices".
    public static func releaseSlices(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.release.count.slices", bundle: bundle), locale: locale, count)
    }

    /// "None landed", "4 landed".
    public static func releaseLanded(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.release.count.landed", bundle: bundle), locale: locale, count)
    }

    /// "None parked", "1 parked".
    public static func releaseParked(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.release.count.parked", bundle: bundle), locale: locale, count)
    }

    /// "None open", "2 open".
    public static func releaseOpenCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.release.count.open", bundle: bundle), locale: locale, count)
    }

    /// "Nothing in the queue", "3 in the queue": the open rows, apart from the release's progress.
    public static func queued(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.release.count.queued", bundle: bundle), locale: locale, count)
    }

    /// A feature's slices: "4 slices, 2 landed".
    public static func releaseFeature(
        _ feature: ReleaseGroup.Feature, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        String(format: text("workspace.release.feature", bundle: bundle),
               releaseSlices(feature.total, bundle: bundle, locale: locale),
               releaseLanded(feature.landed, bundle: bundle, locale: locale))
    }

    /// What the group cannot show of its history, or nil when it can show all of it.
    public static func releaseHistory(_ history: ReleaseGroup.History, bundle: Bundle? = nil) -> String? {
        switch history {
        case .complete, .none: nil
        case .partial: text("workspace.release.history.partial", bundle: bundle)
        case .unavailable: text("workspace.release.history.unavailable", bundle: bundle)
        }
    }

    /// Why a group offers no next candidate.
    public static func releaseNoNext(_ reason: ReleaseGroup.NoNext, bundle: Bundle? = nil) -> String {
        text("workspace.release.next.\(reason)", bundle: bundle)
    }

    /// The open action's spoken name: "Open release v1.4.0".
    public static func releaseOpen(_ key: ReleaseKey, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.release.open", bundle: bundle), releaseName(key, bundle: bundle))
    }

    /// "Landed", "Open", "Parked".
    public static func sliceState(_ state: SliceRecord.State, bundle: Bundle? = nil) -> String {
        text("workspace.release.slice.\(state.rawValue)", bundle: bundle)
    }

    /// A recorded slice's spoken line: "S-135 Browse lanes: Landed".
    public static func sliceSummary(_ slice: SliceRecord, bundle: Bundle? = nil) -> String {
        let name = [slice.shownID, slice.title].compactMap { $0 }.joined(separator: " ")
        return String(format: text("workspace.release.slice.summary", bundle: bundle), name, sliceState(slice.state, bundle: bundle))
    }

    /// The progress in words: "7 slices, 4 landed, 1 parked, 2 open".
    public static func releaseProgress(
        _ progress: ReleaseGroup.Progress, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        String(format: text("workspace.release.progress", bundle: bundle),
               releaseSlices(progress.total, bundle: bundle, locale: locale),
               releaseLanded(progress.landed, bundle: bundle, locale: locale),
               releaseParked(progress.parked, bundle: bundle, locale: locale),
               releaseOpenCount(progress.open, bundle: bundle, locale: locale))
    }

    /// A release's spoken summary, sentence by sentence: "v1.4.0, Current release in alpha. 7 slices,
    /// 4 landed, 1 parked, 2 open. 3 in the queue, None ready, 3 waiting. Nothing here is ready…".
    public static func releaseSummary(
        _ group: ReleaseGroup, project: String? = nil, narrowed: Bool = false, bundle: Bundle? = nil,
        locale: Locale = .current
    ) -> String {
        var title = releaseName(group.key, bundle: bundle)
        if group.kind != .unversioned {
            title = String(format: text("workspace.release.withKind", bundle: bundle), title, releaseKind(group.kind, bundle: bundle))
        }
        if let project { title = String(format: text("workspace.row.project", bundle: bundle), title, project) }
        let queue = String(format: text("workspace.release.queueLine", bundle: bundle),
                           queued(group.queued, bundle: bundle, locale: locale), ready(group.ready, bundle: bundle, locale: locale),
                           waiting(group.waiting, bundle: bundle, locale: locale))
        let next = group.next.map { laneNext($0, bundle: bundle) }
            ?? group.noNext(narrowed: narrowed).map { releaseNoNext($0, bundle: bundle) }
        let parts = [title, group.progress.map { releaseProgress($0, bundle: bundle, locale: locale) },
                     releaseHistory(group.history, bundle: bundle),
                     group.stale ? text("workspace.release.stale", bundle: bundle) : nil, queue, next].compactMap { $0 }
        return parts.dropFirst().reduce(parts[0]) { String(format: text("workspace.release.summary", bundle: bundle), $0, $1) }
    }

    /// One roadmap coverage gap in words.
    public static func roadmapCoverage(
        _ gap: RoadmapCoverageGap, among projects: [String] = [], bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        switch gap {
        case .notSupplied(let repository):
            String(format: text("workspace.roadmap.coverage.notSupplied", bundle: bundle),
                   ProjectName.short(repository, among: projects))
        case .unrecorded(let count):
            String(format: text("workspace.roadmap.coverage.unrecorded", bundle: bundle), locale: locale, count)
        case .refused(let count):
            String(format: text("workspace.roadmap.coverage.refused", bundle: bundle), locale: locale, count)
        }
    }
}

private struct CaptureReleaseKey: EnvironmentKey {
    static let defaultValue: ReleaseKey? = nil
}

extension EnvironmentValues {
    /// The release a capture draws opened from the Roadmap tab (S-136); nil for every release.
    public var captureRelease: ReleaseKey? {
        get { self[CaptureReleaseKey.self] }
        set { self[CaptureReleaseKey.self] = newValue }
    }
}

private struct CaptureLaneKey: EnvironmentKey {
    static let defaultValue: LaneKey? = nil
}

extension EnvironmentValues {
    /// The lane a capture draws opened from the Lanes tab (S-135); nil for every lane.
    public var captureLane: LaneKey? {
        get { self[CaptureLaneKey.self] }
        set { self[CaptureLaneKey.self] = newValue }
    }
}

// MARK: Visible selections (S-167)

/// The inspector for a selection the open tab does not show (S-167): what it is, why it is not
/// here and the one action that shows it again. It offers nothing else, so neither a button nor a
/// keyboard default can act on the hidden item.
struct HiddenSelectionPrompt: View {
    let hidden: ProjectsInspection.Hidden
    /// Shows the selection again; nil in a capture.
    var show: (() -> Void)?
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: Self.headline(hidden.reason))
                .font(.system(size: TypeScale.numeral, weight: .regular))
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(PolishProjectsStrings.hiddenTitle(hidden))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .probedFrame("hidden.title")
                Text(PolishProjectsStrings.hiddenReason(hidden.reason))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                show?()
            } label: {
                Label(PolishProjectsStrings.hiddenAction(hidden), systemImage: Self.symbol(hidden.reason))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(WorkspaceQuietStyle())
            .disabled(show == nil && !drawsForCapture)
            .probedFrame("hidden.show")
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PolishProjectsStrings.hiddenTitle(hidden))
    }

    static func headline(_ reason: ProjectsInspection.Hidden.Reason) -> String {
        switch reason {
        case .narrowed: "line.3.horizontal.decrease.circle"
        case .page: "doc.on.doc"
        case .tab, .results: "eye.slash"
        }
    }
    static func symbol(_ reason: ProjectsInspection.Hidden.Reason) -> String {
        switch reason {
        case .narrowed: "xmark.circle"
        case .tab, .results: "list.number"
        case .page: "arrow.uturn.backward"
        }
    }
}

/// The inspector with nothing selected on Lanes, Roadmap or Results (S-167): how to choose there.
struct SelectionPrompt: View {
    let prompt: ProjectsInspection.Prompt

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "sidebar.right")
                .font(.system(size: TypeScale.numeral, weight: .regular))
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            Text(PolishProjectsStrings.prompt(prompt))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .probedFrame("prompt")
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Above a target a link opened outside the search and filters (S-167): that it is not in the
/// list, and the action that brings the list to it.
struct LinkedTargetNote: View {
    /// Clears the search and filters; nil in a capture.
    var clear: (() -> Void)?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                note
                Spacer(minLength: 8)
                action
            }
            VStack(alignment: .leading, spacing: 8) {
                note
                action
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .contain)
        .probedFrame("linked")
    }

    private var note: some View {
        Label(PolishProjectsStrings.text("projects.linked"), systemImage: "link")
            .typeStyle(.body)
            .foregroundStyle(Palette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var action: some View {
        Button {
            clear?()
        } label: {
            Label(PolishProjectsStrings.text("projects.hidden.clear"), systemImage: "xmark.circle")
        }
        .buttonStyle(WorkspaceQuietStyle())
        .fixedSize()
    }
}

// MARK: Target and trail (S-169)
/// What a trace says about where it is and how to get back (S-169): the followed item by its number
/// and project, the queue row it started from, the stop Back returns to and how many steps lead to
/// the queue. Stops are named by queue key, so two projects' B-26 are never taken for each other,
/// and a target the last refresh no longer lists stays missing rather than resolving to another row.
public struct TraceTrail: Equatable, Sendable {
    /// One stop: a queue key, or none for a trace begun with nothing selected.
    public struct Stop: Equatable, Sendable {
        public let key: String?
        /// The project's own number, the queue key once the queue has dropped it, or nil for none.
        public let number: String?
        /// The repository that holds it, where the queue or its stored attempts say.
        public let repository: String?
        /// That repository's short name among the queue's projects.
        public let project: String?
    }
    /// The followed item now in the inspector.
    public let target: Stop
    /// The queue row the trace started from: where Return to queue goes.
    public let origin: Stop
    /// The selection Back returns to.
    public let back: Stop
    /// How many Backs lead to the queue row.
    public let steps: Int
    /// Whether the target is neither in the queue nor a stored attempt: nothing stands in for it.
    public let missing: Bool

    /// The trail of a trace in `snapshot`, nil without one. `trail` is `Navigation.trail`, and
    /// `target` the followed selection.
    public init?(snapshot: CroisquesseinSnapshot, trail: [Navigation.TraceStep], target: String?, projects: [String]) {
        guard let first = trail.first, let last = trail.last else { return nil }
        func short(_ repository: String?) -> String? { repository.map { ProjectName.short($0, among: projects) } }
        func stop(_ key: String?, project: String?) -> Stop {
            guard let key else { return Stop(key: nil, number: nil, repository: project, project: short(project)) }
            if let row = snapshot.queue.items.first(where: { $0.id == key }) {
                return Stop(key: key, number: row.shownID, repository: row.repository, project: short(row.repository))
            }
            if let saved = ResultDetailModel(snapshot: snapshot, selection: key), saved.result != nil {
                return Stop(key: key, number: saved.number, repository: saved.repository, project: short(saved.repository))
            }
            return Stop(key: key, number: key, repository: nil, project: nil)
        }
        self.target = stop(target, project: last.project)
        origin = stop(first.item, project: first.project)
        back = stop(last.item, project: last.project)
        steps = trail.count
        missing = target.map { key in
            !snapshot.queue.items.contains { $0.id == key }
                && ResultDetailModel(snapshot: snapshot, selection: key)?.result == nil
        } ?? true
    }

    /// Whether the followed item sits in another project than the row the trace started from.
    public var crossesProjects: Bool { target.repository != origin.repository }
}

/// Strings in the `PolishProjects` table, `Resources/PolishProjects.xcstrings` (S-167).
public enum PolishProjectsStrings {
    public static let table = "PolishProjects"
    public static let keys = [
        "projects.hidden.title", "projects.hidden.title.project", "projects.hidden.narrowed",
        "projects.hidden.tab.lanes", "projects.hidden.tab.roadmap", "projects.hidden.results",
        "projects.hidden.clear", "projects.hidden.queue", "projects.hidden.queue.project",
        "projects.prompt.lanes", "projects.prompt.roadmap", "projects.prompt.results", "projects.linked",
    ] + matchKeys + trailKeys + briefKeys + startKeys + scopeKeys + totalsKeys + overviewKeys
    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }
    /// S-169's keys: the trail above a followed item and the review actions it names.
    public static let trailKeys = [
        "projects.trail.stop", "projects.trail.from", "projects.trail.steps", "projects.trail.return",
        "projects.trail.return.label", "projects.trail.work", "projects.trail.workProject",
        "projects.trail.inspector", "projects.trail.missing", "projects.trail.missing.detail",
    ]
    /// S-170's keys: the one notice for an item that has only its title, and Next's project-first target.
    public static let briefKeys = [
        "projects.titleOnly", "projects.titleOnly.none", "projects.titleOnly.empty", "projects.titleOnly.locator",
        "projects.next.target",
    ]
    /// Why only the title is shown, from what the source said about the brief (S-170). A dropped
    /// detail gives the reader's own reason; prose is never title-only.
    public static func titleOnlyReason(_ brief: ItemInspectorModel.Brief, bundle: Bundle? = nil) -> String {
        switch brief {
        case .none, .prose: text("projects.titleOnly.none", bundle: bundle)
        case .emptyAtSource: text("projects.titleOnly.empty", bundle: bundle)
        case .locatorOnly: text("projects.titleOnly.locator", bundle: bundle)
        case .rejected(let warning): WorkspaceStrings.text("workspace.inspector.detail.\(warning.rawValue)", bundle: bundle)
        }
    }
    /// Next's target where another project shows the same number (S-170): "beta B-26", project first
    /// and never split across lines.
    public static func nextTarget(_ link: TraceLink, among projects: [String] = [], bundle: Bundle? = nil) -> String {
        String(format: text("projects.next.target", bundle: bundle), ProjectName.short(link.repository, among: projects),
               link.number)
    }
    /// "B-26 in beta"; a stop with no number is Projects itself, and one with no project its number.
    public static func stop(_ stop: TraceTrail.Stop, bundle: Bundle? = nil) -> String {
        guard let number = stop.number else {
            return stop.project ?? WorkspaceStrings.text("workspace.projects", bundle: bundle)
        }
        guard let project = stop.project else { return number }
        return String(format: text("projects.trail.stop", bundle: bundle), number, project)
    }
    /// "Followed from S-139 in alpha".
    public static func from(_ trail: TraceTrail, bundle: Bundle? = nil) -> String {
        String(format: text("projects.trail.from", bundle: bundle), stop(trail.origin, bundle: bundle))
    }
    /// "1 step back to the queue", "2 steps back to the queue".
    public static func steps(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("projects.trail.steps", bundle: bundle), locale: locale, count)
    }
    /// The one Back along the trail: "Back to S-139 in alpha".
    public static func back(_ trail: TraceTrail, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.traceBack(stop(trail.back, bundle: bundle), bundle: bundle)
    }
    /// Return to queue's spoken name: "Return to S-139 in alpha in the queue".
    public static func returnLabel(_ trail: TraceTrail, bundle: Bundle? = nil) -> String {
        String(format: text("projects.trail.return.label", bundle: bundle), stop(trail.origin, bundle: bundle))
    }
    /// The followed item's review: "Work B-26 in beta".
    public static func work(_ trail: TraceTrail, bundle: Bundle? = nil) -> String {
        String(format: text("projects.trail.work", bundle: bundle), stop(trail.target, bundle: bundle))
    }
    /// The header's project review while a trace is open: "Work alpha".
    public static func workProject(_ project: String, bundle: Bundle? = nil) -> String {
        String(format: text("projects.trail.workProject", bundle: bundle), project)
    }
    /// The followed item's spoken name: "Details for B-26 in beta, followed from S-139 in alpha".
    public static func inspector(_ trail: TraceTrail, bundle: Bundle? = nil) -> String {
        String(format: text("projects.trail.inspector", bundle: bundle), stop(trail.target, bundle: bundle),
               stop(trail.origin, bundle: bundle))
    }
    /// "beta/B-26 is no longer in the queue".
    public static func missing(_ trail: TraceTrail, bundle: Bundle? = nil) -> String {
        String(format: text("projects.trail.missing", bundle: bundle), stop(trail.target, bundle: bundle))
    }

    /// "S-12 is not shown here", or "B-26 in beta is not shown here" across all projects.
    public static func hiddenTitle(_ hidden: ProjectsInspection.Hidden, bundle: Bundle? = nil) -> String {
        if let project = hidden.project {
            return String(format: text("projects.hidden.title.project", bundle: bundle), hidden.number, project)
        }
        return String(format: text("projects.hidden.title", bundle: bundle), hidden.number)
    }

    /// Why the open tab does not show it.
    public static func hiddenReason(_ reason: ProjectsInspection.Hidden.Reason, bundle: Bundle? = nil) -> String {
        switch reason {
        case .narrowed: text("projects.hidden.narrowed", bundle: bundle)
        case .tab(.lanes): text("projects.hidden.tab.lanes", bundle: bundle)
        case .tab(.roadmap): text("projects.hidden.tab.roadmap", bundle: bundle)
        case .tab(.queue): text("projects.hidden.narrowed", bundle: bundle)
        case .results: text("projects.hidden.results", bundle: bundle)
        case .page: text("projects.hidden.page", bundle: bundle)
        }
    }

    /// The one action that shows it: "Clear search and filters", or "Show S-12 in Queue".
    public static func hiddenAction(
        _ hidden: ProjectsInspection.Hidden, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        switch hidden.reason {
        case .narrowed, .tab(.queue):
            return text("projects.hidden.clear", bundle: bundle)
        case let .page(page):
            return String(format: text("projects.hidden.page.show", bundle: bundle), locale: locale, page)
        case .tab, .results:
            if let project = hidden.project {
                return String(format: text("projects.hidden.queue.project", bundle: bundle), hidden.number, project)
            }
            return String(format: text("projects.hidden.queue", bundle: bundle), hidden.number)
        }
    }

    /// How to choose something on a tab with nothing selected; the queue keeps S-133's line.
    public static func prompt(_ prompt: ProjectsInspection.Prompt, bundle: Bundle? = nil) -> String {
        switch prompt {
        case .queue: WorkspaceStrings.text("workspace.inspector.empty", bundle: bundle)
        case .lanes: text("projects.prompt.lanes", bundle: bundle)
        case .roadmap: text("projects.prompt.roadmap", bundle: bundle)
        case .results: text("projects.prompt.results", bundle: bundle)
        }
    }

    // MARK: Start blockers (S-171)

    /// S-171's keys: what stops a start and its remedy, what is unknown, the review's conditional
    /// account, and Overview's eligible, startable and next lines.
    public static let startKeys = [
        "projects.start.blocked", "projects.start.checkout", "projects.start.checkout.action",
        "projects.start.prompt.action", "projects.start.account.action", "projects.start.setup.action",
        "projects.start.spoken", "projects.start.unknown.setup", "projects.start.unknown.capacity",
        "projects.review.account.conditional",
        "projects.overview.eligible", "projects.overview.startable", "projects.overview.next",
    ] + QueueItem.ItemClass.allCases.map { "projects.start.prompt.\($0.settingName)" }

    /// One blocker in words: the reason, the remedy below it when there is more to say than the
    /// action, the action's own words and what VoiceOver reads for the action.
    public struct BlockerWords: Equatable, Sendable {
        public let reason: String
        public let remedy: String?
        public let action: String
        public let spokenAction: String
    }

    /// "Needs an urgent defect prompt" with Set up prompt; "Needs a checkout of example/alpha" with
    /// Set checkout; "Codex is paused", "Press Resume to give it new work" with Open Codex.
    public static func blocker(
        _ blocker: StartCheck.Blocker, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> BlockerWords {
        let reason: String, remedy: String?, action: String
        switch blocker {
        case .setup(.noPrompt(let itemClass)):
            reason = text("projects.start.prompt.\(itemClass.settingName)", bundle: bundle)
            remedy = nil
            action = text("projects.start.prompt.action", bundle: bundle)
        case .setup(.noCheckout(let repository)):
            reason = String(format: text("projects.start.checkout", bundle: bundle), repository)
            remedy = nil
            action = text("projects.start.checkout.action", bundle: bundle)
        case .account(let provider, let availability):
            let lead = availability.lead ?? .unreadable
            reason = WorkspaceStrings.accountBlock(ItemTraceModel.AccountBlock(provider: provider, reason: lead),
                                                   bundle: bundle, locale: locale)
            remedy = AccountAvailabilityStrings.remedy(availability, now: now, bundle: bundle, locale: locale,
                                                       timeZone: timeZone)
            action = String(format: text(lead == .unconfigured ? "projects.start.setup.action"
                                         : "projects.start.account.action", bundle: bundle), provider.displayName)
        }
        return BlockerWords(reason: reason, remedy: remedy, action: action,
                            spokenAction: String(format: text("projects.start.spoken", bundle: bundle), action, reason))
    }

    /// What the snapshot does not know, said as unknown rather than as either answer.
    public static func unknown(_ unknown: StartCheck.Unknown, bundle: Bundle? = nil) -> String {
        switch unknown {
        case .setup: text("projects.start.unknown.setup", bundle: bundle)
        case .capacity: text("projects.start.unknown.capacity", bundle: bundle)
        }
    }

    /// "Nothing eligible in the queue", "1 eligible in the queue", "3 eligible in the queue".
    public static func eligible(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("projects.overview.eligible", bundle: bundle), locale: locale, count)
    }

    /// "None can start on Codex now", "1 can start on Codex now", "2 can start on Codex now".
    public static func startable(
        _ count: Int, on account: Provider, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        String(format: text("projects.overview.startable", bundle: bundle), locale: locale, count, account.displayName)
    }

    /// "Next in queue: B-26 in alpha".
    public static func next(_ target: String, bundle: Bundle? = nil) -> String {
        String(format: text("projects.overview.next", bundle: bundle), target)
    }
}

private struct CaptureLinkedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether a capture draws its selection as a target a link opened (S-167), shown with its note
    /// even where the search and filters hide it.
    var captureLinked: Bool {
        get { self[CaptureLinkedKey.self] }
        set { self[CaptureLinkedKey.self] = newValue }
    }
}

// MARK: Hidden matches (S-168)
/// Above the queue when the search is exactly a number the filters hide (S-168): which row, or how
/// many share the number, and the actions that show it without retyping the search: Show it, by
/// project where several share it, and Search all states (or lanes, versions, kinds) to lift the
/// filters that hide it. Back in the find bar restores them.
struct HiddenMatchCallout: View {
    struct Handlers {
        var show: (ProjectsListModel.Row) -> Void
        var searchAll: () -> Void
    }
    let matches: HiddenMatches
    /// The filters the list is shown with.
    let filters: WorkFilters
    /// Every project, where the list shows them all; nil in one project.
    let projects: [String]?
    /// Nil in a capture.
    var handlers: Handlers?
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .probedFrame("match.title")
                    Text(PolishProjectsStrings.hiddenBy(filters, hiding: matches.hiding))
                        .font(.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .probedFrame("match")
    }
    private var title: String {
        PolishProjectsStrings.matchTitle(matches, project: project(of:))
    }
    private func project(of row: ProjectsListModel.Row) -> String? {
        projects.map { ProjectName.short(row.repository, among: $0) }
    }
    /// The actions wrap onto lines of their own before any label clips.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons }
            VStack(alignment: .leading, spacing: 6) { buttons }
        }
    }
    @ViewBuilder private var buttons: some View {
        if matches.rows.count == 1, let row = matches.rows.first {
            Button {
                handlers?.show(row)
            } label: {
                Label(PolishProjectsStrings.text("projects.match.show"), systemImage: "eye")
            }
            .buttonStyle(MatchActionStyle(prominent: true))
            .fixedSize()
            .accessibilityLabel(PolishProjectsStrings.showLabel(row.number, project: project(of: row)))
            .probedFrame("match.show")
        } else {
            ForEach(matches.rows) { row in
                Button {
                    handlers?.show(row)
                } label: {
                    Label(PolishProjectsStrings.showIn(project(of: row) ?? row.number), systemImage: "eye")
                }
                .buttonStyle(MatchActionStyle(prominent: false))
                .fixedSize()
                .accessibilityLabel(PolishProjectsStrings.showLabel(row.number, project: project(of: row)))
                .probedFrame("match.show.\(row.id)")
            }
        }
        Button {
            handlers?.searchAll()
        } label: {
            Label(PolishProjectsStrings.searchAll(matches.hiding), systemImage: "magnifyingglass")
        }
        .buttonStyle(MatchActionStyle(prominent: false))
        .fixedSize()
        .probedFrame("match.all")
    }
}
/// The callout's actions: the one Show it filled, the others quiet; drawn without an AppKit
/// backing view so captures show them.
private struct MatchActionStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(prominent ? Color.white : Color.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(prominent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Palette.surface),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}
extension PolishProjectsStrings {
    /// S-168's keys in the `PolishProjects` table.
    public static let matchKeys = [
        "projects.match.one", "projects.match.one.project", "projects.match.several", "projects.match.hiddenBy",
        "projects.match.show", "projects.match.show.in", "projects.match.show.label",
        "projects.match.show.label.project", "projects.match.all.lane", "projects.match.all.version",
        "projects.match.all.state", "projects.match.all.kind", "projects.match.all", "projects.lifted.back",
        "projects.page.whole", "projects.hidden.page", "projects.hidden.page.show",
    ]
    /// "S-12 matches the search, but the filters hide it"; with a project, "B-26 in beta …"; where
    /// several share the number, "2 items numbered B-26 match, but the filters hide them".
    public static func matchTitle(
        _ matches: HiddenMatches, project: (ProjectsListModel.Row) -> String?, bundle: Bundle? = nil,
        locale: Locale = .current
    ) -> String {
        guard matches.rows.count == 1, let row = matches.rows.first else {
            return String(format: text("projects.match.several", bundle: bundle), locale: locale,
                          matches.rows.count, matches.number)
        }
        if let project = project(row) {
            return String(format: text("projects.match.one.project", bundle: bundle), row.number, project)
        }
        return String(format: text("projects.match.one", bundle: bundle), row.number)
    }
    /// "Hidden by State: Waiting on an item", naming each filter that hides a match.
    public static func hiddenBy(
        _ filters: WorkFilters, hiding: [WorkFilters.Dimension], bundle: Bundle? = nil, boardBundle: Bundle? = nil
    ) -> String {
        String(format: text("projects.match.hiddenBy", bundle: bundle), faces(filters, hiding, bundle, boardBundle))
    }
    /// The faces of `dimensions` in `filters`, as the chips show them, listed for the locale.
    static func faces(
        _ filters: WorkFilters, _ dimensions: [WorkFilters.Dimension], _ bundle: Bundle?, _ boardBundle: Bundle?
    ) -> String {
        let faces = dimensions.map { dimension in
            WorkspaceStrings.filter(dimension, value: filters.value(dimension), bundle: bundle,
                                    boardBundle: boardBundle)
        }
        return ListFormatter.localizedString(byJoining: faces)
    }
    /// The spoken name of a Show it: "Show S-12", or "Show B-26 in beta".
    public static func showLabel(_ number: String, project: String?, bundle: Bundle? = nil) -> String {
        guard let project else { return String(format: text("projects.match.show.label", bundle: bundle), number) }
        return String(format: text("projects.match.show.label.project", bundle: bundle), number, project)
    }
    /// One of several Show actions: "Show in beta".
    public static func showIn(_ project: String, bundle: Bundle? = nil) -> String {
        String(format: text("projects.match.show.in", bundle: bundle), project)
    }
    /// "Search all states" where the state filter alone hides the matches, and so on for each
    /// filter; "Search without filters" where several do.
    public static func searchAll(_ hiding: [WorkFilters.Dimension], bundle: Bundle? = nil) -> String {
        guard hiding.count == 1, let dimension = hiding.first else { return text("projects.match.all", bundle: bundle) }
        return text("projects.match.all.\(dimension.rawValue)", bundle: bundle)
    }
    /// Back from a lift: "Back to State: Waiting on an item".
    public static func restore(
        _ filters: WorkFilters, bundle: Bundle? = nil, boardBundle: Bundle? = nil
    ) -> String {
        let set = WorkFilters.Dimension.allCases.filter { filters.value($0) != nil }
        return String(format: text("projects.lifted.back", bundle: bundle), faces(filters, set, bundle, boardBundle))
    }
    /// The unfiltered queue's range: "Whole queue · 1–8 of 12".
    public static func wholeQueue(_ page: WorkPage, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("projects.page.whole", bundle: bundle), locale: locale, page.first, page.last, page.total)
    }
}

// MARK: Totals (S-184)

/// Lays its children out left to right, starting a new line before one would clip.
struct WrappingRow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, origin) in zip(subviews, arrange(subviews, width: bounds.width).origins) {
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            origins.append(CGPoint(x: x, y: y))
            widest = max(widest, x + size.width)
            x += size.width + spacing
            line = max(line, size.height)
        }
        return (CGSize(width: widest, height: subviews.isEmpty ? 0 : y + line), origins)
    }
}

/// One count as a chip: its symbol, its word and its number in figures that line up.
struct CountChip: View {
    let symbol: String
    let role: AnyShapeStyle
    let word: String
    let value: Int
    let active: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol)
                .foregroundStyle(role)
                .accessibilityHidden(true)
            Text(verbatim: word)
                .foregroundStyle(Palette.textPrimary)
            Text(value, format: .number)
                .monospacedDigit()
                .fontWeight(.semibold)
                .foregroundStyle(value == 0 ? Palette.textSecondary : Palette.textPrimary)
        }
        .font(.callout.weight(active ? .semibold : .regular))
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            if active {
                RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .fixedSize()
    }
}

/// A group's open total and its counts by actual state (S-184): ready and waiting always, then
/// each other state a row is in. Every count is a button that opens exactly the rows it counts; in
/// an opened group, All lists them all again. A stale read says its counts are the last known.
struct OpenTotalsChips: View {
    let totals: OpenTotals
    /// The group's name, for the spoken labels.
    let scope: String
    /// In an opened group, the count listed (`.some(nil)` for all); nil on an overview card.
    var shown: OpenCount??
    var stale = false
    /// Opens the group at a count, or whole for nil; nil in a capture.
    var open: ((OpenCount?) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WrappingRow {
                if let shown {
                    button(nil, active: shown == nil) {
                        CountChip(symbol: "tray.full", role: AnyShapeStyle(Palette.textSecondary),
                                  word: PolishProjectsStrings.text("projects.totals.all"), value: totals.total,
                                  active: shown == nil)
                    }
                    .accessibilityLabel(PolishProjectsStrings.countSpoken(nil, value: totals.total, in: scope))
                } else {
                    Text(PolishProjectsStrings.openTotal(totals.total))
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.vertical, 5)
                        .fixedSize()
                        .probedFrame("totals.open")
                }
                ForEach(totals.entries) { entry in
                    button(entry.count, active: shown == .some(entry.count)) {
                        CountChip(symbol: PolishProjectsStrings.symbol(entry.count),
                                  role: PolishProjectsStrings.role(entry.count),
                                  word: PolishProjectsStrings.word(entry.count), value: entry.value,
                                  active: shown == .some(entry.count))
                    }
                    .accessibilityLabel(PolishProjectsStrings.countSpoken(entry.count, value: entry.value, in: scope))
                }
            }
            .probedFrame("totals.chips")
            if stale {
                Label(PolishProjectsStrings.text("projects.totals.lastKnown"), systemImage: "clock.badge.exclamationmark")
                    .typeStyle(.body)
                    .foregroundStyle(StatusRole.attention.role)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PolishProjectsStrings.totalsSpoken(totals))
    }

    private func button(_ count: OpenCount?, active: Bool, label: () -> some View) -> some View {
        Button {
            open?(count)
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// A release's history (S-184): what its progress counts out of, said even when unknown or when
/// the work is in no release; its bar; then its recorded slices by state, each opening exactly
/// those slices.
struct ReleaseHistoryCounts: View {
    let group: ReleaseGroup
    /// In an opened release, the slice state listed (`.some(nil)` for all); nil on an overview card.
    var shown: SliceRecord.State??
    var open: ((SliceRecord.State?) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(PolishProjectsStrings.text("projects.totals.history"))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            Text(PolishProjectsStrings.denominator(group))
                .typeStyle(.body)
                .foregroundStyle(known ? Palette.textPrimary : StatusRole.attention.role)
                .fixedSize(horizontal: false, vertical: true)
                .probedFrame("release.denominator")
            if let progress = group.progress, progress.total > 0 {
                ReleaseProgressBar(progress: progress)
                WrappingRow {
                    if let shown {
                        chip(nil, symbol: "tray.full", value: progress.total, active: shown == nil)
                    }
                    chip(.landed, symbol: StatusRole.landed.symbol, value: progress.landed, active: shown == .some(.landed))
                    chip(.parked, symbol: "pause.circle", value: progress.parked, active: shown == .some(.parked))
                    chip(.open, symbol: "circle.dashed", value: progress.open, active: shown == .some(.open))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var known: Bool {
        switch group.denominator {
        // A lower bound is marked by the partial-history line beside it; only an unknown one is amber.
        case .recorded, .noRelease, .atLeast: true
        case .unknown: false
        }
    }

    private func chip(_ state: SliceRecord.State?, symbol: String, value: Int, active: Bool) -> some View {
        Button {
            open?(state)
        } label: {
            CountChip(symbol: symbol, role: AnyShapeStyle(state == .landed ? StatusRole.landed.role : Palette.textSecondary),
                      word: state.map { WorkspaceStrings.sliceState($0) } ?? PolishProjectsStrings.text("projects.totals.all"),
                      value: value, active: active)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PolishProjectsStrings.slicesSpoken(state, value: value, in: WorkspaceStrings.releaseName(group.key)))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The inspector while a tab, lane or release has just been opened and no item chosen (S-184): the
/// group's counts, each opening exactly its rows, or every group's total in aligned figures with
/// the way to the same rows in the queue. A remembered selection the tab does not draw is named
/// with the way back to it.
struct GroupSummaryPanel: View {
    enum Subject {
        case lane(LaneGroup, explained: Bool)
        case release(ReleaseGroup)
        case lanes(ProjectLanesModel)
        case roadmap(ProjectRoadmapModel)
    }

    /// What its links do; a capture passes none.
    struct Handlers {
        var lane: ((LaneKey, OpenCount?) -> Void)?
        var release: ((ReleaseKey, OpenCount?) -> Void)?
        var slices: ((ReleaseKey, SliceRecord.State?) -> Void)?
        /// The queue tab, which lists every row the tab counts.
        var queue: (() -> Void)?
        var show: ((ProjectsInspection.Hidden) -> Void)?
    }

    let subject: Subject
    let projects: [String]
    let showsProject: Bool
    var hidden: ProjectsInspection.Hidden?
    var handlers = Handlers()
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        Group {
            if drawsForCapture {
                VStack(alignment: .leading, spacing: 0) {
                    content
                    Spacer(minLength: 0)
                }
            } else {
                ScrollView { content }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .probedFrame("summary")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title)
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .probedFrame("summary.title")
                if let subtitle {
                    Text(verbatim: subtitle)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            details
            if let hidden {
                VStack(alignment: .leading, spacing: 8) {
                    Label(PolishProjectsStrings.kept(hidden), systemImage: "eye.slash")
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        handlers.show?(hidden)
                    } label: {
                        Text(PolishProjectsStrings.hiddenAction(hidden))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(WorkspaceQuietStyle())
                }
                .typeStyle(.body)
                .probedFrame("summary.kept")
            }
            Label(PolishProjectsStrings.text("projects.summary.hint"), systemImage: "cursorarrow.click")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var details: some View {
        switch subject {
        case let .lane(group, explained):
            if !group.key.isUnassigned, !explained {
                Text(WorkspaceStrings.laneOwner(group.owner))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
            }
            OpenTotalsChips(totals: group.totals, scope: PolishProjectsStrings.laneName(group.key),
                            open: handlers.lane.map { lane in { lane(group.key, $0) } })
        case let .release(group):
            ReleaseHistoryCounts(group: group, open: handlers.slices.map { slices in { slices(group.key, $0) } })
            if let history = WorkspaceStrings.releaseHistory(group.history), group.history == .partial {
                Label(history, systemImage: "clock.badge.questionmark")
                    .typeStyle(.body)
                    .foregroundStyle(StatusRole.attention.role)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(PolishProjectsStrings.text("projects.totals.queue"))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            OpenTotalsChips(totals: group.totals, scope: WorkspaceStrings.releaseName(group.key), stale: group.stale,
                            open: handlers.release.map { release in { release(group.key, $0) } })
        case let .lanes(lanes):
            overview(totals: lanes.totals, rows: lanes.groups.map { group in
                Line(id: group.id, name: PolishProjectsStrings.laneName(group.key), project: group.key.repository,
                     total: group.total, open: handlers.lane.map { lane in { lane(group.key, nil) } })
            })
        case let .roadmap(roadmap):
            overview(totals: roadmap.totals, rows: roadmap.groups.map { group in
                Line(id: group.id, name: WorkspaceStrings.releaseName(group.key), project: group.key.repository,
                     total: group.queued, open: handlers.release.map { release in { release(group.key, nil) } })
            })
        }
    }

    /// One group's line in a tab's summary.
    private struct Line: Identifiable {
        let id: String
        let name: String
        let project: String
        let total: Int
        let open: (() -> Void)?
    }

    /// A tab's total, the way to its rows in the queue, then each group's total, the figures in one
    /// right-aligned column.
    private func overview(totals: OpenTotals, rows: [Line]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(PolishProjectsStrings.openIn(totals.total, groups: rows.count))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button {
                    handlers.queue?()
                } label: {
                    Label(PolishProjectsStrings.text("projects.summary.queue"), systemImage: "list.number")
                }
                .buttonStyle(WorkspaceQuietStyle())
                .fixedSize()
                .accessibilityLabel(PolishProjectsStrings.queueSpoken(totals.total))
            }
            VStack(spacing: 0) {
                ForEach(rows) { line in
                    Button {
                        line.open?()
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(verbatim: line.name)
                                .foregroundStyle(Palette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if showsProject {
                                Text(verbatim: ProjectName.short(line.project, among: projects))
                                    .typeStyle(.detail)
                                    .foregroundStyle(Palette.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text(line.total, format: .number)
                                .monospacedDigit()
                                .fontWeight(.semibold)
                                .foregroundStyle(line.total == 0 ? Palette.textSecondary : Palette.textPrimary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.textSecondary)
                        }
                        .typeStyle(.body)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(PolishProjectsStrings.groupSpoken(line.name, total: line.total))
                    if line.id != rows.last?.id { Divider() }
                }
            }
            .probedFrame("summary.groups")
        }
    }

    private var title: String {
        switch subject {
        case let .lane(group, _): PolishProjectsStrings.laneName(group.key)
        case let .release(group): WorkspaceStrings.releaseName(group.key)
        case .lanes: PolishProjectsStrings.text("projects.summary.lanes")
        case .roadmap: PolishProjectsStrings.text("projects.summary.roadmap")
        }
    }

    private var subtitle: String? {
        let repository: String? = switch subject {
        case let .lane(group, _): group.key.repository
        case let .release(group): group.key.repository
        case .lanes, .roadmap: nil
        }
        let project = repository.flatMap { showsProject ? ProjectName.short($0, among: projects) : nil }
        if case let .release(group) = subject, group.kind != .unversioned {
            return [WorkspaceStrings.releaseKind(group.kind), project].compactMap { $0 }.joined(separator: " · ")
        }
        return project
    }
}

private struct CaptureSummaryKey: EnvironmentKey {
    static let defaultValue = false
}

private struct CaptureCountKey: EnvironmentKey {
    static let defaultValue: OpenCount? = nil
}

private struct CaptureSlicesKey: EnvironmentKey {
    static let defaultValue: SliceRecord.State? = nil
}

extension EnvironmentValues {
    /// S-184: a capture's inspector shows the open tab's, lane's or release's summary.
    var captureSummary: Bool {
        get { self[CaptureSummaryKey.self] }
        set { self[CaptureSummaryKey.self] = newValue }
    }
    /// S-184: the count a capture's opened lane or release lists.
    var captureCount: OpenCount? {
        get { self[CaptureCountKey.self] }
        set { self[CaptureCountKey.self] = newValue }
    }
    /// S-184: the slice state a capture's opened release lists.
    var captureSlices: SliceRecord.State? {
        get { self[CaptureSlicesKey.self] }
        set { self[CaptureSlicesKey.self] = newValue }
    }
}

extension PolishProjectsStrings {
    /// S-184's keys in the `PolishProjects` table.
    public static let totalsKeys = [
        "projects.totals.open", "projects.totals.ready", "projects.totals.waiting", "projects.totals.all",
        "projects.totals.count", "projects.totals.count.spoken", "projects.totals.all.spoken", "projects.totals.spoken",
        "projects.totals.lastKnown", "projects.totals.empty", "projects.totals.queue", "projects.totals.history",
        "projects.lanes.ungrouped", "projects.lanes.notDeclared.one", "projects.lanes.notDeclared.many", "projects.lanes.setUp",
        "projects.release.recorded", "projects.release.atLeast", "projects.release.unknown", "projects.release.none",
        "projects.slices.spoken", "projects.slices.all.spoken", "projects.slices.empty",
        "projects.summary.lanes", "projects.summary.roadmap", "projects.summary.hint", "projects.summary.queue",
        "projects.summary.queue.spoken", "projects.summary.openIn", "projects.summary.groups", "projects.summary.group", "projects.summary.kept",
        "projects.summary.join",
    ]

    /// The lane's name as the source gives it, or "Ungrouped work" for work with none.
    public static func laneName(_ key: LaneKey, bundle: Bundle? = nil) -> String {
        key.isUnassigned ? text("projects.lanes.ungrouped", bundle: bundle) : key.lane
    }

    /// "beta declares no lanes: …", naming every such project in one sentence.
    public static func undeclared(_ projects: [String], bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text(projects.count == 1 ? "projects.lanes.notDeclared.one" : "projects.lanes.notDeclared.many",
                            bundle: bundle), list(projects, locale: locale))
    }

    /// "Nothing open", "1 open", "3 open".
    public static func openTotal(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("projects.totals.open", bundle: bundle), locale: locale, count)
    }

    /// A count's word: "Ready", "Waiting", or the board's word for any other state.
    public static func word(_ count: OpenCount, bundle: Bundle? = nil, boardBundle: Bundle? = nil) -> String {
        switch count {
        case .ready: text("projects.totals.ready", bundle: bundle)
        case .waiting: text("projects.totals.waiting", bundle: bundle)
        case let .state(status): BoardStrings.string(status.wordKey, bundle: boardBundle)
        }
    }

    static func symbol(_ count: OpenCount) -> String {
        switch count {
        case .ready: BoardStatus.eligible.symbol
        case .waiting: BoardStatus.waitingOnItem.symbol
        case let .state(status): status.symbol
        }
    }

    static func role(_ count: OpenCount) -> AnyShapeStyle {
        switch count {
        case .ready: AnyShapeStyle(StatusRole.landed.role)
        case .waiting: AnyShapeStyle(BoardStatus.waitingOnItem.role)
        case let .state(status): AnyShapeStyle(status.role)
        }
    }

    /// A count's spoken button: "Ready: 1, in WORKSPACE"; "All: 3, in WORKSPACE" for nil.
    public static func countSpoken(
        _ count: OpenCount?, value: Int, in scope: String, bundle: Bundle? = nil, boardBundle: Bundle? = nil,
        locale: Locale = .current
    ) -> String {
        guard let count else {
            return String(format: text("projects.totals.all.spoken", bundle: bundle), locale: locale, value, scope)
        }
        return String(format: text("projects.totals.count.spoken", bundle: bundle), locale: locale, value,
                      word(count, bundle: bundle, boardBundle: boardBundle), scope)
    }

    /// The totals in words: "3 open: Ready 1, Waiting 1, Running 1".
    public static func totalsSpoken(
        _ totals: OpenTotals, bundle: Bundle? = nil, boardBundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        let counts = totals.entries.map { entry in
            String(format: text("projects.totals.count", bundle: bundle), locale: locale, entry.value,
                   word(entry.count, bundle: bundle, boardBundle: boardBundle))
        }
        return String(format: text("projects.totals.spoken", bundle: bundle),
                      openTotal(totals.total, bundle: bundle, locale: locale), list(counts, locale: locale))
    }

    /// Where an opened count names no row: "Nothing here is Running".
    public static func countEmpty(_ count: OpenCount, bundle: Bundle? = nil, boardBundle: Bundle? = nil) -> String {
        String(format: text("projects.totals.empty", bundle: bundle), word(count, bundle: bundle, boardBundle: boardBundle))
    }

    /// What the release's progress counts out of: "7 recorded slices, 4 landed", "At least 7 …",
    /// "Recorded slices unknown: …", or "In no release: …".
    public static func denominator(_ group: ReleaseGroup, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        let landed = (group.progress?.landed ?? 0).formatted(.number.locale(locale))
        switch group.denominator {
        case let .recorded(total):
            return String(format: text("projects.release.recorded", bundle: bundle), locale: locale, total, landed)
        case let .atLeast(total):
            return String(format: text("projects.release.atLeast", bundle: bundle), locale: locale, total, landed)
        case .unknown: return text("projects.release.unknown", bundle: bundle)
        case .noRelease: return text("projects.release.none", bundle: bundle)
        }
    }

    /// A slice chip's spoken button: "Landed slices: 4, in v1.4.0"; "All slices: 7, in v1.4.0" for nil.
    public static func slicesSpoken(
        _ state: SliceRecord.State?, value: Int, in scope: String, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        guard let state else {
            return String(format: text("projects.slices.all.spoken", bundle: bundle), locale: locale, value, scope)
        }
        return String(format: text("projects.slices.spoken", bundle: bundle), locale: locale, value,
                      WorkspaceStrings.sliceState(state, bundle: bundle), scope)
    }

    /// Where an opened slice state names no slice: "No recorded slice is Parked".
    public static func slicesEmpty(_ state: SliceRecord.State, bundle: Bundle? = nil) -> String {
        String(format: text("projects.slices.empty", bundle: bundle), WorkspaceStrings.sliceState(state, bundle: bundle))
    }

    /// A tab's summary total: "8 open in 5 groups".
    public static func openIn(_ total: Int, groups: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("projects.summary.openIn", bundle: bundle), openTotal(total, bundle: bundle, locale: locale),
               String(format: text("projects.summary.groups", bundle: bundle), locale: locale, groups))
    }

    /// The spoken Show these in the queue: "Show all 8 in the queue".
    public static func queueSpoken(_ total: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("projects.summary.queue.spoken", bundle: bundle), locale: locale, total)
    }

    /// A group's spoken line in a tab's summary: "WORKSPACE: 3 open. Opens it".
    public static func groupSpoken(_ name: String, total: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("projects.summary.group", bundle: bundle), locale: locale, total, name)
    }

    /// A remembered selection the tab does not draw: "S-12 stays selected".
    public static func kept(_ hidden: ProjectsInspection.Hidden, bundle: Bundle? = nil) -> String {
        let name = hidden.project.map { String(format: WorkspaceStrings.text("workspace.row.project", bundle: bundle),
                                               hidden.number, $0) } ?? hidden.number
        return String(format: text("projects.summary.kept", bundle: bundle), name)
    }

    /// A lane's spoken summary: its name, project and owner, its totals by state, and its next item.
    public static func laneSummary(
        _ group: LaneGroup, project: String? = nil, narrowed: Bool = false, explained: Bool = false,
        bundle: Bundle? = nil, boardBundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        let name = laneName(group.key, bundle: bundle)
        var title = project.map { String(format: WorkspaceStrings.text("workspace.row.project", bundle: bundle), name, $0) } ?? name
        if !group.key.isUnassigned, !explained {
            title = String(format: WorkspaceStrings.text("workspace.lane.withOwner", bundle: bundle), title,
                           WorkspaceStrings.laneOwner(group.owner, bundle: bundle))
        }
        let next = group.next.map { WorkspaceStrings.laneNext($0, bundle: bundle) }
            ?? WorkspaceStrings.laneNoNext(group, narrowed: narrowed, bundle: bundle)
        return joined([title, totalsSpoken(group.totals, bundle: bundle, boardBundle: boardBundle, locale: locale), next],
                      bundle: bundle)
    }

    /// A release's spoken summary: its name, kind and project, what its history counts out of, its
    /// open totals by state, and its next item or why there is none.
    public static func releaseSummary(
        _ group: ReleaseGroup, project: String? = nil, narrowed: Bool = false, bundle: Bundle? = nil,
        boardBundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        var title = WorkspaceStrings.releaseName(group.key, bundle: bundle)
        if group.kind != .unversioned {
            title = String(format: WorkspaceStrings.text("workspace.release.withKind", bundle: bundle), title,
                           WorkspaceStrings.releaseKind(group.kind, bundle: bundle))
        }
        if let project { title = String(format: WorkspaceStrings.text("workspace.row.project", bundle: bundle), title, project) }
        let next = group.next.map { WorkspaceStrings.laneNext($0, bundle: bundle) }
            ?? group.noNext(narrowed: narrowed).map { WorkspaceStrings.releaseNoNext($0, bundle: bundle) }
        return joined([
            title, denominator(group, bundle: bundle, locale: locale),
            group.history == .partial ? WorkspaceStrings.releaseHistory(group.history, bundle: bundle) : nil,
            group.stale ? text("projects.totals.lastKnown", bundle: bundle) : nil,
            totalsSpoken(group.totals, bundle: bundle, boardBundle: boardBundle, locale: locale), next,
        ].compactMap { $0 }, bundle: bundle)
    }

    private static func joined(_ parts: [String], bundle: Bundle?) -> String {
        parts.dropFirst().reduce(parts.first ?? "") { String(format: text("projects.summary.join", bundle: bundle), $0, $1) }
    }

    private static func list(_ items: [String], locale: Locale) -> String {
        items.formatted(.list(type: .and).locale(locale))
    }
}
