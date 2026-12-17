import Foundation

/// How far an unattended run goes (SPEC.md, Outcomes → Stop conditions: "the agreed bound, count or
/// wall clock"). It is checked only at an item boundary, so an item that has started always runs to
/// its end; the run stops at the first boundary the bound has been reached by.
public enum RunBound: Codable, Equatable, Sendable, CustomStringConvertible {
    /// Take at most this many items. An item counts once it has started on an account.
    case items(Int)
    /// Start no item at or after this time.
    case until(Date)

    /// Why the bound stops the run at a boundary after `taken` items at `now`, or nil while it does not.
    public func reached(taken: Int, at now: Date) -> String? {
        switch self {
        case .items(let count):
            taken >= count ? "the bound is reached: \(taken) of \(count) \(count == 1 ? "item" : "items") taken" : nil
        case .until(let deadline):
            now >= deadline
                ? "the bound is reached: \(ISO8601Text.text(now)) is past \(ISO8601Text.text(deadline)) after \(taken) "
                    + (taken == 1 ? "item" : "items")
                : nil
        }
    }

    /// `2 items` or `until 2026-12-10T20:00:00Z`.
    public var description: String {
        switch self {
        case .items(let count): "\(count) \(count == 1 ? "item" : "items")"
        case .until(let deadline): "until \(ISO8601Text.text(deadline))"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case items, until
    }

    /// `{"items": 2}` or `{"until": "2026-12-10T20:00:00Z"}`: exactly one of the two.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let count = try container.decodeIfPresent(Int.self, forKey: .items)
        let deadline = try container.decodeIfPresent(Date.self, forKey: .until)
        switch (count, deadline) {
        case (let count?, nil): self = .items(count)
        case (nil, let deadline?): self = .until(deadline)
        default:
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "a run bound sets exactly one of items and until"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .items(let count): try container.encode(count, forKey: .items)
        case .until(let deadline): try container.encode(deadline, forKey: .until)
        }
    }
}

/// What a run may take (S-140): one project, and within it at most one version (or its work with no
/// version), one lane (or its work with no lane) and one work type. The run checks every claim
/// against it at every boundary, so a selection that empties stops the run; it never widens to
/// other work. The review and the run share `contains`, so what a review lists is what a run takes.
public struct RunScope: Codable, Equatable, Hashable, Sendable, CustomStringConvertible {
    /// The project: the rows' repository.
    public var repository: String
    /// A version as the source names it, "" for the project's work with no version, nil for any.
    public var version: String?
    /// A lane as the source names it, "" for the project's work with no lane, nil for any.
    public var lane: String?
    /// One work type (a row's class), nil for any.
    public var workType: QueueItem.ItemClass?
    /// A worker limit for this run, applied when it is stricter than the run's own; nil for none.
    public var workerLimit: Int?

    public init(
        repository: String, version: String? = nil, lane: String? = nil, workType: QueueItem.ItemClass? = nil,
        workerLimit: Int? = nil
    ) {
        self.repository = repository
        self.version = version.map(Self.group)
        self.lane = lane.map(Self.group)
        self.workType = workType
        self.workerLimit = workerLimit
    }

    /// Why a row is outside the selection: the first part it differs in, with the row's own value.
    public enum Exclusion: Codable, Equatable, Hashable, Sendable {
        case project(String)
        /// The row's version group; "" for none.
        case version(String)
        /// The row's lane group; "" for none.
        case lane(String)
        case workType(QueueItem.ItemClass)
    }

    /// The group a version or lane name belongs to: the name as given, or "" for a blank or `-`.
    public static func group(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespaces)
        return name == "-" ? "" : name
    }

    /// Why `item` is outside the selection, or nil when it is inside.
    public func exclusion(_ item: QueueItem) -> Exclusion? {
        if item.repository != repository { return .project(item.repository) }
        if let version, Self.group(item.version) != version { return .version(Self.group(item.version)) }
        if let lane, Self.group(item.lane) != lane { return .lane(Self.group(item.lane)) }
        if let workType, item.itemClass != workType { return .workType(item.itemClass) }
        return nil
    }

    /// Whether the run may take `item`: the one predicate the review and every claim use.
    public func contains(_ item: QueueItem) -> Bool { exclusion(item) == nil }

    /// Whether anything narrows the project.
    public var narrows: Bool { version != nil || lane != nil || workType != nil }

    /// The run's worker limit under this selection: the stricter of the two.
    public func workerLimit(within limit: Int) -> Int {
        min(limit, workerLimit ?? limit)
    }

    /// Why a run may not start with this selection, or nil when it may.
    public var problem: String? {
        if repository.trimmingCharacters(in: .whitespaces).isEmpty { return "a selected run names its project" }
        if let workerLimit, workerLimit < 1 { return "a selected run allows at least 1 worker" }
        return nil
    }

    /// `example/alpha, lane WORKSPACE`, for the run's ledger and stop reason.
    public var description: String {
        var parts = [repository]
        if let version { parts.append(version.isEmpty ? "no version" : "version \(version)") }
        if let lane { parts.append(lane.isEmpty ? "no lane" : "lane \(lane)") }
        if let workType { parts.append("class \(workType.rawValue)") }
        if let workerLimit { parts.append("at most \(workerLimit) \(workerLimit == 1 ? "worker" : "workers")") }
        return parts.joined(separator: ", ")
    }
}

/// A selected run's review (S-140), read from the queue the window shows before anything starts:
/// the selection, the rows it includes in dispatch order (those a run could take now, then those
/// held back, each with its reasons), the rows it leaves out and why, the ready work outside it
/// that the run leaves alone, and the worker limit it runs under. It holds no claim.
public struct RunReview: Equatable, Sendable {
    /// Why an included row cannot be taken now, beyond the order's own reasons.
    public enum Unavailable: String, Equatable, Sendable {
        /// A worker holds it.
        case running
        /// Parked until a human acts.
        case parked
        /// It already has an outcome the run does not retry.
        case settled
    }

    /// One included row.
    public struct Row: Equatable, Sendable, Identifiable {
        public let id: String
        public let number: String
        public let title: String
        public let repository: String
        /// The order's reasons it is not eligible, if any.
        public let skipped: [SkipReason]
        public let unavailable: Unavailable?

        /// Whether a run could take it now.
        public var available: Bool { skipped.isEmpty && unavailable == nil }
    }

    /// One row left out, with the part of the selection it differs in.
    public struct Excluded: Equatable, Sendable, Identifiable {
        public let id: String
        public let number: String
        public let repository: String
        public let exclusion: RunScope.Exclusion
    }

    public let scope: RunScope
    /// The included rows a run could take now, in the order it would take them.
    public let candidates: [Row]
    /// The included rows held back, in rank order, each with its reasons.
    public let held: [Row]
    /// The rows outside the selection, in rank order.
    public let excluded: [Excluded]
    /// Rows outside the selection that are ready now: the run leaves them alone.
    public let readyOutside: Int
    /// The run's own worker limit, before the selection's.
    public let poolLimit: Int

    /// The worker limit the run would keep: the stricter of the run's and the selection's.
    public var workerLimit: Int { scope.workerLimit(within: poolLimit) }
    /// Every row the selection includes.
    public var included: Int { candidates.count + held.count }
    /// The row a run would take first.
    public var first: Row? { candidates.first }

    /// Reviews `scope` over `queue` with the order the run uses, narrowed by the same predicate.
    /// `unavailable` names rows the window already shows as running, parked or settled.
    public init(queue: QueueState, scope: RunScope, poolLimit: Int, unavailable: [String: Unavailable] = [:]) {
        let full = queue.order ?? Order.decide(queue.items, currentVersion: queue.currentVersion)
        let order = full.within(scope, items: queue.items)
        let ranked = QueueItem.ranked(queue.items)
        func row(_ item: QueueItem) -> Row {
            Row(id: item.id, number: item.shownID, title: item.title, repository: item.repository,
                skipped: order.skip(item.id)?.reasons ?? [], unavailable: unavailable[item.id])
        }
        let eligible = Set(order.eligible)
        var byID: [String: QueueItem] = [:]
        for item in queue.items where byID[item.id] == nil { byID[item.id] = item }
        candidates = order.eligible.compactMap { byID[$0] }.filter { unavailable[$0.id] == nil }.map(row)
        let taken = Set(candidates.map(\.id))
        held = ranked.filter { scope.contains($0) && !taken.contains($0.id) }.map(row)
        excluded = ranked.compactMap { item in
            scope.exclusion(item).map {
                Excluded(id: item.id, number: item.shownID, repository: item.repository, exclusion: $0)
            }
        }
        readyOutside = full.eligible.filter { id in
            !eligible.contains(id) && unavailable[id] == nil && byID[id].map { !scope.contains($0) } == true
        }.count
        self.scope = scope
        self.poolLimit = poolLimit
    }
}
