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
/// rank, with how many there are, how many are ready and how many wait.
public struct ProjectsListModel: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        /// The row's place in dispatch order, from 1.
        public let rank: Int
        public let id: String
        public let title: String
        public let lane: String
        public let status: BoardStatus
    }

    /// In queue order, which is dispatch order: the list never re-sorts it.
    public let rows: [Row]
    /// Rows nothing holds back.
    public let ready: Int
    /// Rows that wait on an open item or an unruled decision.
    public let waiting: Int
    public let staleMark: BoardStaleMark?
    public let emptyState: BoardEmptyState?

    public init(snapshot: CroisquesseinSnapshot) {
        let board = BoardViewModel(queue: snapshot.queue, now: snapshot.now, journeys: snapshot.journeys)
        rows = snapshot.queue.items.enumerated().map { index, item in
            Row(rank: index + 1, id: item.id, title: item.title, lane: item.lane,
                status: board.card(item.id)?.status ?? .eligible)
        }
        ready = rows.filter { $0.status == .eligible }.count
        waiting = rows.filter { $0.status == .waitingOnItem || $0.status == .waitingOnDecision }.count
        staleMark = board.staleMark
        emptyState = board.emptyState
    }

    public var total: Int { rows.count }
}

/// Projects (S-130): the ranked queue under a header with its counts and Work project, the action
/// that holds idle run setup now that the toolbar stays clear. One selection binding, the
/// window's `Navigation.item`, takes both pointer clicks and the list's arrow keys. In a capture
/// the rows are plain stacks and `--focus` stands in for the selected row.
public struct ProjectsView: View {
    private let model: ProjectsListModel
    private let ledger: LedgerState
    @State private var showsRunSetup = false
    @Environment(\.navigation) private var navigation
    @Environment(\.focusedItem) private var captureFocus
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.workspaceStatus) private var status
    @Environment(\.runControlModel) private var runControl

    public init(snapshot: CroisquesseinSnapshot) {
        model = ProjectsListModel(snapshot: snapshot)
        ledger = snapshot.ledger
    }

    /// Whether Work project can open run setup: never once a refresh has failed, and in the window
    /// only with a run control behind it.
    static func canWorkProject(status: WorkspaceStatus?, hasRunControl: Bool, capture: Bool) -> Bool {
        (status?.writesEnabled ?? true) && (hasRunControl || capture)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            header
            if let stale = model.staleMark {
                StaleBanner(mark: stale)
            }
            if let empty = model.emptyState {
                BoardEmpty(state: empty)
            } else if drawsForCapture {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.rows) { row in
                        ProjectRow(row: row, selected: row.id == captureFocus)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(WorkspaceStrings.text("workspace.list"))
                Spacer(minLength: 0)
            } else {
                List(model.rows, selection: selection) { row in
                    ProjectRow(row: row, selected: false)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(WorkspaceStrings.text("workspace.list"))
            }
        }
        .padding(21)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }

    private var selection: Binding<String?> { Self.selection(in: navigation) }

    /// The list's selection: the window's selected row, which a click and an arrow key both set.
    static func selection(in navigation: Navigation?) -> Binding<String?> {
        Binding(get: { navigation?.item }, set: { navigation?.item = $0 })
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(WorkspaceStrings.text("workspace.projects"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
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
}

/// One ranked row: rank, then the title first, with ID, lane and state below. A selected row in
/// a capture is tinted with a leading accent, as the list draws it in the window.
private struct ProjectRow: View {
    let row: ProjectsListModel.Row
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
                    Text(verbatim: row.id)
                        .typeStyle(.detail)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textSecondary)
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
        .accessibilityLabel(WorkspaceStrings.row(row))
        .accessibilityAddTraits(selected ? .isSelected : [])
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
