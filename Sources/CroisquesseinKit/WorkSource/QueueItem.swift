import Foundation

/// One row of the ranked backlog, as the work-source command prints it (`docs/ADAPTERS.md#work-source`).
/// Croisquessein never parses tracker files itself; everything here comes from the command.
public struct QueueItem: Codable, Equatable, Sendable, Identifiable {
    /// The row's class: its rank in SPEC.md's Order, 0 (a decision owed) to 7 (a refactor candidate).
    public enum ItemClass: Int, Codable, Sendable, CaseIterable, Comparable {
        case decisionOwed = 0
        case urgentDefect = 1
        case slice = 2
        case feature = 3
        case standardsViolation = 4
        case chore = 5
        case coverageGap = 6
        case refactor = 7

        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// The complexity tier (SPEC.md, Complexity tiers). An item the command gives no tier reads
    /// `untiered`; S-48 treats it as tier 2.
    public enum Tier: Equatable, Sendable, CustomStringConvertible {
        case untiered
        case tier(Int)

        public static let allowed = 1...3

        public var description: String {
            switch self {
            case .untiered: "untiered"
            case .tier(let tier): "tier \(tier)"
            }
        }
    }

    /// Optional size class declared by the work source (D-07).
    public enum Size: String, Codable, Sendable {
        case small, medium, large
    }

    /// SPEC.md's exceptions to the order: a broken master and changes to the gate or landing tools
    /// go first; timing work goes last and runs alone.
    public enum Placement: String, Codable, Sendable {
        case first
        case lastAlone
    }

    public var id: String
    public var title: String
    /// The repository the item lands in, as the command names it (for example `owner/name`).
    public var repository: String
    public var itemClass: ItemClass
    /// The slice version the item belongs to, for example `v1.0.0`.
    public var version: String
    public var lane: String
    public var tier: Tier
    public var size: Size?
    /// Items this one waits on; while any is open it is not eligible.
    public var waitsOnItems: [String]
    /// Decisions (`D-NN`) this one waits on.
    public var waitsOnDecisions: [String]
    /// Paths the item may change, for the collision test of S-46.
    public var ownedPaths: [String]
    /// Where and how the item lands, as the command names it (for example `origin/master`).
    public var landing: String
    public var placement: Placement?
    /// The item's brief, as a path or anchor the worker opens. At least one of `brief` and `skill` is set.
    public var brief: String?
    /// The skill the worker runs, for example `do-slice`.
    public var skill: String?

    public init(
        id: String, title: String, repository: String, itemClass: ItemClass, version: String, lane: String,
        tier: Tier = .untiered, size: Size? = nil, waitsOnItems: [String] = [], waitsOnDecisions: [String] = [],
        ownedPaths: [String] = [], landing: String, placement: Placement? = nil, brief: String? = nil,
        skill: String? = nil
    ) {
        self.id = id
        self.title = title
        self.repository = repository
        self.itemClass = itemClass
        self.version = version
        self.lane = lane
        self.tier = tier
        self.size = size
        self.waitsOnItems = waitsOnItems
        self.waitsOnDecisions = waitsOnDecisions
        self.ownedPaths = ownedPaths
        self.landing = landing
        self.placement = placement
        self.brief = brief
        self.skill = skill
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, repository, version, lane, tier, waitsOnItems, waitsOnDecisions, ownedPaths, landing
        case placement, brief, skill, size
        case itemClass = "class"
    }

    /// Reads one row. Unknown fields are ignored; a missing or malformed required field throws,
    /// naming the field, so the reader can refuse this row and keep the others.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        guard !id.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "is empty")
        }
        title = try container.decode(String.self, forKey: .title)
        repository = try container.decode(String.self, forKey: .repository)
        let rank = try container.decode(Int.self, forKey: .itemClass)
        guard let itemClass = ItemClass(rawValue: rank) else {
            throw DecodingError.dataCorruptedError(
                forKey: .itemClass, in: container, debugDescription: "is \(rank), not a rank from 0 to 7")
        }
        self.itemClass = itemClass
        version = try container.decode(String.self, forKey: .version)
        lane = try container.decode(String.self, forKey: .lane)
        if let tier = try container.decodeIfPresent(Int.self, forKey: .tier) {
            guard Tier.allowed.contains(tier) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .tier, in: container, debugDescription: "is \(tier), not a tier from 1 to 3")
            }
            self.tier = .tier(tier)
        } else {
            tier = .untiered
        }
        size = try container.decodeIfPresent(Size.self, forKey: .size)
        waitsOnItems = try container.decodeIfPresent([String].self, forKey: .waitsOnItems) ?? []
        waitsOnDecisions = try container.decodeIfPresent([String].self, forKey: .waitsOnDecisions) ?? []
        ownedPaths = try container.decodeIfPresent([String].self, forKey: .ownedPaths) ?? []
        landing = try container.decode(String.self, forKey: .landing)
        placement = try container.decodeIfPresent(Placement.self, forKey: .placement)
        brief = try container.decodeIfPresent(String.self, forKey: .brief)
        skill = try container.decodeIfPresent(String.self, forKey: .skill)
        guard brief != nil || skill != nil else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: container.codingPath, debugDescription: "needs a brief or a skill"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(repository, forKey: .repository)
        try container.encode(itemClass, forKey: .itemClass)
        try container.encode(version, forKey: .version)
        try container.encode(lane, forKey: .lane)
        if case .tier(let tier) = tier { try container.encode(tier, forKey: .tier) }
        try container.encodeIfPresent(size, forKey: .size)
        try container.encode(waitsOnItems, forKey: .waitsOnItems)
        try container.encode(waitsOnDecisions, forKey: .waitsOnDecisions)
        try container.encode(ownedPaths, forKey: .ownedPaths)
        try container.encode(landing, forKey: .landing)
        try container.encodeIfPresent(placement, forKey: .placement)
        try container.encodeIfPresent(brief, forKey: .brief)
        try container.encodeIfPresent(skill, forKey: .skill)
    }

    /// Where the item sits in rank order: `first` rows, then by class, then `lastAlone` rows.
    var rankKey: (Int, Int) {
        let group = switch placement {
        case .first: 0
        case nil: 1
        case .lastAlone: 2
        }
        return (group, itemClass.rawValue)
    }

    /// `items` in rank order. The sort is stable, so a command that already ranks its rows (the
    /// reference setup's does, dependencies included) keeps its order within each class.
    public static func ranked(_ items: [QueueItem]) -> [QueueItem] {
        items.enumerated()
            .sorted { lhs, rhs in
                lhs.element.rankKey != rhs.element.rankKey ? lhs.element.rankKey < rhs.element.rankKey : lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

/// A decision (`D-NN`) awaiting a ruling, as the decisions command prints it.
public struct OwedDecision: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var repository: String
    /// The items that cite this decision, in the command's order.
    public var citedBy: [String]

    public init(id: String, title: String, repository: String, citedBy: [String] = []) {
        self.id = id
        self.title = title
        self.repository = repository
        self.citedBy = citedBy
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, repository, citedBy
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        guard !id.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "is empty")
        }
        title = try container.decode(String.self, forKey: .title)
        repository = try container.decode(String.self, forKey: .repository)
        citedBy = try container.decodeIfPresent([String].self, forKey: .citedBy) ?? []
    }
}

/// A row a command printed that Croisquessein could not use, with why. The other rows are kept.
public struct Refusal: Error, Codable, Equatable, Sendable, CustomStringConvertible {
    /// The row's position in the command's list, from 0.
    public var index: Int
    /// The row's id, when it had a readable one.
    public var id: String?
    public var reason: String

    public init(index: Int, id: String?, reason: String) {
        self.index = index
        self.id = id
        self.reason = reason
    }

    public var description: String {
        "row \(index)\(id.map { " (\($0))" } ?? ""): \(reason)"
    }
}
