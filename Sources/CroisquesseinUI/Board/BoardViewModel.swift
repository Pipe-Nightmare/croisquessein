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
    ///   - landing: The landing follows (S-138). A follow still on its way to master marks the card
    ///     a pending landing (B-27) where neither the queue's landing nor a journey says more.
    public init(
        queue: QueueState, now: Date? = nil, focus: String? = nil, progress: [String: ItemProgress] = [:],
        journeys: [String: JourneyState]? = nil, landing follows: LandingState? = nil
    ) {
        let cards = queue.items.map { item in
            let landing = queue.landing(item.id)
            let journey = landing?.isConfirmed == true ? nil : journeys?[item.id].map { BoardJourney($0, now: now) }
            let follow = follows?.follow(item: item.id, repository: item.repository)
            let status = journey?.status
                ?? Self.status(of: item, progress: progress[item.id], landing: landing, follow: follow)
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

    /// A card's status: its landing first (confirmed, or only reported), then a landing still
    /// pending, then Croisquessein's own progress, then a decision it waits on, then an item, else
    /// eligible. A decision goes before an item because only a human can rule on it.
    static func status(
        of item: QueueItem, progress: ItemProgress?, landing: ItemLanding? = nil, follow: LandingFollow? = nil
    ) -> BoardStatus {
        if let landing { return landing.isConfirmed ? .landed : .landingUnconfirmed }
        if let follow, isPending(follow) { return .landingPending }
        if let progress { return progress.status }
        if !item.waitsOnDecisions.isEmpty { return .waitingOnDecision }
        if !item.waitsOnItems.isEmpty { return .waitingOnItem }
        return .eligible
    }

    /// Whether `follow`'s change is still on its way to master, so a second start would build it
    /// again: awaiting evidence, checked without confirmation, or refused until the change it is
    /// stacked on lands. A confirmed landing has arrived; a failed one may be worked again.
    static func isPending(_ follow: LandingFollow) -> Bool {
        switch follow.evidence {
        case .awaiting, .unconfirmed, .refused: true
        case .confirmed, .failed: false
        }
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
        hiding(row).isEmpty
    }
    /// The set filters that leave `row` out, in dimension order (S-168).
    func hiding(_ row: ProjectsListModel.Row) -> [Dimension] {
        Dimension.allCases.filter { dimension in
            switch dimension {
            case .lane: lane != nil && row.lane != lane
            case .version: version != nil && row.version != version
            case .state: state != nil && row.status != state
            case .kind: kind != nil && row.kind != kind
            }
        }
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

/// Rows whose number or queue key is exactly the search but which the filters hide (S-168): what
/// Projects offers to show without retyping the search or losing the filters. One row, or several
/// where projects share the number; none is no value at all.
public struct HiddenMatches: Equatable, Sendable {
    /// The search, trimmed: the number the rows share.
    public let number: String
    /// The hidden rows, in dispatch order.
    public let rows: [ProjectsListModel.Row]
    /// The set filters that hide at least one of them, in dimension order: what a lift clears.
    public let hiding: [WorkFilters.Dimension]
    /// The rows among `rows` of the open list, with the search `query` and its filters: nil when
    /// the search is not a single word, no filter is set, or no row it names exactly is hidden.
    init?(rows all: [ProjectsListModel.Row], query: WorkQuery) {
        let terms = query.terms
        guard terms.count == 1, let number = terms.first, !query.filters.isEmpty else { return nil }
        func exact(_ field: String) -> Bool {
            field.compare(number, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        let rows = all.filter { (exact($0.number) || exact($0.id)) && !query.filters.admits($0) }
        guard !rows.isEmpty else { return nil }
        let hiding = Set(rows.flatMap(query.filters.hiding))
        self.number = number
        self.rows = rows
        self.hiding = WorkFilters.Dimension.allCases.filter(hiding.contains)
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

// MARK: Lanes (S-135)

/// One lane of one repository: the key a lane group, its drill-down and its filters use. A row
/// with no lane (blank, or `-`) belongs to the repository's unassigned group, whose lane is "".
public struct LaneKey: Hashable, Sendable {
    public let repository: String
    public let lane: String

    public init(repository: String, lane: String) {
        self.repository = repository
        self.lane = lane
    }

    /// The group a row's lane belongs to: its name as given, or "" for none.
    static func lane(of name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespaces)
        return name == "-" ? "" : name
    }

    /// Whether this is the repository's group of work with no lane.
    public var isUnassigned: Bool { lane.isEmpty }
}

/// One lane in Projects' Lanes tab (S-135): who owns it, how much work it holds and the first item
/// it could start, independently of work kind. Its rows are the queue's own, in source order.
public struct LaneGroup: Identifiable, Equatable, Sendable {
    /// Who owns the lane, always said: a name, none named, or not supplied by the source.
    public enum Owner: Equatable, Sendable {
        case named(String)
        /// The source declares the lane and names no owner.
        case unnamed
        /// The source does not declare the lane, so it cannot say who owns it.
        case notSupplied
    }

    /// One work kind among the lane's rows, with how many it has: a filter the lane offers.
    public struct KindCount: Equatable, Sendable {
        public let kind: QueueItem.ItemClass
        public let count: Int
    }

    public let key: LaneKey
    /// Whether the work source declares this lane; otherwise it comes from its rows alone.
    public let declared: Bool
    public let owner: Owner
    /// The lane's rows that the search and filters let through, in source order.
    public let rows: [ProjectsListModel.Row]
    /// Each kind among the lane's rows before the kind filter, in class order. Choosing one
    /// filters every lane at once and the lane stays one group.
    public let kinds: [KindCount]

    public var id: String { key.repository + "\n" + key.lane }
    public var total: Int { rows.count }
    public var ready: Int { rows.filter { $0.status == .eligible }.count }
    public var waiting: Int { rows.filter { $0.status == .waitingOnItem || $0.status == .waitingOnDecision }.count }
    /// The first row nothing holds back, in source order; nil when none is, as in an empty lane.
    public var next: ProjectsListModel.Row? { rows.first { $0.status == .eligible } }
}

/// What the Lanes tab cannot vouch for (S-135), said rather than hidden.
public enum LaneCoverageGap: Hashable, Sendable {
    /// The source declares no lanes for this repository: its groups come from its rows alone, and
    /// no owner is known.
    case notDeclared(repository: String)
    /// Lanes that rows name and the source does not declare, in repositories that declare others.
    case undeclared(count: Int)
    /// Rows with no lane at all.
    case unassigned(count: Int)
    /// Lane entries the source sent that could not be read.
    case refused(count: Int)
}

/// Projects' Lanes tab (S-135): the queue's rows grouped by repository and lane, declared lanes
/// first in the source's order with their owners, then lanes only the rows name, then the work
/// with no lane. The search and filters narrow every group's rows; only the lane filter and a
/// search that matches nothing in a group hide one, so a kind filter never splits or drops a lane.
public struct ProjectLanesModel: Equatable, Sendable {
    public let groups: [LaneGroup]
    public let coverage: [LaneCoverageGap]

    public init(list: ProjectsListModel, queue: QueueState) {
        let declared = (queue.lanes ?? []).filter { list.project == nil || $0.repository == list.project }
        var repositories = list.projects.filter { list.project == nil || $0 == list.project }
        for lane in declared where !repositories.contains(lane.repository) { repositories.append(lane.repository) }
        var kindless = list.query
        kindless.filters.kind = nil
        var groups: [LaneGroup] = []
        var coverage: [LaneCoverageGap] = []
        var undeclared = 0
        for repository in repositories {
            let own = list.rows.filter { $0.repository == repository }
            let lanes = declared.filter { $0.repository == repository }
            var keys = lanes.map(\.lane)
            for row in own {
                let lane = LaneKey.lane(of: row.lane)
                if !lane.isEmpty, !keys.contains(lane) { keys.append(lane) }
            }
            if own.contains(where: { LaneKey.lane(of: $0.lane).isEmpty }) { keys.append("") }
            if lanes.isEmpty, !own.isEmpty { coverage.append(.notDeclared(repository: repository)) }
            for lane in keys {
                let declaration = lanes.first { $0.lane == lane }
                if declaration == nil, !lane.isEmpty, !lanes.isEmpty { undeclared += 1 }
                if let only = list.query.filters.lane, only != lane { continue }
                let members = own.filter { LaneKey.lane(of: $0.lane) == lane }
                let rows = members.filter(list.query.matches)
                if !list.query.terms.isEmpty, rows.isEmpty { continue }
                var counts: [QueueItem.ItemClass: Int] = [:]
                for row in members where kindless.matches(row) { counts[row.kind, default: 0] += 1 }
                let owner: LaneGroup.Owner = declaration.map { $0.owner.map(LaneGroup.Owner.named) ?? .unnamed } ?? .notSupplied
                groups.append(LaneGroup(
                    key: LaneKey(repository: repository, lane: lane), declared: declaration != nil, owner: owner,
                    rows: rows, kinds: counts.keys.sorted().map { LaneGroup.KindCount(kind: $0, count: counts[$0]!) }))
            }
        }
        if undeclared > 0 { coverage.append(.undeclared(count: undeclared)) }
        let unassigned = list.rows.filter { LaneKey.lane(of: $0.lane).isEmpty }.count
        if unassigned > 0 { coverage.append(.unassigned(count: unassigned)) }
        if !queue.refusedLanes.isEmpty { coverage.append(.refused(count: queue.refusedLanes.count)) }
        self.groups = groups
        self.coverage = coverage
    }

    public init(snapshot: CroisquesseinSnapshot, project: String? = nil, query: WorkQuery = WorkQuery()) {
        self.init(list: ProjectsListModel(snapshot: snapshot, project: project, query: query), queue: snapshot.queue)
    }

    /// The group keyed `key`, for its drill-down, or nil when the filters or the queue no longer
    /// hold it.
    public func group(_ key: LaneKey?) -> LaneGroup? {
        key.flatMap { key in groups.first { $0.key == key } }
    }
}

// MARK: Roadmap (S-136)

/// One release of one repository: the key a roadmap group, its drill-down and the version filter
/// use. Work with no version (blank, or `-`) belongs to the repository's unversioned group, whose
/// version is "".
public struct ReleaseKey: Hashable, Sendable {
    public let repository: String
    public let version: String

    public init(repository: String, version: String) {
        self.repository = repository
        self.version = version
    }

    /// The group a row's version belongs to: the version as given, or "" for none.
    static func version(of name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespaces)
        return name == "-" ? "" : name
    }

    /// Whether this is the repository's group of work with no version.
    public var isUnversioned: Bool { version.isEmpty }
}

/// One group in Projects' Roadmap tab (S-136): a release, or a repository's unversioned work. Its
/// progress comes from the source's release record, never from the open queue, so a release with
/// nothing ready still shows what landed and what is parked; its queue counts are the rows still
/// open, kept apart.
public struct ReleaseGroup: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case current, upcoming, parked, unversioned
    }

    /// How much of the release's history the group can show.
    public enum History: Equatable, Sendable {
        /// The source vouches for every slice.
        case complete
        /// The source sent a record that may leave slices out.
        case partial
        /// The source sent no record for this release: only the open queue is known.
        case unavailable
        /// Unversioned work belongs to no release, so it has no history to show.
        case none
    }

    /// The release's slices by recorded state, each slice once however many features it builds.
    public struct Progress: Equatable, Sendable {
        public let total: Int
        public let landed: Int
        public let parked: Int
        public var open: Int { total - landed - parked }
    }

    /// One feature and how many of its slices have landed. A slice shared with another feature
    /// counts here and there, but once in the release.
    public struct Feature: Equatable, Sendable {
        public let id: String
        public let title: String?
        public let total: Int
        public let landed: Int
    }

    /// Why a group offers no next candidate.
    public enum NoNext: Equatable, Sendable {
        /// The last queue read failed: out-of-date totals cannot put work forward.
        case stale
        /// Nothing of it is in the queue.
        case empty
        /// A parked release has nothing in the queue.
        case parked
        /// The search and filters leave nothing.
        case filtered
        /// Everything in it waits.
        case notReady
    }

    public let key: ReleaseKey
    public let kind: Kind
    public let history: History
    /// Nil when there is no record to count from.
    public let progress: Progress?
    public let features: [Feature]
    /// The recorded slices, in the source's order, for the drill-down.
    public let slices: [SliceRecord]
    /// The group's open rows that the search and filters let through, in source order.
    public let rows: [ProjectsListModel.Row]
    /// Whether the last queue read failed, so every count is the last good read's.
    public let stale: Bool

    public var id: String { key.repository + "\n" + key.version }
    public var queued: Int { rows.count }
    public var ready: Int { rows.filter { $0.status == .eligible }.count }
    public var waiting: Int { rows.filter { $0.status == .waitingOnItem || $0.status == .waitingOnDecision }.count }

    /// The first row nothing holds back, in source order; never from a stale read.
    public var next: ProjectsListModel.Row? {
        stale ? nil : rows.first { $0.status == .eligible }
    }

    /// Why there is no next candidate, or nil when there is one.
    public func noNext(narrowed: Bool) -> NoNext? {
        if stale { return .stale }
        if next != nil { return nil }
        if !rows.isEmpty { return .notReady }
        if kind == .parked { return .parked }
        return narrowed ? .filtered : .empty
    }
}

/// What the Roadmap tab cannot vouch for (S-136), said rather than hidden.
public enum RoadmapCoverageGap: Hashable, Sendable {
    /// The source sends no release records for this repository: its releases come from its rows
    /// alone, with no history.
    case notSupplied(repository: String)
    /// Versions rows name that the source records no release for, in repositories that record others.
    case unrecorded(count: Int)
    /// Release entries the source sent that could not be read.
    case refused(count: Int)
}

/// Projects' Roadmap tab (S-136): each repository's current, upcoming and parked releases, then its
/// unversioned work. Release progress is read from the source's release records, independently of
/// how much work is open; the queue's rows show what is still to do and which comes next. Only the
/// version filter and a search that matches nothing in a group hide one, so a release whose work
/// is all landed or parked stays on show.
public struct ProjectRoadmapModel: Equatable, Sendable {
    public let groups: [ReleaseGroup]
    public let coverage: [RoadmapCoverageGap]

    public init(list: ProjectsListModel, queue: QueueState) {
        let records = (queue.releases ?? []).filter { list.project == nil || $0.repository == list.project }
        var repositories = list.projects.filter { list.project == nil || $0 == list.project }
        for record in records where !repositories.contains(record.repository) { repositories.append(record.repository) }
        let stale = list.staleMark != nil
        let only = list.query.filters.version.map(ReleaseKey.version(of:))
        var groups: [ReleaseGroup] = []
        var coverage: [RoadmapCoverageGap] = []
        var unrecorded = 0
        for repository in repositories {
            let own = list.rows.filter { $0.repository == repository }
            let recorded = records.filter { $0.repository == repository }
            var versions = recorded.map(\.version)
            for row in own {
                let version = ReleaseKey.version(of: row.version)
                if !version.isEmpty, !versions.contains(version) { versions.append(version) }
            }
            if recorded.isEmpty, !own.isEmpty { coverage.append(.notSupplied(repository: repository)) }
            var built: [ReleaseGroup] = []
            for version in versions + (own.contains { ReleaseKey.version(of: $0.version).isEmpty } ? [""] : []) {
                let record = recorded.first { $0.version == version }
                if record == nil, !version.isEmpty, !recorded.isEmpty { unrecorded += 1 }
                if let only, only != version { continue }
                let rows = own.filter { ReleaseKey.version(of: $0.version) == version }.filter(list.query.matches)
                if !list.query.terms.isEmpty, rows.isEmpty { continue }
                built.append(Self.group(
                    ReleaseKey(repository: repository, version: version), record: record, rows: rows,
                    current: queue.currentVersion, stale: stale))
            }
            // Current, then upcoming, then parked, then unversioned; the source's order within each.
            groups += ReleaseGroup.Kind.allCases.flatMap { kind in built.filter { $0.kind == kind } }
        }
        if unrecorded > 0 { coverage.append(.unrecorded(count: unrecorded)) }
        if !queue.refusedReleases.isEmpty { coverage.append(.refused(count: queue.refusedReleases.count)) }
        self.groups = groups
        self.coverage = coverage
    }

    public init(snapshot: CroisquesseinSnapshot, project: String? = nil, query: WorkQuery = WorkQuery()) {
        self.init(list: ProjectsListModel(snapshot: snapshot, project: project, query: query), queue: snapshot.queue)
    }

    /// The group keyed `key`, for its drill-down, or nil when the filters or the queue no longer
    /// hold it.
    public func group(_ key: ReleaseKey?) -> ReleaseGroup? {
        key.flatMap { key in groups.first { $0.key == key } }
    }

    private static func group(
        _ key: ReleaseKey, record: ReleaseRecord?, rows: [ProjectsListModel.Row], current: String?, stale: Bool
    ) -> ReleaseGroup {
        let kind: ReleaseGroup.Kind
        if key.isUnversioned {
            kind = .unversioned
        } else if let state = record?.state {
            kind = switch state {
            case .current: .current
            case .upcoming: .upcoming
            case .parked: .parked
            }
        } else {
            kind = key.version == current ? .current : .upcoming
        }
        guard let record else {
            return ReleaseGroup(key: key, kind: kind, history: key.isUnversioned ? .none : .unavailable, progress: nil,
                                features: [], slices: [], rows: rows, stale: stale)
        }
        // Counted from the slices, each once: a feature is never a slice, and a slice two
        // features share lands once.
        let landed = Set(record.slices.filter { $0.state == .landed }.map(\.id))
        let progress = ReleaseGroup.Progress(
            total: record.slices.count, landed: landed.count, parked: record.slices.filter { $0.state == .parked }.count)
        let features = record.features.map { feature in
            ReleaseGroup.Feature(id: feature.id, title: feature.title, total: feature.slices.count,
                                 landed: feature.slices.filter(landed.contains).count)
        }
        return ReleaseGroup(key: key, kind: kind, history: record.vouchedHistory == .complete ? .complete : .partial,
                            progress: progress, features: features, slices: record.slices, rows: rows, stale: stale)
    }
}

// MARK: Totals (S-184)

/// One count among a lane's or release's open rows, by the state the board gives each row: ready,
/// waiting (on an item or a decision), or any other state a row is actually in. A row is in exactly
/// one, so the counts always add up to the group's open total.
public enum OpenCount: Hashable, Sendable {
    case ready
    case waiting
    /// Every other state, each counted on its own: running, built, parked, in a landing and so on.
    case state(BoardStatus)

    /// The count a row in `status` belongs to.
    public init(_ status: BoardStatus) {
        switch status {
        case .eligible: self = .ready
        case .waitingOnItem, .waitingOnDecision: self = .waiting
        default: self = .state(status)
        }
    }

    /// Whether a row in `status` is counted here.
    public func holds(_ status: BoardStatus) -> Bool { OpenCount(status) == self }
}

/// A group's open rows counted by actual state (S-184). Ready and waiting are always counted, even
/// at zero; every other state appears once a row is in it, in the board's status order. Each count
/// keeps its rows, so opening it shows exactly what it counted.
public struct OpenTotals: Equatable, Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public let count: OpenCount
        /// The rows it counts, in the group's order.
        public let rows: [ProjectsListModel.Row]
        public var id: OpenCount { count }
        public var value: Int { rows.count }
    }

    /// The group's open rows, in its order.
    public let rows: [ProjectsListModel.Row]
    public let entries: [Entry]

    public init(rows: [ProjectsListModel.Row]) {
        self.rows = rows
        let residual = BoardStatus.allCases.compactMap { status -> OpenCount? in
            guard case .state = OpenCount(status), rows.contains(where: { $0.status == status }) else { return nil }
            return OpenCount(status)
        }
        entries = ([.ready, .waiting] + residual).map { count in
            Entry(count: count, rows: rows.filter { count.holds($0.status) })
        }
    }

    public var total: Int { rows.count }

    /// The rows `count` names, or every open row for nil.
    public func rows(_ count: OpenCount?) -> [ProjectsListModel.Row] {
        guard let count else { return rows }
        return rows.filter { count.holds($0.status) }
    }

    /// The counts beyond ready and waiting: the states the open total also holds.
    public var residual: [Entry] { entries.filter { if case .state = $0.count { true } else { false } } }
}

extension LaneGroup {
    /// The lane's open rows by actual state (S-184).
    public var totals: OpenTotals { OpenTotals(rows: rows) }
}

extension ReleaseGroup {
    /// The release's open queue rows by actual state (S-184), kept apart from its recorded history.
    public var totals: OpenTotals { OpenTotals(rows: rows) }

    /// What the release's progress is counted out of (S-184): its recorded slices, a lower bound on
    /// them where the record may leave some out, unknown with no record, or nothing for work that
    /// belongs to no release.
    public enum Denominator: Equatable, Sendable {
        case recorded(Int)
        case atLeast(Int)
        case unknown
        case noRelease
    }

    public var denominator: Denominator {
        if kind == .unversioned { return .noRelease }
        guard let progress else { return .unknown }
        return history == .complete ? .recorded(progress.total) : .atLeast(progress.total)
    }

    /// The recorded slices in `state`, or all of them for nil, in the source's order.
    public func slices(_ state: SliceRecord.State?) -> [SliceRecord] {
        guard let state else { return slices }
        return slices.filter { $0.state == state }
    }
}

extension ProjectLanesModel {
    /// The repositories whose source declares no lanes (S-184), in order: explained once above the
    /// lanes, so their cards do not repeat that no lane is declared and no owner is known.
    public var undeclaredRepositories: [String] {
        coverage.compactMap { if case let .notDeclared(repository) = $0 { repository } else { nil } }
    }

    /// Whether `group`'s repository declares no lanes at all.
    public func explainedOnce(_ group: LaneGroup) -> Bool {
        undeclaredRepositories.contains(group.key.repository)
    }

    /// Every lane's open rows, which together are the rows the queue tab shows with the same search
    /// and filters: no row is in two lanes.
    public var totals: OpenTotals { OpenTotals(rows: groups.flatMap(\.rows)) }
}

extension ProjectRoadmapModel {
    /// Every release's and the unversioned work's open rows: no row is in two groups.
    public var totals: OpenTotals { OpenTotals(rows: groups.flatMap(\.rows)) }
}
