import CroisquesseinKit
import Foundation

/// What the board says about one item. Never colour alone: each status carries a palette role,
/// an SF Symbol and a word in the `Board` table, and a card shows all three.
public enum BoardStatus: String, CaseIterable, Sendable, Identifiable {
    /// Nothing holds it back: it can be dispatched.
    case eligible
    /// It waits on another item that is still open.
    case waitingOnItem
    /// It waits on a decision (`D-NN`) that has no ruling yet.
    case waitingOnDecision
    /// A session is working on it.
    case running
    /// Its gate passed; it has not landed yet.
    case built
    /// It was stopped and waits for a human.
    case parked
    /// A worker reported it landed, and the remote has not confirmed it: it stays where it is.
    case landingUnconfirmed
    /// The remote confirmed its landing (S-41): it has arrived in its landed place.
    case landed
    case queued
    case held
    case gating
    case landing
    case rejected

    public var id: String { rawValue }

    /// The colour of the status's symbol. Only S-04's named roles.
    public var role: PaletteRole {
        switch self {
        case .eligible: Palette.textPrimary
        case .waitingOnItem: StatusRole.waiting.role
        case .waitingOnDecision: StatusRole.attention.role
        case .running: StatusRole.running.role
        case .built: StatusRole.built.role
        case .parked: StatusRole.failed.role
        case .landingUnconfirmed: Palette.textSecondary
        case .landed: StatusRole.landed.role
        case .queued, .held, .landing: StatusRole.waiting.role
        case .gating: StatusRole.running.role
        case .rejected: StatusRole.failed.role
        }
    }

    /// The SF Symbol drawn beside the word, in `role`.
    public var symbol: String {
        switch self {
        case .eligible: "arrow.right.circle.fill"
        case .waitingOnItem: "link.circle.fill"
        case .waitingOnDecision: "questionmark.circle.fill"
        case .running: StatusRole.running.symbol
        case .built: StatusRole.built.symbol
        case .parked: "parkingsign.circle.fill"
        case .landingUnconfirmed: "hourglass.circle.fill"
        case .landed: StatusRole.landed.symbol
        case .queued: "clock.fill"
        case .held: "pause.circle.fill"
        case .gating: "checklist"
        case .landing: "arrow.down.circle.fill"
        case .rejected: StatusRole.failed.symbol
        }
    }

    /// The word's key in the `Board` table.
    public var wordKey: String { "board.status.\(rawValue)" }

    public var word: String { word(bundle: .module) }

    public func word(bundle: Bundle) -> String {
        BoardStrings.string(wordKey, bundle: bundle)
    }
}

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

/// How a card stands while an item is focused.
public enum CardEmphasis: Sendable {
    case none
    case focused
    /// A dependency or dependent of the focused item: at the other end of one of its lines.
    case related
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

/// Strings in the `Board` table, `Resources/Board.xcstrings`.
public enum BoardStrings {
    public static let table = "Board"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "12 items", with each locale's plural forms.
    public static func itemCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("board.count.items", bundle: bundle), locale: locale, count)
    }

    /// The landed place's column name: "Landed".
    public static func landedColumn(bundle: Bundle? = nil) -> String {
        string("board.column.landed", bundle: bundle)
    }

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

    /// "Waits on S-16, D-17".
    public static func waitsOn(_ ids: [String], bundle: Bundle? = nil, locale: Locale = .current) -> String {
        let list = ids.formatted(.list(type: .and, width: .narrow).locale(locale))
        return String(format: string("board.waitsOn", bundle: bundle), locale: locale, list)
    }

    /// "Goes first" or "Last, alone".
    public static func placement(_ placement: QueueItem.Placement, bundle: Bundle? = nil) -> String {
        string("board.placement.\(placement.rawValue)", bundle: bundle)
    }

    /// "Stale: read 2 hours, 48 minutes ago", the age in each locale's own words and plurals.
    public static func stale(age: TimeInterval, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("board.stale", bundle: bundle), locale: locale, duration(age, locale: locale))
    }

    /// An age in whole minutes, at most two units: "2 hours, 48 minutes", "3 days, 1 hour".
    public static func duration(_ age: TimeInterval, locale: Locale = .current) -> String {
        let minutes = Int64(max(0, age) / 60)
        return Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2).locale(locale))
    }
}
