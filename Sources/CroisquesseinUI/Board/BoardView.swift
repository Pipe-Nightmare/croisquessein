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
