import CroisquesseinKit
import Foundation

/// Where an item is in Croisquessein's own work, which the queue does not say. Sessions (S-35),
/// outcomes (S-41) and parking (S-23, S-37) fill it; until they do the board is given none
/// ([D-20](DECISIONS.md)).
public enum ItemProgress: String, Sendable {
    case running
    case built
    case parked

    var status: BoardStatus {
        switch self {
        case .running: .running
        case .built: .built
        case .parked: .parked
        }
    }
}

/// One item as the board draws it.
public struct BoardCard: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let itemClass: QueueItem.ItemClass
    public let lane: String
    public let tier: QueueItem.Tier
    public let status: BoardStatus
    let journey: BoardJourney?
    /// Open items, then decisions, from the last queue read. Empty once this card has landed.
    public let waitsOn: [String]
    public let placement: QueueItem.Placement?

    /// The role an untiered card is drawn in, beside its untiered mark.
    public static let untieredRole = Palette.textSecondary

    /// The card's colour: its tier's hue, or the untiered role.
    public var tierRole: PaletteRole {
        if case .tier(let number) = tier, let role = Palette.tier(number) { return role }
        return Self.untieredRole
    }

    /// Whether the card carries the untiered mark (a dashed edge and the word).
    public var isUntiered: Bool { tier == .untiered }
}

/// The cards of one class in one lane, in queue order; or, last on the board, the landed place.
public struct BoardColumn: Identifiable, Equatable, Sendable {
    public let itemClass: QueueItem.ItemClass
    public let lane: String
    public let cards: [BoardCard]
    /// True for the landed place (S-47): the cards whose landing the remote confirmed.
    public let isLanded: Bool

    public init(itemClass: QueueItem.ItemClass, lane: String, cards: [BoardCard], isLanded: Bool = false) {
        self.itemClass = itemClass
        self.lane = lane
        self.cards = cards
        self.isLanded = isLanded
    }

    /// The landed column's id.
    public static let landedID = "landed"

    public var id: String { isLanded ? Self.landedID : "\(itemClass.rawValue)/\(lane)" }
}

/// A confirmed landing's journey: from the column its card stood in to the landed place, as a
/// count of columns to its left (S-47).
public struct LandingMove: Equatable, Sendable {
    public let item: String
    /// How many columns left of the landed place the card starts, at least 1.
    public let columns: Int
    /// The column the card starts in, and its place there, while that column is on the board. Its
    /// slot stays open until the landing rests, so no other card slides under the moving one.
    public let origin: (column: String, index: Int)?

    public static func == (lhs: LandingMove, rhs: LandingMove) -> Bool {
        lhs.item == rhs.item && lhs.columns == rhs.columns && lhs.origin?.column == rhs.origin?.column
            && lhs.origin?.index == rhs.origin?.index
    }

    /// The card's horizontal offset from its landed place at `phase` of the landing, in points,
    /// for columns `pitch` points apart: the whole way back at 0, past its place once on the way
    /// (S-05's overshoot), and 0 at rest.
    public func offset(at phase: Double, pitch: Double) -> Double {
        Motion.landingOffset(phase, from: -Double(columns) * pitch)
    }
}

/// A line from an item to one that waits on it, drawn only while one of the two is focused.
public struct DependencyLine: Hashable, Sendable {
    /// The item waited on.
    public let from: String
    /// The item that waits.
    public let to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }
}

/// What the board shows instead of columns when the queue has no items.
public enum BoardEmptyState: Equatable, Sendable {
    /// No queue command is set.
    case noWorkSource
    /// Set, and not run yet.
    case notRead
    /// The command has never given a good answer: why, standard error included.
    case failed(String)
    /// The last good answer had no items.
    case emptyQueue

    /// The line's key in the `Board` table.
    public var messageKey: String {
        switch self {
        case .noWorkSource: "board.empty.noWorkSource"
        case .notRead: "board.empty.notRead"
        case .failed: "board.empty.failed"
        case .emptyQueue: "board.empty.emptyQueue"
        }
    }
}

/// A queue kept after its command failed: how old it is, and why it was not refreshed.
public struct BoardStaleMark: Equatable, Sendable {
    /// Seconds between the last good read and the snapshot's "now".
    public let age: TimeInterval
    /// The latest failure, standard error included.
    public let failure: String
}

/// How many cards show one status.
public struct BoardStatusCount: Equatable, Sendable, Identifiable {
    public let status: BoardStatus
    public let count: Int
    public var id: String { status.rawValue }
}

/// The board from the queue and its item journeys: columns by class and lane, a status and colour
/// per card, and the focused item's dependency lines.
public struct BoardViewModel: Equatable, Sendable {
    /// Ordered by class rank, then lane; cards within a column keep queue order.
    public let columns: [BoardColumn]
    /// The focused item, when it is on the board.
    public let focus: String?
    /// The focused item's lines: from each item it waits on that is on the board, then to each
    /// item on the board that waits on it. Empty without focus.
    public let lines: [DependencyLine]
    /// Set when the queue has no items.
    public let emptyState: BoardEmptyState?
    /// Set when the queue is kept after a failed read.
    public let staleMark: BoardStaleMark?
    /// The statuses on the board, in `BoardStatus` order, with how many cards show each.
    public let statusCounts: [BoardStatusCount]
    public let itemCount: Int
    /// Each confirmed landing's move into the landed place, in queue order.
    public let landings: [LandingMove]

    /// - Parameters:
    ///   - now: The snapshot's "now". Without one, a stale queue's age is taken at its latest
    ///     failure, so a capture never reads the wall clock.
    ///   - focus: The hovered item, or a capture's `--focus`. An id not on the board focuses nothing.
    ///   - progress: Croisquessein's own state for items the queue cannot describe; it wins over
    ///     the queue's waits. A reported landing keeps the card in place.
    ///   - journeys: Current merge queue observations by item id. A confirmed landing in the queue
    ///     takes precedence. Otherwise a current observation supplies the card's status.
    public init(
        queue: QueueState, now: Date? = nil, focus: String? = nil, progress: [String: ItemProgress] = [:],
        journeys: [String: JourneyState]? = nil
    ) {
        let cards = queue.items.map { item in
            let landing = queue.landing(item.id)
            let journey = landing?.isConfirmed == true ? nil : journeys?[item.id].map { BoardJourney($0, now: now) }
            let status = journey?.status ?? Self.status(of: item, progress: progress[item.id], landing: landing)
            let waits = status == .landed ? [] : item.waitsOnItems + item.waitsOnDecisions
            return BoardCard(
                id: item.id, title: item.title, itemClass: item.itemClass, lane: item.lane, tier: item.tier,
                status: status, journey: journey, waitsOn: waits, placement: item.placement)
        }
        var places: [String: (column: String, index: Int)] = [:]
        var counts: [String: Int] = [:]
        for card in cards {
            let key = "\(card.itemClass.rawValue)/\(card.lane)"
            places[card.id] = (key, counts[key, default: 0])
            if card.status != .landed { counts[key, default: 0] += 1 }
        }
        var groups: [String: (QueueItem.ItemClass, String, [BoardCard])] = [:]
        for card in cards where card.status != .landed {
            let key = "\(card.itemClass.rawValue)/\(card.lane)"
            groups[key, default: (card.itemClass, card.lane, [])].2.append(card)
        }
        let ordered: ((QueueItem.ItemClass, String), (QueueItem.ItemClass, String)) -> Bool = {
            $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1
        }
        var columns = groups.values
            .sorted { ordered(($0.0, $0.1), ($1.0, $1.1)) }
            .map { BoardColumn(itemClass: $0.0, lane: $0.1, cards: $0.2) }
        let arrived = cards.filter { $0.status == .landed }
        // Each landed card starts in the column it belongs to, or where that column would stand.
        landings = arrived.map { card in
            let origin = columns.firstIndex { !ordered(($0.itemClass, $0.lane), (card.itemClass, card.lane)) }
                ?? columns.count
            let place = places[card.id].flatMap { place in columns.contains { $0.id == place.column } ? place : nil }
            return LandingMove(item: card.id, columns: columns.count - origin, origin: place)
        }
        if let first = arrived.first {
            columns.append(BoardColumn(itemClass: first.itemClass, lane: "", cards: arrived, isLanded: true))
        }
        self.columns = columns
        itemCount = cards.count
        statusCounts = BoardStatus.allCases.compactMap { status in
            let count = cards.filter { $0.status == status }.count
            return count > 0 ? BoardStatusCount(status: status, count: count) : nil
        }

        let ids = Set(cards.map(\.id))
        if let focus, let focused = cards.first(where: { $0.id == focus }) {
            self.focus = focus
            var lines: [DependencyLine] = []
            for dependency in focused.waitsOn where ids.contains(dependency) && dependency != focus {
                lines.append(DependencyLine(from: dependency, to: focus))
            }
            for card in cards where card.id != focus && card.waitsOn.contains(focus) {
                lines.append(DependencyLine(from: focus, to: card.id))
            }
            var seen = Set<DependencyLine>()
            self.lines = lines.filter { seen.insert($0).inserted }
        } else {
            self.focus = nil
            lines = []
        }

        let read = queue.queueRead
        if read.status == .stale, let readAt = read.readAt, let failure = read.failure {
            let reference = now ?? failure.at
            staleMark = BoardStaleMark(age: max(0, reference.timeIntervalSince(readAt)), failure: failure.description)
        } else {
            staleMark = nil
        }
        if cards.isEmpty {
            switch read.status {
            case .notSet: emptyState = .noWorkSource
            case .notRead: emptyState = .notRead
            case .failed: emptyState = .failed(read.failure?.description ?? "")
            case .fresh, .stale: emptyState = .emptyQueue
            }
        } else {
            emptyState = nil
        }
    }

    /// A card's status: its landing first (confirmed, or only reported), then Croisquessein's own
    /// progress, then a decision it waits on, then an item, else eligible. A decision goes before
    /// an item because only a human can rule on it.
    static func status(of item: QueueItem, progress: ItemProgress?, landing: ItemLanding? = nil) -> BoardStatus {
        if let landing { return landing.isConfirmed ? .landed : .landingUnconfirmed }
        if let progress { return progress.status }
        if !item.waitsOnDecisions.isEmpty { return .waitingOnDecision }
        if !item.waitsOnItems.isEmpty { return .waitingOnItem }
        return .eligible
    }

    /// The card called `id`, if it is on the board.
    public func card(_ id: String) -> BoardCard? {
        for column in columns {
            if let card = column.cards.first(where: { $0.id == id }) { return card }
        }
        return nil
    }

    /// The move into the landed place of the card called `id`, or nil when its landing is not
    /// confirmed: a card moves only on a confirmed landing.
    public func landing(_ id: String) -> LandingMove? {
        landings.first { $0.item == id }
    }

    /// How the card called `id` stands under the current focus.
    public func emphasis(of id: String) -> CardEmphasis {
        guard let focus else { return .none }
        if id == focus { return .focused }
        return lines.contains { $0.from == id || $0.to == id } ? .related : .none
    }
}

extension BoardStrings {
    /// A class's column name: "Slice", "Decision owed".
    public static func className(_ itemClass: QueueItem.ItemClass, bundle: Bundle? = nil) -> String {
        string("board.class.\(itemClass.rawValue)", bundle: bundle)
    }

    /// "Tier 2", or "Untiered".
    public static func tier(_ tier: QueueItem.Tier, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        switch tier {
        case .untiered: string("board.untiered", bundle: bundle)
        case .tier(let number): String(format: string("board.tier", bundle: bundle), locale: locale, number)
        }
    }

    /// "Goes first" or "Last, alone".
    public static func placement(_ placement: QueueItem.Placement, bundle: Bundle? = nil) -> String {
        string("board.placement.\(placement.rawValue)", bundle: bundle)
    }
}

// MARK: Find, filter, sort and page (S-132)

/// Projects' filters (S-132): at most one lane, version, state and work kind, each independent,
/// so a row shows only when it passes every one that is set. Kept in the project's place as
/// `dimension=value` names; a name this build does not know is ignored, never an error.
public struct WorkFilters: Equatable, Sendable {
    public enum Dimension: String, CaseIterable, Sendable {
        case lane, version, state, kind
    }

    public var lane: String?
    public var version: String?
    public var state: BoardStatus?
    public var kind: QueueItem.ItemClass?

    public init(
        lane: String? = nil, version: String? = nil, state: BoardStatus? = nil, kind: QueueItem.ItemClass? = nil
    ) {
        self.lane = lane
        self.version = version
        self.state = state
        self.kind = kind
    }

    /// Reads the names a project's place keeps. The last name for a dimension wins.
    public init(names: [String]) {
        self.init()
        for name in names {
            let parts = name.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, let dimension = Dimension(rawValue: parts[0]) else { continue }
            set(dimension, to: parts[1])
        }
    }

    /// The names to keep, in dimension order.
    public var names: [String] {
        Dimension.allCases.compactMap { dimension in value(dimension).map { "\(dimension.rawValue)=\($0)" } }
    }

    public var isEmpty: Bool { names.isEmpty }

    /// The dimension's value as its name, or nil for any.
    public func value(_ dimension: Dimension) -> String? {
        switch dimension {
        case .lane: lane
        case .version: version
        case .state: state?.rawValue
        case .kind: kind.map { String($0.rawValue) }
        }
    }

    /// Sets one dimension by name, nil for any, leaving the others as they are. A name that
    /// does not read as that dimension's value clears it.
    public mutating func set(_ dimension: Dimension, to name: String?) {
        let name = name.flatMap { $0.isEmpty ? nil : $0 }
        switch dimension {
        case .lane: lane = name
        case .version: version = name
        case .state: state = name.flatMap(BoardStatus.init(rawValue:))
        case .kind: kind = name.flatMap(Int.init).flatMap(QueueItem.ItemClass.init(rawValue:))
        }
    }

    func admits(_ row: ProjectsListModel.Row) -> Bool {
        (lane == nil || row.lane == lane) && (version == nil || row.version == version)
            && (state == nil || row.status == state) && (kind == nil || row.kind == kind)
    }
}

/// How Projects orders the rows it shows (S-132). Display only: every row keeps its queue rank and
/// the service's dispatch order is untouched. Ties keep dispatch order.
public struct WorkSort: Equatable, Sendable {
    public enum Key: String, CaseIterable, Sendable {
        case rank, title, number, lane
    }

    public var key: Key
    public var reversed: Bool

    public init(_ key: Key = .rank, reversed: Bool = false) {
        self.key = key
        self.reversed = reversed
    }

    /// Reads a place's sort name: `title`, or `-title` reversed; nil or unknown is queue rank.
    public init(name: String?) {
        let reversed = name?.hasPrefix("-") == true
        let raw = reversed ? String(name!.dropFirst()) : name
        self.init(raw.flatMap(Key.init(rawValue:)) ?? .rank, reversed: reversed)
    }

    /// The name to keep: nil for dispatch order, the default.
    public var name: String? {
        key == .rank && !reversed ? nil : (reversed ? "-" : "") + key.rawValue
    }

    func ordered(_ rows: [ProjectsListModel.Row]) -> [ProjectsListModel.Row] {
        rows.sorted { lhs, rhs in
            let order: ComparisonResult = switch key {
            case .rank: lhs.rank < rhs.rank ? .orderedAscending : (lhs.rank > rhs.rank ? .orderedDescending : .orderedSame)
            case .title: lhs.title.localizedStandardCompare(rhs.title)
            case .number: lhs.number.localizedStandardCompare(rhs.number)
            case .lane: lhs.lane.localizedStandardCompare(rhs.lane)
            }
            if order == .orderedSame { return lhs.rank < rhs.rank }
            return (order == .orderedAscending) != reversed
        }
    }
}

/// What Projects shows of the open list (S-132): the search, the filters and the sort.
public struct WorkQuery: Equatable, Sendable {
    public var search: String
    public var filters: WorkFilters
    public var sort: WorkSort

    public init(search: String = "", filters: WorkFilters = WorkFilters(), sort: WorkSort = WorkSort()) {
        self.search = search
        self.filters = filters
        self.sort = sort
    }

    /// A place's query, as Projects keeps it.
    public init(place: ProjectPlace) {
        self.init(search: place.search ?? "", filters: WorkFilters(names: place.filters), sort: WorkSort(name: place.sort))
    }

    /// Whether the search or a filter hides any row; sorting hides none.
    public var narrows: Bool { !terms.isEmpty || !filters.isEmpty }

    /// The search's words. Every one must appear in the row's title, number, queue key or project.
    var terms: [String] {
        search.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    func matches(_ row: ProjectsListModel.Row) -> Bool {
        guard filters.admits(row) else { return false }
        let fields = [row.title, row.number, row.id, ProjectName.short(row.repository), row.repository]
        return terms.allSatisfy { term in
            fields.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

/// One page of the rows Projects shows (S-132): which rows, and where they sit among them all.
public struct WorkPage: Equatable, Sendable {
    public let rows: [ProjectsListModel.Row]
    /// From 0.
    public let index: Int
    public let count: Int
    /// The first and last row's places among the shown rows, from 1; both 0 when none are shown.
    public let first: Int
    public let last: Int
    public let total: Int

    public var hasPrevious: Bool { index > 0 }
    public var hasNext: Bool { index + 1 < count }
}
