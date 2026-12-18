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

    public enum WorkerTier: String, Codable, Sendable {
        case fast, `default`
    }

    public enum TierSource: String, Codable, Sendable {
        case explicit, classDefault, unknown
    }

    public enum ComplexityHint: String, Codable, Sendable {
        case low, standard
    }

    public enum RoutingWarning: String, Codable, Sendable {
        case invalidWorkerTier, unknownTierSource, invalidComplexityHint, invalidSourceRevision
        case conflictingHints
    }

    /// The producer's advice, independent of numeric eligibility. Never a model authorization.
    public private(set) var workerTier: WorkerTier?
    public private(set) var tierSource: TierSource?
    public private(set) var complexityHint: ComplexityHint?
    public private(set) var sourceRevision: String?
    public private(set) var routingWarnings: [RoutingWarning] = []

    public var suggestedWorkerTier: WorkerTier? {
        routingWarnings.isEmpty ? workerTier : .default
    }

    /// The item's full brief as the source supplied it (S-133), bound to the row's `sourceRevision`.
    /// Optional in format 1: a producer that sends none, or only a brief locator, supplies no prose.
    public struct Detail: Codable, Equatable, Sendable {
        /// The source commit the text was read at; it must equal the row's `sourceRevision`.
        public var revision: String
        /// The brief's prose, as written, or nil when the source has none for the item.
        public var brief: String?
        /// The completion criteria, in the source's order. Empty when it gives none.
        public var doneWhen: [String]
        /// Where the item's record lives (a URL or a repository path), or nil.
        public var source: String?

        public init(revision: String, brief: String? = nil, doneWhen: [String] = [], source: String? = nil) {
            self.revision = revision
            self.brief = brief
            self.doneWhen = doneWhen
            self.source = source
        }

        /// True when the source answered for the item and gave neither prose nor criteria.
        public var isEmpty: Bool { brief == nil && doneWhen.isEmpty }

        private enum CodingKeys: String, CodingKey {
            case revision, brief, doneWhen, source
        }

        /// Strict: a field of the wrong type, a blank criterion or a revision that is not a full
        /// commit ID throws, so the reader drops the whole detail rather than show part of it.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            revision = try container.decode(String.self, forKey: .revision)
            guard QueueItem.isRevision(revision) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .revision, in: container, debugDescription: "is not a full commit ID")
            }
            func text(_ key: CodingKeys) throws -> String? {
                let value = try container.decodeIfPresent(String.self, forKey: key)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return value?.isEmpty == false ? value : nil
            }
            brief = try text(.brief)
            source = try text(.source)
            doneWhen = try (container.decodeIfPresent([String].self, forKey: .doneWhen) ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard !doneWhen.contains(where: \.isEmpty) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .doneWhen, in: container, debugDescription: "holds a blank criterion")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(revision, forKey: .revision)
            try container.encodeIfPresent(brief, forKey: .brief)
            if !doneWhen.isEmpty { try container.encode(doneWhen, forKey: .doneWhen) }
            try container.encodeIfPresent(source, forKey: .source)
        }
    }

    /// Why a row's `detail` was not used (S-133). The row itself is kept; no text is shown in its place.
    public enum DetailWarning: String, Codable, Sendable {
        /// Not an object, a field of the wrong type, a blank criterion or no full revision.
        case malformedDetail
        /// Read at a revision other than the row's `sourceRevision`, or the row names none.
        case mismatchedDetail
    }

    /// The source's full brief for the row, when it supplied one at the row's revision.
    public private(set) var detail: Detail?
    /// Why a supplied detail was dropped, or nil when none was supplied or it was used.
    public private(set) var detailWarning: DetailWarning?

    /// A full commit ID: 40 or 64 hexadecimal digits.
    static func isRevision(_ text: String) -> Bool {
        [40, 64].contains(text.utf8.count) && text.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// What the project lets the person at the Mac do with the item's built result (S-146): accept
    /// it, so the next worker lands its branch, or return it for another attempt. Optional in format 1.
    public enum Disposition: String, Codable, Sendable, CaseIterable {
        case accept
        case `return`
    }

    /// Why a row's `acceptance` was not used whole (S-146). The row itself is kept.
    public enum AcceptanceWarning: String, Codable, Sendable {
        /// Not a list of words: nothing is allowed, as when the source sends none.
        case malformedAcceptance
        /// A word other than `accept` or `return`: it is left out and the others are kept.
        case unknownDisposition
    }

    /// The dispositions the project's policy allows for the item's built result, in the source's
    /// order (S-146). Empty when the source names none: the result stays with the repository owner.
    public private(set) var acceptance: [Disposition] = []
    /// Why a supplied `acceptance` was not used whole, or nil.
    public private(set) var acceptanceWarning: AcceptanceWarning?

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

    /// The queue key: unique in the list, and the one dispatch, dependencies and history use.
    public var id: String
    /// The number the project itself gives the row (`B-26`), shown in its place when set (S-131).
    /// Two projects can both have a `B-26`; their queue keys still differ. Display only.
    public var displayID: String?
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
        skill: String? = nil, displayID: String? = nil, sourceRevision: String? = nil, detail: Detail? = nil,
        acceptance: [Disposition] = []
    ) {
        self.id = id
        self.displayID = displayID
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
        self.sourceRevision = sourceRevision.flatMap { Self.isRevision($0) ? $0 : nil }
        self.acceptance = acceptance.reduce(into: []) { kept, word in if !kept.contains(word) { kept.append(word) } }
        if let detail {
            if detail.revision == self.sourceRevision { self.detail = detail } else { detailWarning = .mismatchedDetail }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, repository, version, lane, tier, waitsOnItems, waitsOnDecisions, ownedPaths, landing
        case placement, brief, skill, size, displayID
        case workerTier, tierSource, complexityHint, sourceRevision, routingWarnings
        case detail, detailWarning
        case acceptance, acceptanceWarning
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
        // Optional and display only: a blank or malformed number is ignored and the row shows its key.
        let display = (try? container.decodeIfPresent(String.self, forKey: .displayID))?
            .trimmingCharacters(in: .whitespaces)
        displayID = display?.isEmpty == false ? display : nil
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
        // Keep diagnostics through replay without echoing arbitrary malformed input.
        var warnings = (try? container.decode([RoutingWarning].self, forKey: .routingWarnings)) ?? []
        func advice<T>(_ key: CodingKeys, _ warning: RoutingWarning, parse: (String) -> T?) -> T? {
            guard container.contains(key), (try? container.decodeNil(forKey: key)) != true else { return nil }
            if let text = try? container.decode(String.self, forKey: key) {
                if text == "-" { return nil }
                if let value = parse(text) { return value }
            }
            if !warnings.contains(warning) { warnings.append(warning) }
            return nil
        }

        workerTier = advice(.workerTier, .invalidWorkerTier, parse: WorkerTier.init(rawValue:))
        tierSource = advice(.tierSource, .unknownTierSource) { text in
            if text == "class-default" { return .classDefault }
            return text == "unknown" ? nil : TierSource(rawValue: text)
        }
        if warnings.contains(.unknownTierSource) { tierSource = .unknown }
        complexityHint = advice(.complexityHint, .invalidComplexityHint, parse: ComplexityHint.init(rawValue:))
        sourceRevision = advice(.sourceRevision, .invalidSourceRevision) { Self.isRevision($0) ? $0 : nil }
        if let workerTier, let complexityHint, (workerTier == .fast) != (complexityHint == .low),
           !warnings.contains(.conflictingHints) {
            warnings.append(.conflictingHints)
        }
        routingWarnings = warnings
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
        // Optional and never fatal to the row (S-133): absent or null supplies nothing; anything
        // unusable is dropped whole, with why, and no text is made up in its place. A replayed
        // snapshot keeps the reason.
        detailWarning = try? container.decodeIfPresent(DetailWarning.self, forKey: .detailWarning)
        if container.contains(.detail), (try? container.decodeNil(forKey: .detail)) != true {
            if let detail = try? container.decode(Detail.self, forKey: .detail) {
                if detail.revision == sourceRevision {
                    self.detail = detail
                    detailWarning = nil
                } else {
                    detailWarning = .mismatchedDetail
                }
            } else {
                detailWarning = .malformedDetail
            }
        }
        // Optional and never fatal to the row (S-146): absent or null allows nothing; a value that is
        // not a list of words allows nothing either, and an unknown word is left out, each with why.
        acceptanceWarning = try? container.decodeIfPresent(AcceptanceWarning.self, forKey: .acceptanceWarning)
        if container.contains(.acceptance), (try? container.decodeNil(forKey: .acceptance)) != true {
            if let words = try? container.decode([String].self, forKey: .acceptance) {
                for word in words {
                    guard let disposition = Disposition(rawValue: word) else {
                        acceptanceWarning = .unknownDisposition
                        continue
                    }
                    if !acceptance.contains(disposition) { acceptance.append(disposition) }
                }
            } else {
                acceptanceWarning = .malformedAcceptance
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(displayID, forKey: .displayID)
        try container.encode(title, forKey: .title)
        try container.encode(repository, forKey: .repository)
        try container.encode(itemClass, forKey: .itemClass)
        try container.encode(version, forKey: .version)
        try container.encode(lane, forKey: .lane)
        if case .tier(let tier) = tier { try container.encode(tier, forKey: .tier) }
        try container.encodeIfPresent(workerTier, forKey: .workerTier)
        try container.encodeIfPresent(tierSource, forKey: .tierSource)
        try container.encodeIfPresent(complexityHint, forKey: .complexityHint)
        try container.encodeIfPresent(sourceRevision, forKey: .sourceRevision)
        if !routingWarnings.isEmpty { try container.encode(routingWarnings, forKey: .routingWarnings) }
        try container.encodeIfPresent(size, forKey: .size)
        try container.encode(waitsOnItems, forKey: .waitsOnItems)
        try container.encode(waitsOnDecisions, forKey: .waitsOnDecisions)
        try container.encode(ownedPaths, forKey: .ownedPaths)
        try container.encode(landing, forKey: .landing)
        try container.encodeIfPresent(placement, forKey: .placement)
        try container.encodeIfPresent(brief, forKey: .brief)
        try container.encodeIfPresent(skill, forKey: .skill)
        try container.encodeIfPresent(detail, forKey: .detail)
        try container.encodeIfPresent(detailWarning, forKey: .detailWarning)
        if !acceptance.isEmpty { try container.encode(acceptance, forKey: .acceptance) }
        try container.encodeIfPresent(acceptanceWarning, forKey: .acceptanceWarning)
    }

    /// What a row shows for its number: the project's own number when given, else the queue key.
    public var shownID: String { displayID ?? id }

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
///
/// Since S-143 a source may also describe the question: its `context`, the `options` in the
/// order it offers them, the one it `recommended` and the `rationale` for it. Every field is
/// optional; a source that sends none is a legacy question answered in free text alone.
public struct OwedDecision: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var repository: String
    /// The items that cite this decision, in the command's order.
    public var citedBy: [String]
    /// What the person needs to know before ruling (S-143), or nil for none.
    public var context: String?
    /// The answers the source offers, in its order (S-143). Empty for a free-text question.
    public var options: [Option]
    /// The id of the option the source recommends (S-143), or nil for no recommendation. It
    /// always names one of `options`.
    public var recommended: String?
    /// Why the source recommends that option (S-143). Nil without a recommendation.
    public var rationale: String?
    /// Why part of the question was not used (S-143), or nil when all of it was. The decision and
    /// everything else it sent are kept.
    public var questionWarning: QuestionWarning?

    /// One answer a source offers to a question (S-143).
    public struct Option: Codable, Equatable, Sendable, Identifiable {
        /// The option's id, unique within its question.
        public var id: String
        public var title: String
        /// What choosing it means, or nil for nothing more than its title.
        public var detail: String?

        public init(id: String, title: String, detail: String? = nil) {
            self.id = id
            self.title = title
            self.detail = detail
        }

        private enum CodingKeys: String, CodingKey { case id, title, detail }

        /// Strict: a blank id or title, or a field of the wrong type, throws, so the reader drops
        /// the whole list rather than offer part of it.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id).trimmingCharacters(in: .whitespacesAndNewlines)
            title = try container.decode(String.self, forKey: .title).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !title.isEmpty else {
                throw DecodingError.dataCorruptedError(
                    forKey: id.isEmpty ? .id : .title, in: container, debugDescription: "is blank")
            }
            detail = try container.decodeIfPresent(String.self, forKey: .detail).flatMap(OwedDecision.text)
        }
    }

    /// Why part of a question was dropped (S-143).
    public enum QuestionWarning: String, Codable, Sendable {
        /// `options` was not a list of options with distinct, non-blank ids and titles, so none is
        /// offered; any recommendation went with them.
        case malformedOptions
        /// `recommended` named no listed option, or was not text, so nothing is recommended.
        case unknownRecommendation
        /// `context` or `rationale` was not text, so it is not shown.
        case malformedText
    }

    public init(
        id: String, title: String, repository: String, citedBy: [String] = [], context: String? = nil,
        options: [Option] = [], recommended: String? = nil, rationale: String? = nil
    ) {
        self.id = id
        self.title = title
        self.repository = repository
        self.citedBy = citedBy
        self.context = context
        self.options = options
        self.recommended = recommended.flatMap { id in options.contains { $0.id == id } ? id : nil }
        self.rationale = self.recommended == nil ? nil : rationale
    }

    /// The options other than the recommended one, in the source's order: every option when
    /// nothing is recommended.
    public var alternatives: [Option] { options.filter { $0.id != recommended } }

    /// The recommended option, or nil.
    public var recommendation: Option? { options.first { $0.id == recommended } }

    /// The Inbox's id for this decision's request (S-142): one per repository and decision.
    public var inboxID: String { "decision:\(repository):\(id)" }

    private enum CodingKeys: String, CodingKey {
        case id, title, repository, citedBy, context, options, recommended, rationale, questionWarning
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

        // The question is optional and never fatal to the decision (S-143): absent or null supplies
        // nothing, anything unusable is dropped with why, and nothing is made up in its place. A
        // replayed snapshot keeps the reason.
        var warning = try? container.decodeIfPresent(QuestionWarning.self, forKey: .questionWarning)
        func present(_ key: CodingKeys) -> Bool {
            container.contains(key) && (try? container.decodeNil(forKey: key)) != true
        }
        func text(_ key: CodingKeys) -> String? {
            guard present(key) else { return nil }
            guard let value = try? container.decode(String.self, forKey: key) else {
                warning = warning ?? .malformedText
                return nil
            }
            return Self.text(value)
        }
        context = text(.context)
        options = []
        if present(.options) {
            if let listed = try? container.decode([Option].self, forKey: .options),
               Set(listed.map(\.id)).count == listed.count {
                options = listed
            } else {
                warning = .malformedOptions
            }
        }
        recommended = nil
        if present(.recommended) {
            if let named = try? container.decode(String.self, forKey: .recommended),
               let option = options.first(where: { $0.id == named.trimmingCharacters(in: .whitespacesAndNewlines) }) {
                recommended = option.id
            } else if warning != .malformedOptions {
                warning = .unknownRecommendation
            }
        }
        let reason = text(.rationale)
        rationale = recommended == nil ? nil : reason
        questionWarning = warning
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(repository, forKey: .repository)
        try container.encode(citedBy, forKey: .citedBy)
        try container.encodeIfPresent(context, forKey: .context)
        if !options.isEmpty { try container.encode(options, forKey: .options) }
        try container.encodeIfPresent(recommended, forKey: .recommended)
        try container.encodeIfPresent(rationale, forKey: .rationale)
        try container.encodeIfPresent(questionWarning, forKey: .questionWarning)
    }

    /// `value` trimmed, or nil when that leaves nothing.
    fileprivate static func text(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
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
