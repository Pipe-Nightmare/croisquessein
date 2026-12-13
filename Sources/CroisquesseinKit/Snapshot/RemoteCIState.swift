import Foundation

/// The account's remote CI queue, as the remote CI command last read it (S-69). Views read only
/// this: the remote CI card (S-71) shows each runner kind's figures with their source and age,
/// or "no data", and the saturation hold (S-70) reads the runner kind a repository needs.
public struct RemoteCIState: Codable, Equatable, Sendable {
    /// How the command last went: not set, not read, fresh, stale (failed since its last good
    /// read, which is kept) or failed (never read).
    public var read: CommandRead
    /// The last good reading. A failed read never clears it.
    public var reading: RemoteCIReading?
    /// The configured threshold the Accounts card uses. Older snapshots omit it.
    public var threshold: Int?

    public init(read: CommandRead = CommandRead(), reading: RemoteCIReading? = nil, threshold: Int? = nil) {
        self.read = read
        self.reading = reading
        self.threshold = threshold
    }

    /// How old the kept reading is at `now`, or nil when there is none.
    public func age(at now: Date) -> TimeInterval? {
        reading.map { max(0, now.timeIntervalSince($0.observedAt)) }
    }

    /// Every runner kind the last good reading lists, in its order, each with its source and its
    /// age at `now`. Empty when there is no reading: no kind is known, and any kind asked for by
    /// name reads "no data".
    public func runnerKinds(at now: Date?) -> [RunnerKindReading] {
        guard let reading else { return [] }
        return reading.runnerKinds.map { kind(from: $0, in: reading, at: now) }
    }

    /// The runner kind `name` at `now`: its figures, or "no data" when no reading lists it. A kind
    /// the command leaves out is never taken to be idle.
    public func runnerKind(_ name: String, at now: Date?) -> RunnerKindReading {
        guard let reading, let queue = reading.runnerKinds.first(where: { $0.name == name }) else {
            return RunnerKindReading(name: name)
        }
        return kind(from: queue, in: reading, at: now)
    }

    private func kind(from queue: RunnerQueue, in reading: RemoteCIReading, at now: Date?) -> RunnerKindReading {
        RunnerKindReading(
            name: queue.name, running: queue.running, queued: queue.queued,
            oldestWait: queue.oldestQueuedAt.map { max(0, reading.observedAt.timeIntervalSince($0)) },
            source: reading.source, observedAt: reading.observedAt,
            age: now.map { max(0, $0.timeIntervalSince(reading.observedAt)) }, stale: read.status == .stale)
    }

    private enum CodingKeys: String, CodingKey {
        case read, reading, threshold
    }

    /// Both parts are optional, so a hand-written state file names only what it shows.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        read = try container.decodeIfPresent(CommandRead.self, forKey: .read) ?? CommandRead()
        reading = try container.decodeIfPresent(RemoteCIReading.self, forKey: .reading)
        threshold = try container.decodeIfPresent(Int.self, forKey: .threshold)
    }
}

/// One good read of the remote CI command: every runner kind it listed, where the figures came
/// from, and when Croisquessein read them.
public struct RemoteCIReading: Codable, Equatable, Sendable {
    /// Where the figures came from. The command reports them; nothing estimates them.
    public enum Source: String, Codable, Sendable {
        case reported
    }

    public var source: Source
    /// When the command was read, on the injected clock. Each kind's oldest wait is worked out
    /// from it.
    public var observedAt: Date
    /// In the command's order.
    public var runnerKinds: [RunnerQueue]
    /// Rows the read could not use, with why.
    public var refused: [Refusal]

    public init(source: Source = .reported, observedAt: Date, runnerKinds: [RunnerQueue], refused: [Refusal] = []) {
        self.source = source
        self.observedAt = observedAt
        self.runnerKinds = runnerKinds
        self.refused = refused
    }

    private enum CodingKeys: String, CodingKey {
        case source, observedAt, runnerKinds, refused
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decodeIfPresent(Source.self, forKey: .source) ?? .reported
        observedAt = try ISO8601Text.date(
            try container.decode(String.self, forKey: .observedAt), key: CodingKeys.observedAt, in: container)
        runnerKinds = try container.decodeIfPresent([RunnerQueue].self, forKey: .runnerKinds) ?? []
        refused = try container.decodeIfPresent([Refusal].self, forKey: .refused) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(source, forKey: .source)
        try container.encode(ISO8601Text.text(observedAt), forKey: .observedAt)
        try container.encode(runnerKinds, forKey: .runnerKinds)
        if !refused.isEmpty { try container.encode(refused, forKey: .refused) }
    }
}

/// One runner kind as a view shows it: jobs running and queued, the oldest wait, the source and
/// the reading's age, or "no data". A kind with no data has no figures at all, never zero.
public struct RunnerKindReading: Codable, Equatable, Sendable {
    /// What a kind with no figures reads.
    public static let noData = "no data"

    public var name: String
    public var running: Int?
    public var queued: Int?
    /// How long the oldest queued job had waited when the reading was taken, in seconds. Nil
    /// with nothing queued, or with no data.
    public var oldestWait: TimeInterval?
    /// Where the figures came from; nil with no data.
    public var source: RemoteCIReading.Source?
    /// When the figures were read; nil with no data.
    public var observedAt: Date?
    /// How old the figures are at the time asked for, in seconds; nil with no data.
    public var age: TimeInterval?
    /// True when the command has failed since these figures were read.
    public var stale: Bool

    public init(
        name: String, running: Int? = nil, queued: Int? = nil, oldestWait: TimeInterval? = nil,
        source: RemoteCIReading.Source? = nil, observedAt: Date? = nil, age: TimeInterval? = nil, stale: Bool = false
    ) {
        self.name = name
        self.running = running
        self.queued = queued
        self.oldestWait = oldestWait
        self.source = source
        self.observedAt = observedAt
        self.age = age
        self.stale = stale
    }

    public var hasData: Bool { queued != nil }

    /// The source's name (`reported`), or "no data".
    public var sourceName: String { source?.rawValue ?? Self.noData }

    private enum CodingKeys: String, CodingKey {
        case name, running, queued, oldestWaitSeconds, source, observedAt, ageSeconds, stale
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        running = try container.decodeIfPresent(Int.self, forKey: .running)
        queued = try container.decodeIfPresent(Int.self, forKey: .queued)
        oldestWait = try container.decodeIfPresent(Double.self, forKey: .oldestWaitSeconds)
        let sourceName = try container.decodeIfPresent(String.self, forKey: .source)
        source = sourceName.flatMap(RemoteCIReading.Source.init(rawValue:))
        observedAt = try container.decodeIfPresent(String.self, forKey: .observedAt).map {
            try ISO8601Text.date($0, key: CodingKeys.observedAt, in: container)
        }
        age = try container.decodeIfPresent(Double.self, forKey: .ageSeconds)
        stale = try container.decodeIfPresent(Bool.self, forKey: .stale) ?? false
    }

    /// A kind with no data is written with its name and `"source": "no data"`, and nothing else.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(sourceName, forKey: .source)
        try container.encodeIfPresent(running, forKey: .running)
        try container.encodeIfPresent(queued, forKey: .queued)
        try container.encodeIfPresent(oldestWait, forKey: .oldestWaitSeconds)
        try container.encodeIfPresent(observedAt.map(ISO8601Text.text), forKey: .observedAt)
        try container.encodeIfPresent(age, forKey: .ageSeconds)
        if hasData { try container.encode(stale, forKey: .stale) }
    }
}
