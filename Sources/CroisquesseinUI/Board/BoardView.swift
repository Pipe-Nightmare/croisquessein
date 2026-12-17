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
    @State private var hovered: String?
    @Environment(\.focusedItem) private var captureFocus
    @Environment(\.drawsForCapture) private var drawsForCapture

    public init(snapshot: CroisquesseinSnapshot) {
        allowsMutations = true
        queue = snapshot.queue
        now = snapshot.now
        journeys = snapshot.journeys
    }

    init(remote: RemoteBoardState) {
        allowsMutations = false
        queue = remote.displayQueue
        now = remote.now
        journeys = remote.displayJourneys
    }

    public var body: some View {
        let model = BoardViewModel(
            queue: queue, now: now, focus: hovered ?? captureFocus, journeys: journeys)
        VStack(alignment: .leading, spacing: BoardLayout.sectionGap) {
            BoardHeader(model: model)
            if let stale = model.staleMark {
                StaleBanner(mark: stale)
            }
            if let empty = model.emptyState {
                BoardEmpty(state: empty)
            } else if drawsForCapture {
                BoardColumns(model: model, allowsMutations: allowsMutations, hovered: $hovered)
            } else {
                ScrollView([.horizontal, .vertical]) {
                    BoardColumns(model: model, allowsMutations: allowsMutations, hovered: $hovered)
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
                content.draggableItem(card.id).boardActions(card.id)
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
        let board = BoardViewModel(queue: snapshot.queue, now: snapshot.now, journeys: snapshot.journeys)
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
        let size = max(1, size)
        let count = max(1, (shown.count + size - 1) / size)
        let index = min(max(0, index), count - 1)
        let start = index * size
        let end = min(shown.count, start + size)
        return WorkPage(rows: Array(shown[start..<end]), index: index, count: count,
                        first: end > start ? start + 1 : 0, last: end, total: shown.count)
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
public struct ProjectsView: View {
    private let snapshot: CroisquesseinSnapshot
    private let ledger: LedgerState
    @State private var showsRunSetup = false
    @State private var visible: Set<String> = []
    @State private var restoring = true
    @State private var pageIndex = 0
    @State private var pageSize = 8
    /// In the narrow layout, whether the user went back from the inspector to the list (S-133).
    @State private var showsList = false
    @State private var showsItemReview = false
    @FocusState private var searchFocused: Bool
    @Environment(\.navigation) private var navigation
    @Environment(\.captureMemory) private var captureMemory
    @Environment(\.capturePage) private var capturePage
    @Environment(\.focusedItem) private var captureFocus
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.workspaceStatus) private var status
    @Environment(\.runControlModel) private var runControl

    public init(snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
        ledger = snapshot.ledger
    }

    /// Whether Work project can open run setup: never once a refresh has failed, and in the window
    /// only with a run control behind it.
    static func canWorkProject(status: WorkspaceStatus?, hasRunControl: Bool, capture: Bool) -> Bool {
        (status?.writesEnabled ?? true) && (hasRunControl || capture)
    }

    /// The height one row takes in the list, in points, which sets how many fit on a page.
    static let rowPitch: CGFloat = 58
    /// The pager's line below the list.
    static let footerHeight: CGFloat = 44

    /// How many rows a page holds in `height` points of list and pager: as many as fit, at least 3.
    static func pageSize(for height: CGFloat) -> Int {
        max(3, Int((height - footerHeight) / rowPitch))
    }

    /// Return in a search field (S-132): opens the first row shown, in whichever project holds it.
    /// All projects stay on all projects; nothing is dispatched.
    static func openFirstMatch(_ model: ProjectsListModel, in navigation: Navigation?) {
        guard let first = model.shown.first else { return }
        navigation?.item = first.id
    }

    private var memory: WorkspaceMemory { navigation?.memory ?? captureMemory ?? WorkspaceMemory() }
    private var place: ProjectPlace { memory.places[memory.placeKey] ?? ProjectPlace() }

    public var body: some View {
        let model = ProjectsListModel(snapshot: snapshot, project: memory.project, query: WorkQuery(place: place))
        VStack(alignment: .leading, spacing: 17) {
            header(model)
            if let stale = model.staleMark {
                StaleBanner(mark: stale)
            }
            if let empty = model.emptyState {
                BoardEmpty(state: empty)
            } else {
                findBar(model)
                GeometryReader { proxy in
                    let inspector = ItemInspectorModel(
                        snapshot: snapshot, item: drawsForCapture ? (captureFocus ?? place.selection) : navigation?.item)
                    if let widths = Self.inspectorSplit(for: proxy.size.width) {
                        HStack(alignment: .top, spacing: Self.inspectorGutter) {
                            listColumn(model)
                                .frame(width: widths.list)
                            inspectorColumn(inspector, back: nil)
                                .frame(width: widths.detail)
                        }
                    } else if let inspector, !showsList {
                        // Too narrow for both: the detail replaces the list, with a way back to it.
                        inspectorColumn(inspector, back: { showsList = true })
                    } else {
                        listColumn(model)
                    }
                }
            }
        }
        .padding(21)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
        .task(id: navigation?.item) {
            // A jump lands here before anyone knows whose row it is: open the project that holds
            // it, which then remembers it. A row the user selected is already remembered.
            if let page = model.pageIndex(of: navigation?.item, size: pageSize) { pageIndex = page }
            guard let navigation, let item = navigation.item, navigation.place.selection != item,
                  let owner = ProjectsListModel.project(of: item, in: snapshot) else { return }
            navigation.reveal(item, in: owner)
        }
        .onChange(of: model.query) {
            // A new search, filter or sort starts on the selected row's page, else the first.
            pageIndex = model.pageIndex(of: navigation?.item, size: pageSize) ?? 0
        }
        .onChange(of: navigation?.findRequests) { searchFocused = true }
        .onChange(of: navigation?.item) { showsList = false }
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

    /// The ranked rows, page by page, with the pager below.
    private func listColumn(_ model: ProjectsListModel) -> some View {
        GeometryReader { proxy in
            let size = Self.pageSize(for: proxy.size.height)
            let page = model.page(drawsForCapture ? (capturePage ?? 0) : pageIndex, size: size)
            VStack(alignment: .leading, spacing: 0) {
                if model.shown.isEmpty {
                    noMatches
                } else if drawsForCapture {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(page.rows) { row in
                            ProjectRow(row: row, showsProject: model.project == nil, projects: model.projects,
                                       selected: row.id == (captureFocus ?? place.selection))
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(WorkspaceStrings.text("workspace.list"))
                    Spacer(minLength: 0)
                } else {
                    list(model, page: page)
                }
                footer(model, page: page)
            }
            .onAppear { pageSize = size }
            .onChange(of: size) { pageSize = size }
        }
    }

    /// The selected row's full item, or a line saying how to open one. Work this item leads to the
    /// same run review as Work project.
    @ViewBuilder private func inspectorColumn(_ inspector: ItemInspectorModel?, back: (() -> Void)?) -> some View {
        if let inspector {
            ItemInspector(model: inspector, back: back, writesEnabled: status?.writesEnabled ?? true,
                          work: runControl == nil ? nil : { showsItemReview = true })
                .popover(isPresented: $showsItemReview) {
                    if let runControl {
                        RunControl(model: runControl, ledger: ledger)
                            .padding(14)
                    }
                }
        } else {
            ItemInspectorPlaceholder()
        }
    }

    private func list(_ model: ProjectsListModel, page: WorkPage) -> some View {
        ScrollViewReader { proxy in
            List(page.rows, selection: selection) { row in
                ProjectRow(row: row, showsProject: model.project == nil, projects: model.projects, selected: false)
                    .id(row.id)
                    .onAppear { visible.insert(row.id) }
                    .onDisappear { visible.remove(row.id) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .accessibilityLabel(WorkspaceStrings.text("workspace.list"))
            .onAppear { restore(model, proxy) }
            .onChange(of: model.project) { restore(model, proxy) }
            .onChange(of: visible) {
                guard !restoring, let top = model.topRow(among: visible), top != place.scrollAnchor else { return }
                navigation?.updatePlace { $0.scrollAnchor = top }
            }
        }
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
    static func selection(in navigation: Navigation?) -> Binding<String?> {
        Binding(get: { navigation?.item }, set: { navigation?.item = $0 })
    }

    private func header(_ model: ProjectsListModel) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            projectPicker(model)
            Text(WorkspaceStrings.items(model.total))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            Label(WorkspaceStrings.ready(model.ready), systemImage: BoardStatus.eligible.symbol)
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            Label(WorkspaceStrings.waiting(model.waiting), systemImage: BoardStatus.waitingOnItem.symbol)
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 20)
            if let project = model.project {
                pinButton(project)
            }
            Button {
                showsRunSetup.toggle()
            } label: {
                Label(WorkspaceStrings.text("workspace.workProject"), systemImage: "play.fill")
            }
            .buttonStyle(WorkspaceActionStyle())
            .disabled(!Self.canWorkProject(status: status, hasRunControl: runControl != nil, capture: drawsForCapture))
            .popover(isPresented: $showsRunSetup) {
                if let runControl {
                    RunControl(model: runControl, ledger: ledger)
                        .padding(14)
                }
            }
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
    private func findBar(_ model: ProjectsListModel) -> some View {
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
    }

    @ViewBuilder private func outcome(_ model: ProjectsListModel) -> some View {
        if model.query.narrows {
            Text(WorkspaceStrings.matches(model.shown.count))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .fixedSize()
            if !model.shown.isEmpty {
                clearButton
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
    /// the inspector (S-133) the actions keep only their symbols where their words do not fit.
    private func footer(_ model: ProjectsListModel, page: WorkPage) -> some View {
        ViewThatFits(in: .horizontal) {
            footerLine(model, page: page, compact: false)
            footerLine(model, page: page, compact: true)
        }
        .frame(height: Self.footerHeight)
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

    private func footerLine(_ model: ProjectsListModel, page: WorkPage, compact: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if let next = model.next {
                Label(WorkspaceStrings.next(next, project: model.project == nil
                                                ? ProjectName.short(next.repository, among: model.projects) : nil),
                      systemImage: "arrow.forward.circle")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: !compact, vertical: false)
            }
            Spacer(minLength: 12)
            if page.total > 0 {
                Text(WorkspaceStrings.pageRange(page))
                    .typeStyle(.body)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize()
                Button {
                    pageIndex = page.index - 1
                } label: {
                    pageLabel("workspace.page.previous", symbol: "chevron.left", compact: compact)
                }
                .buttonStyle(WorkspaceQuietStyle())
                .disabled(!page.hasPrevious)
                Button {
                    pageIndex = page.index + 1
                } label: {
                    pageLabel("workspace.page.next", symbol: "chevron.right", compact: compact)
                }
                .buttonStyle(WorkspaceQuietStyle())
                .disabled(!page.hasNext)
            }
        }
    }
}


/// A filter's or the sort's face: its words, a symbol where it has one, tinted while it narrows or
/// reorders the list. Drawn without an AppKit backing view so captures show it.
private struct ChipLabel: View {
    let text: String
    let symbol: String?
    let active: Bool

    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: text)
                .lineLimit(1)
            if let symbol {
                Image(systemName: symbol)
            }
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Palette.textSecondary)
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
                HStack(spacing: 10) {
                    Text(verbatim: row.number)
                        .typeStyle(.detail)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textSecondary)
                    if showsProject {
                        Label(ProjectName.short(row.repository, among: projects), systemImage: "folder")
                            .typeStyle(.detail)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    Text(verbatim: row.lane)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                    StatusLine(status: row.status)
                }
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
