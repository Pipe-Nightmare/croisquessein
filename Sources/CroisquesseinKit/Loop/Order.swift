import Foundation

/// The ranked order (SPEC.md, Order): which queue row a worker takes next, and why every other row
/// is not eligible. The queue arrives sorted by placement, then class (`QueueItem.ranked`); this
/// decides eligibility on top of it. Croisquessein reads the queue's placement flags, waits and current
/// version as the work-source command prints them and never infers them (D-17 in DECISIONS.md).
public enum Order {
    /// The order over `items`, given the slice version the command names as current. `parked`
    /// holds each parked item's reason, by id (S-23): a parked item is never eligible again until
    /// a human acts.
    public static func decide(
        _ items: [QueueItem], currentVersion: String?, parked: [String: String] = [:]
    ) -> OrderDecision {
        let ranked = QueueItem.ranked(items)
        var eligible: [QueueItem] = []
        var skipped: [OrderSkip] = []
        for item in ranked {
            let reasons = parked[item.id].map { [SkipReason(.parked, [$0])] }
                ?? skipReasons(item, currentVersion: currentVersion)
            if reasons.isEmpty {
                eligible.append(item)
            } else {
                skipped.append(OrderSkip(id: item.id, reasons: reasons))
            }
        }
        let newCutOwed = currentVersion.flatMap { current in
            ranked.contains { $0.itemClass == .slice && $0.version == current } ? nil : current
        }
        return OrderDecision(
            next: eligible.first.map { NextItem(id: $0.id, runsAlone: $0.placement == .lastAlone) },
            eligible: eligible.map(\.id), skipped: skipped, newCutOwed: newCutOwed)
    }

    /// A milestone may advance the first filed row in the otherwise eligible order. An
    /// explicit first placement keeps its priority and timing work keeps its last-alone placement.
    static func improvementDeparture(
        in eligible: [QueueItem], filed: [FiledImprovement], recent: ArraySlice<RunItem>, at: Date
    ) -> OrderDeparture? {
        guard let next = eligible.first, next.placement != .first else { return nil }
        guard !recent.contains(where: { item in
            filed.contains { $0.matches(id: item.item, repository: item.repository) }
        }) else { return nil }
        guard let improvement = eligible.first(where: { row in
            row.placement == nil && filed.contains { $0.matches(id: row.id, repository: row.repository) }
        }), improvement.id != next.id else { return nil }
        return OrderDeparture(chosen: improvement.id, orderNext: next.id, reason: "improvement turn", at: at)
    }

    /// Why `item` may not go to a worker now; empty when it may.
    static func skipReasons(_ item: QueueItem, currentVersion: String?) -> [SkipReason] {
        // A decision owed goes to the gate (S-44), whatever else the row says.
        if item.itemClass == .decisionOwed { return [SkipReason(.decisionOwed)] }
        var reasons: [SkipReason] = []
        if !item.waitsOnItems.isEmpty { reasons.append(SkipReason(.waitsOnItems, item.waitsOnItems)) }
        if !item.waitsOnDecisions.isEmpty { reasons.append(SkipReason(.waitsOnDecisions, item.waitsOnDecisions)) }
        if item.itemClass == .slice {
            if let currentVersion {
                if item.version != currentVersion {
                    reasons.append(SkipReason(.otherVersion, [item.version, currentVersion]))
                }
            } else {
                reasons.append(SkipReason(.noCurrentVersion))
            }
        }
        return reasons
    }
}

/// The order's answer for one reading of the queue.
public struct OrderDecision: Codable, Equatable, Sendable {
    /// The row a worker takes next, or nil when no row is eligible.
    public var next: NextItem?
    /// Every eligible row's id, in order; `next` is the first.
    public var eligible: [String]
    /// Every row that is not eligible, in rank order, each with its reasons.
    public var skipped: [OrderSkip]
    /// The current slice version when the queue holds none of its slices: the version has emptied,
    /// so a new cut is owed. Croisquessein never starts the next version's slices itself.
    public var newCutOwed: String?

    public init(next: NextItem? = nil, eligible: [String] = [], skipped: [OrderSkip] = [], newCutOwed: String? = nil) {
        self.next = next
        self.eligible = eligible
        self.skipped = skipped
        self.newCutOwed = newCutOwed
    }

    /// Why `id` was skipped, or nil when it is eligible or not in the queue.
    public func skip(_ id: String) -> OrderSkip? {
        skipped.first { $0.id == id }
    }

    /// The order narrowed to `scope` (S-140): only the rows of `items` it contains stay eligible
    /// or skipped, in the same order, and `next` is the first of them. Nil leaves the order whole;
    /// a row `items` does not hold is outside any scope. Version cuts are the whole queue's.
    public func within(_ scope: RunScope?, items: [QueueItem]) -> OrderDecision {
        guard let scope else { return self }
        var rows: [String: QueueItem] = [:]
        for item in items where rows[item.id] == nil { rows[item.id] = item }
        let inside = { (id: String) in rows[id].map(scope.contains) ?? false }
        var narrowed = self
        narrowed.eligible = eligible.filter(inside)
        narrowed.skipped = skipped.filter { inside($0.id) }
        narrowed.next = narrowed.eligible.first.map { id in
            NextItem(id: id, runsAlone: rows[id]?.placement == .lastAlone)
        }
        return narrowed
    }

    private enum CodingKeys: String, CodingKey {
        case next, eligible, skipped, newCutOwed
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        next = try container.decodeIfPresent(NextItem.self, forKey: .next)
        eligible = try container.decodeIfPresent([String].self, forKey: .eligible) ?? []
        skipped = try container.decodeIfPresent([OrderSkip].self, forKey: .skipped) ?? []
        newCutOwed = try container.decodeIfPresent(String.self, forKey: .newCutOwed)
    }
}

/// The next row, and whether it runs alone (timing work, `placement: lastAlone`).
public struct NextItem: Codable, Equatable, Sendable {
    public var id: String
    /// True for timing work: no other worker runs beside it.
    public var runsAlone: Bool

    public init(id: String, runsAlone: Bool = false) {
        self.id = id
        self.runsAlone = runsAlone
    }
}

/// A row the order passed over, with every reason it is not eligible.
public struct OrderSkip: Codable, Equatable, Sendable, CustomStringConvertible {
    public var id: String
    public var reasons: [SkipReason]

    public init(id: String, reasons: [SkipReason]) {
        self.id = id
        self.reasons = reasons
    }

    /// One line, for example `S-14: waits on S-13; waits on decision D-90`.
    public var description: String {
        "\(id): " + reasons.map(\.description).joined(separator: "; ")
    }
}

/// One reason a row is not eligible.
public struct SkipReason: Codable, Equatable, Sendable, CustomStringConvertible {
    public enum Kind: String, Codable, Sendable {
        /// Rank 0: it goes to the gate, never to a worker.
        case decisionOwed
        /// It waits on the items in `names`.
        case waitsOnItems
        /// It waits on the decisions in `names`.
        case waitsOnDecisions
        /// A slice of another version: `names` is its version, then the current one.
        case otherVersion
        /// A slice, and the queue names no current version, so no slice can be placed.
        case noCurrentVersion
        /// Parked until a human acts (S-23): `names` holds the reason, such as the runaway rule.
        case parked
    }
    public var kind: Kind
    /// The items, decisions or versions the reason names.
    public var names: [String]

    public init(_ kind: Kind, _ names: [String] = []) {
        self.kind = kind
        self.names = names
    }

    public var description: String {
        switch kind {
        case .decisionOwed: "a decision owed goes to the gate, never to a worker"
        case .waitsOnItems: "waits on \(names.joined(separator: ", "))"
        case .waitsOnDecisions:
            "waits on \(names.count == 1 ? "decision" : "decisions") \(names.joined(separator: ", "))"
        case .otherVersion:
            "a slice of \(names.first ?? "another version"), not of the current version \(names.dropFirst().first ?? "")"
        case .noCurrentVersion: "a slice, and the queue names no current version"
        case .parked: "parked: \(names.first ?? "until a human acts")"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case kind, names, text
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(Kind.self, forKey: .kind)
        names = try container.decodeIfPresent([String].self, forKey: .names) ?? []
    }

    /// The export carries the reason's text beside its kind, so a person reads it as it is.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(names, forKey: .names)
        try container.encode(description, forKey: .text)
    }
}

/// A dispatch that departs from the order, with its logged reason (SPEC.md: departing from the
/// order needs one). A hand dispatch (S-34) gives `OrderDeparture.byHand`.
public struct OrderDeparture: Codable, Equatable, Sendable, CustomStringConvertible {
    /// The reason a hand dispatch gives.
    public static let byHand = "chosen by hand"
    /// The row that was dispatched.
    public var chosen: String
    /// The row the order would have given, or nil when none was eligible.
    public var orderNext: String?
    public var reason: String
    /// The reasons the order had skipped the chosen row, which the dispatch overrides.
    public var overrides: [SkipReason]
    public var at: Date

    public init(chosen: String, orderNext: String?, reason: String, overrides: [SkipReason] = [], at: Date) {
        self.chosen = chosen
        self.orderNext = orderNext
        self.reason = reason
        self.overrides = overrides
        self.at = at
    }

    /// One line for the log, for example `S-15 ahead of I-03: chosen by hand (overrides: waits on S-14)`.
    public var description: String {
        let place = orderNext.map { "\(chosen) ahead of \($0)" } ?? "\(chosen) with nothing eligible"
        let overridden = overrides.isEmpty ? "" : " (overrides: \(overrides.map(\.description).joined(separator: "; ")))"
        return "\(place): \(reason)\(overridden)"
    }

    private enum CodingKeys: String, CodingKey {
        case chosen, orderNext, reason, overrides, at
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        chosen = try container.decode(String.self, forKey: .chosen)
        orderNext = try container.decodeIfPresent(String.self, forKey: .orderNext)
        reason = try container.decode(String.self, forKey: .reason)
        overrides = try container.decodeIfPresent([SkipReason].self, forKey: .overrides) ?? []
        at = try ISO8601Text.date(try container.decode(String.self, forKey: .at), key: CodingKeys.at, in: container)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(chosen, forKey: .chosen)
        try container.encodeIfPresent(orderNext, forKey: .orderNext)
        try container.encode(reason, forKey: .reason)
        try container.encode(overrides, forKey: .overrides)
        try container.encode(ISO8601Text.text(at), forKey: .at)
    }
}

/// Why a dispatch was refused outright.
public enum DispatchRefusal: Error, Equatable, Sendable, CustomStringConvertible {
    /// The queue has no row with this id.
    case notInQueue(String)
    /// The row is a decision owed: it goes to the gate, never to a worker.
    case decisionOwed(String)

    public var description: String {
        switch self {
        case .notInQueue(let id): "\(id) is not in the queue"
        case .decisionOwed(let id): "\(id) is a decision owed; it goes to the gate, never to a worker"
        }
    }
}

extension OrderDecision {
    /// Checks a dispatch of `id` against the order. The order's own next row needs no reason and
    /// gives nil; any other row gives the departure to log, naming the skip reasons it overrides.
    /// A decision owed, or an id the queue does not hold, is refused.
    public func departure(
        dispatching id: String, in items: [QueueItem], reason: String, at: Date
    ) throws(DispatchRefusal) -> OrderDeparture? {
        guard let item = items.first(where: { $0.id == id }) else { throw .notInQueue(id) }
        guard item.itemClass != .decisionOwed else { throw .decisionOwed(id) }
        guard next?.id != id else { return nil }
        return OrderDeparture(chosen: id, orderNext: next?.id, reason: reason, overrides: skip(id)?.reasons ?? [], at: at)
    }
}
