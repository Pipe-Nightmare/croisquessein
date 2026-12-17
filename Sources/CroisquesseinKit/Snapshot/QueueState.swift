import Foundation

/// The ranked queue and the owed decisions, as the work source last read them (S-31). Views read
/// only this; the board (S-32) shows a stale queue's age, never a silently old one.
public struct QueueState: Codable, Equatable, Sendable {
    /// The last good queue, in rank order.
    public var items: [QueueItem]
    /// Accepted rows with unsafe advice, in display order. Refusals remain separate.
    public var routingWarnings: [QueueItem] {
        items.filter { !$0.routingWarnings.isEmpty }
    }

    /// Rows the last good read could not use, with why.
    public var refusedItems: [Refusal]
    /// The work-source envelope’s optional `maintainerRows`, separate from work it can dispatch.
    public var maintainerRows: [GateRow]
    /// How the queue command last went.
    public var queueRead: CommandRead
    /// The last good list of owed decisions, in the command's order.
    public var decisions: [OwedDecision]
    public var refusedDecisions: [Refusal]
    public var decisionsRead: CommandRead
    /// The slice version the queue command names as current (S-40), or nil when it names none.
    public var currentVersion: String?
    /// The ranked order over the last good queue (S-40): the next item and why each other row is
    /// skipped. Nil until the queue has been read.
    public var order: OrderDecision?
    /// Every dispatch that departed from the order, oldest first, each with its reason (S-40).
    public var departures: [OrderDeparture]
    /// Each item a worker reported landed (S-41), and whether the remote has confirmed it (S-47).
    /// The board moves a card to its landed place only on a confirmed landing.
    public var landings: [ItemLanding]
    /// The lanes the queue command declares (S-135), in its order, or nil when it declares none.
    /// A declared lane may hold no work; a row's lane need not be declared.
    public var lanes: [DeclaredLane]?
    /// Lane entries the last good read could not use, with why (S-135).
    public var refusedLanes: [Refusal]
    /// The release records the queue command sends (S-136), in its order, or nil when it sends
    /// none. They carry the history the open queue cannot: landed and parked slices.
    public var releases: [ReleaseRecord]?
    /// Release entries the last good read could not use, with why (S-136).
    public var refusedReleases: [Refusal]

    public init(
        items: [QueueItem] = [], refusedItems: [Refusal] = [], queueRead: CommandRead = CommandRead(),
        decisions: [OwedDecision] = [], refusedDecisions: [Refusal] = [], decisionsRead: CommandRead = CommandRead(),
        currentVersion: String? = nil, order: OrderDecision? = nil, departures: [OrderDeparture] = [],
        landings: [ItemLanding] = [], maintainerRows: [GateRow] = [], lanes: [DeclaredLane]? = nil,
        refusedLanes: [Refusal] = [], releases: [ReleaseRecord]? = nil, refusedReleases: [Refusal] = []
    ) {
        self.items = items
        self.refusedItems = refusedItems
        self.queueRead = queueRead
        self.decisions = decisions
        self.refusedDecisions = refusedDecisions
        self.decisionsRead = decisionsRead
        self.currentVersion = currentVersion
        self.order = order
        self.departures = departures
        self.landings = landings
        self.maintainerRows = maintainerRows
        self.lanes = lanes
        self.refusedLanes = refusedLanes
        self.releases = releases
        self.refusedReleases = refusedReleases
    }

    /// The landing reported for `item`, or nil when none is.
    public func landing(_ item: String) -> ItemLanding? {
        landings.first { $0.item == item }
    }

    /// The row a worker takes next, or nil when none is eligible or the queue is unread.
    public var nextItem: QueueItem? {
        order?.next.flatMap { next in items.first { $0.id == next.id } }
    }

    private enum CodingKeys: String, CodingKey {
        case items, refusedItems, queueRead, decisions, refusedDecisions, decisionsRead
        case currentVersion, order, departures, landings, maintainerRows, lanes, refusedLanes
        case releases, refusedReleases
    }

    /// Every part is optional, so a hand-written state file names only what it shows.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([QueueItem].self, forKey: .items) ?? []
        refusedItems = try container.decodeIfPresent([Refusal].self, forKey: .refusedItems) ?? []
        queueRead = try container.decodeIfPresent(CommandRead.self, forKey: .queueRead) ?? CommandRead()
        decisions = try container.decodeIfPresent([OwedDecision].self, forKey: .decisions) ?? []
        refusedDecisions = try container.decodeIfPresent([Refusal].self, forKey: .refusedDecisions) ?? []
        decisionsRead = try container.decodeIfPresent(CommandRead.self, forKey: .decisionsRead) ?? CommandRead()
        currentVersion = try container.decodeIfPresent(String.self, forKey: .currentVersion)
        order = try container.decodeIfPresent(OrderDecision.self, forKey: .order)
        departures = try container.decodeIfPresent([OrderDeparture].self, forKey: .departures) ?? []
        landings = try container.decodeIfPresent([ItemLanding].self, forKey: .landings) ?? []
        maintainerRows = try container.decodeIfPresent([GateRow].self, forKey: .maintainerRows) ?? []
        lanes = try container.decodeIfPresent([DeclaredLane].self, forKey: .lanes)
        refusedLanes = try container.decodeIfPresent([Refusal].self, forKey: .refusedLanes) ?? []
        releases = try container.decodeIfPresent([ReleaseRecord].self, forKey: .releases)
        refusedReleases = try container.decodeIfPresent([Refusal].self, forKey: .refusedReleases) ?? []
    }
}

/// One release of one repository as the work source records it (S-136,
/// `docs/ADAPTERS.md#work-source`): its slices with their recorded state and the features they
/// build. The open queue only holds work still to do; this is what says what already landed and
/// what is parked, so a release with nothing ready still shows its progress.
public struct ReleaseRecord: Codable, Equatable, Sendable {
    /// Where the release stands in its repository's roadmap.
    public enum State: String, Codable, Sendable, CaseIterable {
        case current, upcoming, parked
    }

    /// Whether the source vouches that `slices` is the release's whole history.
    public enum History: String, Codable, Sendable {
        case complete, partial
    }

    public var repository: String
    /// The release's version, compared as text with each row's `version`.
    public var version: String
    /// Where the release stands, or nil when the source does not say.
    public var state: State?
    /// What the source claims for its slice list; absent reads as partial.
    public var history: History
    public var features: [FeatureRecord]
    /// Each slice once, in the source's order.
    public var slices: [SliceRecord]
    /// Slice and feature entries, or feature references, that could not be used. Any makes the
    /// history partial whatever the source claims.
    public var dropped: Int

    public init(
        repository: String, version: String, state: State? = nil, history: History = .partial,
        features: [FeatureRecord] = [], slices: [SliceRecord] = [], dropped: Int = 0
    ) {
        self.repository = repository
        self.version = version
        self.state = state
        self.history = history
        self.features = features
        self.slices = slices
        self.dropped = dropped
    }

    /// The history Croisquessein can vouch for: complete only when the source says so and every
    /// entry it sent was usable.
    public var vouchedHistory: History { history == .complete && dropped == 0 ? .complete : .partial }

    private enum CodingKeys: String, CodingKey {
        case repository, version, state, history, features, slices, dropped
    }

    /// The repository and version are required text, not blank, and a `state` must be one this
    /// build knows. A slice or feature entry that cannot be used is dropped and counted, never
    /// fatal; so is a repeated slice and a feature's reference to a slice the release does not list.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func required(_ key: CodingKeys) throws -> String {
            let text = try container.decode(String.self, forKey: key).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "is blank")
            }
            return text
        }
        repository = try required(.repository)
        version = try required(.version)
        state = try container.decodeIfPresent(State.self, forKey: .state)
        // An unknown claim is not a claim of completeness.
        history = (try? container.decodeIfPresent(History.self, forKey: .history)) ?? .partial
        var dropped = try container.decodeIfPresent(Int.self, forKey: .dropped) ?? 0
        var slices: [SliceRecord] = []
        var seen: Set<String> = []
        for slot in try container.decodeIfPresent([Lenient<SliceRecord>].self, forKey: .slices) ?? [] {
            if let slice = slot.value, seen.insert(slice.id).inserted { slices.append(slice) } else { dropped += 1 }
        }
        var features: [FeatureRecord] = []
        for slot in try container.decodeIfPresent([Lenient<FeatureRecord>].self, forKey: .features) ?? [] {
            guard var feature = slot.value else {
                dropped += 1
                continue
            }
            let known = feature.slices.filter(seen.contains)
            dropped += feature.slices.count - known.count
            feature.slices = known
            features.append(feature)
        }
        self.slices = slices
        self.features = features
        self.dropped = dropped
    }
}

/// One slice in a release record (S-136), by the stable queue key its row carries while open.
public struct SliceRecord: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case landed, open, parked
    }

    /// The queue key: the row's `id` while the slice is in the queue.
    public var id: String
    /// The project's own number, shown in place of `id`, or nil.
    public var displayID: String?
    public var title: String?
    public var state: State

    public init(id: String, displayID: String? = nil, title: String? = nil, state: State) {
        self.id = id
        self.displayID = displayID
        self.title = title
        self.state = state
    }

    /// What the slice shows: the project's own number, else its key.
    public var shownID: String { displayID ?? id }

    private enum CodingKeys: String, CodingKey {
        case id, displayID, title, state
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id).trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "is blank")
        }
        displayID = container.optionalText(.displayID)
        title = container.optionalText(.title)
        state = try container.decode(State.self, forKey: .state)
    }
}

/// One feature in a release record (S-136): the slices that build it, by queue key. A slice may
/// build several features; the release counts it once.
public struct FeatureRecord: Codable, Equatable, Sendable {
    public var id: String
    public var title: String?
    public var slices: [String]

    public init(id: String, title: String? = nil, slices: [String] = []) {
        self.id = id
        self.title = title
        self.slices = slices
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, slices
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id).trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "is blank")
        }
        title = container.optionalText(.title)
        var seen: Set<String> = []
        slices = try (container.decodeIfPresent([String].self, forKey: .slices) ?? [])
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// A list entry read on its own: nil when it cannot be used, so one bad entry costs only itself.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

extension KeyedDecodingContainer {
    /// Optional text: absent, null, blank or not text reads as nil.
    func optionalText(_ key: Key) -> String? {
        let text = (try? decodeIfPresent(String.self, forKey: key))??.trimmingCharacters(in: .whitespaces)
        return text?.isEmpty == false ? text : nil
    }
}

/// A lane the work source declares for one repository (S-135,
/// `docs/ADAPTERS.md#work-source`), with its owner when the source names one. Declaring a lane
/// is what lets Projects show it while it holds no work, and name who owns it.
public struct DeclaredLane: Codable, Equatable, Sendable {
    public var repository: String
    /// The lane's name, compared as text with each row's `lane`.
    public var lane: String
    /// Who owns the lane, or nil when the source names no one.
    public var owner: String?

    public init(repository: String, lane: String, owner: String? = nil) {
        self.repository = repository
        self.lane = lane
        self.owner = owner
    }

    private enum CodingKeys: String, CodingKey {
        case repository, lane, owner
    }

    /// The repository and lane are required text, not blank; a blank or null owner names no one.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func required(_ key: CodingKeys) throws -> String {
            let text = try container.decode(String.self, forKey: key).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "is blank")
            }
            return text
        }
        repository = try required(.repository)
        lane = try required(.lane)
        let owner = try container.decodeIfPresent(String.self, forKey: .owner)?.trimmingCharacters(in: .whitespaces)
        self.owner = owner?.isEmpty == false ? owner : nil
    }
}

/// A worker's report that an item landed, and whether S-41's check confirmed it on the remote.
/// Only a confirmed landing counts: the board moves its card then, and never on a report alone.
public struct ItemLanding: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// The remote shows the item's change on the landing branch.
        case confirmed
        /// A worker said "landed", and the remote has not confirmed it.
        case reported
    }

    public var item: String
    public var state: State

    public init(item: String, state: State) {
        self.item = item
        self.state = state
    }

    public var isConfirmed: Bool { state == .confirmed }
}

/// How one work-source command last went: when it last gave a good answer, and its failure since.
/// A failure never clears the last good answer; it marks it stale.
public struct CommandRead: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// No command is set in Settings → Work source.
        case notSet
        /// Set, and not run yet.
        case notRead
        /// The last run gave a good answer.
        case fresh
        /// The last run failed; the last good answer is kept, with its age.
        case stale
        /// The command has failed every time; there is no good answer to keep.
        case failed
    }

    /// Whether a command is set.
    public var isSet: Bool
    /// When the command last gave a good answer.
    public var readAt: Date?
    /// The latest run's failure, or nil when it succeeded.
    public var failure: CommandFailure?

    public init(isSet: Bool = false, readAt: Date? = nil, failure: CommandFailure? = nil) {
        self.isSet = isSet
        self.readAt = readAt
        self.failure = failure
    }

    public var status: Status {
        guard isSet else { return .notSet }
        if failure != nil { return readAt == nil ? .failed : .stale }
        return readAt == nil ? .notRead : .fresh
    }

    /// How old the kept answer is at `now`, or nil when there is none.
    public func age(at now: Date) -> TimeInterval? {
        readAt.map { now.timeIntervalSince($0) }
    }

    private enum CodingKeys: String, CodingKey {
        case isSet, readAt, failure
    }

    /// Dates are ISO 8601 text, so a hand-written state file can set them.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isSet = try container.decodeIfPresent(Bool.self, forKey: .isSet) ?? false
        readAt = try container.decodeIfPresent(String.self, forKey: .readAt).map {
            try ISO8601Text.date($0, key: CodingKeys.readAt, in: container)
        }
        failure = try container.decodeIfPresent(CommandFailure.self, forKey: .failure)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isSet, forKey: .isSet)
        try container.encodeIfPresent(readAt.map(ISO8601Text.text), forKey: .readAt)
        try container.encodeIfPresent(failure, forKey: .failure)
    }
}

/// Why a work-source command gave no usable answer, and when.
public struct CommandFailure: Codable, Equatable, Sendable, CustomStringConvertible {
    public enum Problem: Error, Equatable, Codable, Sendable {
        case couldNotStart(String)
        /// It exited with this status; `stderr` is everything it wrote to standard error.
        case exited(Int32, stderr: String)
        case signalled(Int32)
        /// It was still running after the work source's time limit, and was killed.
        case timedOut
        /// It exited 0 but printed nothing Croisquessein can read, with why.
        case unreadable(String)
    }

    public var at: Date
    public var problem: Problem

    public init(at: Date, problem: Problem) {
        self.at = at
        self.problem = problem
    }

    /// One line for the board and Settings, standard error included.
    public var description: String {
        switch problem {
        case .couldNotStart(let reason): "could not start: \(reason)"
        case .exited(let status, let stderr):
            stderr.isEmpty ? "exited \(status)" : "exited \(status): \(stderr)"
        case .signalled(let signal): "ended by signal \(signal)"
        case .timedOut: "timed out"
        case .unreadable(let reason): "unreadable output: \(reason)"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case at, problem
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        at = try ISO8601Text.date(try container.decode(String.self, forKey: .at), key: CodingKeys.at, in: container)
        problem = try container.decode(Problem.self, forKey: .problem)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ISO8601Text.text(at), forKey: .at)
        try container.encode(problem, forKey: .problem)
    }
}

/// Dates in state files: ISO 8601 in UTC, to the second.
enum ISO8601Text {
    static func text(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    static func date<Key: CodingKey>(_ text: String, key: Key, in container: KeyedDecodingContainer<Key>) throws -> Date {
        guard let date = try? Date(text, strategy: .iso8601) else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: container, debugDescription: "'\(text)' is not an ISO 8601 date")
        }
        return date
    }
}
