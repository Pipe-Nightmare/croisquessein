import Foundation

/// Settings → Improvements (S-60): how far over its peers' median a session's figure must be to
/// raise a flag, and how to ask for and read notes in its receipt.
public struct ImprovementSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under.
    public static let settingKey = "improve.settings"
    /// The factor until the user changes it.
    public static let defaultFlagFactor = 2.0
    /// The factors Settings offers.
    public static let flagFactorRange = 1.5...10.0

    /// A figure strictly over this many times its median is a flag.
    public var flagFactor: Double

    public var receiptNotes: ImprovementNoteSettings
    public var refusedPush: RefusedPushSettings
    public var noteSightings: Int
    public var sightingWindowDays: Int
    public var consecutiveFlagItems: Int
    public var filingCommand: String
    public var muteDays: Int
    public var turnsPerMilestone: Int
    public var effectItems: Int
    public var effectMarginPercent: Int

    public static let milestoneTurnRange = 0...1
    public static let defaultTurnsPerMilestone = 1

    public init(
        flagFactor: Double = ImprovementSettings.defaultFlagFactor,
        receiptNotes: ImprovementNoteSettings = ImprovementNoteSettings(),
        refusedPush: RefusedPushSettings = RefusedPushSettings(),
        noteSightings: Int = 3, sightingWindowDays: Int = 30, consecutiveFlagItems: Int = 3,
        filingCommand: String = "", muteDays: Int = 30,
        turnsPerMilestone: Int = Self.defaultTurnsPerMilestone, effectItems: Int = 10, effectMarginPercent: Int = 10
    ) {
        self.flagFactor = flagFactor
        self.receiptNotes = receiptNotes
        self.refusedPush = refusedPush
        self.noteSightings = max(1, noteSightings)
        self.sightingWindowDays = max(1, sightingWindowDays)
        self.consecutiveFlagItems = max(1, consecutiveFlagItems)
        self.filingCommand = filingCommand
        self.muteDays = max(1, muteDays)
        self.turnsPerMilestone = max(0, min(1, turnsPerMilestone))
        self.effectItems = max(1, effectItems)
        self.effectMarginPercent = min(max(0, effectMarginPercent), 100)
    }

    private enum CodingKeys: String, CodingKey {
        case flagFactor, receiptNotes, refusedPush, noteSightings, sightingWindowDays, consecutiveFlagItems
        case filingCommand, muteDays, turnsPerMilestone, effectItems, effectMarginPercent
    }

    /// A missing field reads its default, so a value stored before a field existed still decodes.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            flagFactor: container.decodeIfPresent(Double.self, forKey: .flagFactor) ?? Self.defaultFlagFactor,
            receiptNotes: container.decodeIfPresent(ImprovementNoteSettings.self, forKey: .receiptNotes)
                ?? ImprovementNoteSettings(),
            refusedPush: container.decodeIfPresent(RefusedPushSettings.self, forKey: .refusedPush)
                ?? RefusedPushSettings(),
            noteSightings: container.decodeIfPresent(Int.self, forKey: .noteSightings) ?? 3,
            sightingWindowDays: container.decodeIfPresent(Int.self, forKey: .sightingWindowDays) ?? 30,
            consecutiveFlagItems: container.decodeIfPresent(Int.self, forKey: .consecutiveFlagItems) ?? 3,
            filingCommand: container.decodeIfPresent(String.self, forKey: .filingCommand) ?? "",
            muteDays: container.decodeIfPresent(Int.self, forKey: .muteDays) ?? 30,
            turnsPerMilestone: container.decodeIfPresent(Int.self, forKey: .turnsPerMilestone)
                ?? Self.defaultTurnsPerMilestone,
            effectItems: container.decodeIfPresent(Int.self, forKey: .effectItems) ?? 10,
            effectMarginPercent: container.decodeIfPresent(Int.self, forKey: .effectMarginPercent) ?? 10)
    }
}

/// A figure each session is compared on with its peers (SPEC.md, Measured friction).
public enum FrictionMeasure: String, Codable, Sendable, CaseIterable {
    case tokens
    case toolCalls = "tool calls"
    case duration
    case leaseHeld = "lease held"
    case leaseWaited = "lease waited"

    /// The category a flag on this figure is in (SPEC.md, Categories).
    public var category: ImprovementCategory {
        switch self {
        case .tokens, .toolCalls: .tokens
        case .duration, .leaseHeld, .leaseWaited: .testsAndBuilds
        }
    }
}

/// One flag on one session: its category, what raised it, and its target. Measured flags target
/// an item class and carry the figure, median and peer count. A protection refusal targets an
/// instruction file and carries the command and matching output.
public struct FrictionFlag: Codable, Equatable, Sendable {
    /// What raised the flag: a measured figure or a recorded event.
    public var signal: String
    public var category: ImprovementCategory
    public var figure: Double?
    public var median: Double?
    /// The peers the median was taken over.
    public var sample: Int?
    /// The item's class (as Settings → Prompts names it) or its repository instruction file.
    public var target: String
    public var refusedPush: RefusedPush?

    public init(
        signal: String, category: ImprovementCategory, figure: Double? = nil, median: Double? = nil,
        sample: Int? = nil, target: String, refusedPush: RefusedPush? = nil
    ) {
        self.signal = signal
        self.category = category
        self.figure = figure
        self.median = median
        self.sample = sample
        self.target = target
        self.refusedPush = refusedPush
    }
}

/// A figure that was not compared, and why: too few peers, or no class to find them by.
public struct FrictionSkip: Codable, Equatable, Sendable {
    public static let tooFewSessions = "too few sessions"
    public static let classNotRecorded = "class not recorded"

    public var measure: FrictionMeasure
    public var reason: String
    /// The peers there were.
    public var sample: Int

    public init(measure: FrictionMeasure, reason: String, sample: Int) {
        self.measure = measure
        self.reason = reason
        self.sample = sample
    }
}

/// One session's evaluation: every flag it raised and every figure that was not compared.
public struct SessionFriction: Codable, Equatable, Sendable {
    /// The session's row in the store.
    public var session: Int64
    public var item: String
    public var account: Provider
    public var startedAt: Date
    /// The item's class as its dispatch recorded it, or nil when none did.
    public var itemClass: String?
    /// The tier its dispatch read, an untiered item's being 2 (S-48).
    public var tier: Int
    /// The factor it was judged by.
    public var factor: Double
    public var flags: [FrictionFlag]
    public var skipped: [FrictionSkip]

    public init(
        session: Int64, item: String, account: Provider, startedAt: Date, itemClass: String?, tier: Int,
        factor: Double, flags: [FrictionFlag] = [], skipped: [FrictionSkip] = []
    ) {
        self.session = session
        self.item = item
        self.account = account
        self.startedAt = startedAt
        self.itemClass = itemClass
        self.tier = tier
        self.factor = factor
        self.flags = flags
        self.skipped = skipped
    }

    /// As the store holds it: sorted keys, ISO 8601 times.
    func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    static func decoded(_ text: String) throws -> SessionFriction {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SessionFriction.self, from: Data(text.utf8))
    }
}

/// Measures each session's friction against its peers (S-60; SPEC.md, Measured friction): its
/// tokens, tool calls, duration and lease time held and waited, each against the median of the
/// sessions of the same class and tier that started in the 30 days before it, itself left out. A
/// figure strictly over the factor times its median is a flag; with fewer peers than S-55's minimum
/// there is no flag, and the evaluation says so. An escalation, a hand-off and a failed or crashed
/// exit are flags with no median. Nothing here reads a receipt, asks a model, or stops, parks or
/// reorders anything: a long lease wait can rightly last hours, and is a tests-and-builds flag and
/// nothing more.
public struct FrictionFlags: Sendable {
    /// How far back a session's peers reach.
    public static let windowDays = 30
    /// The tier an untiered item is judged at (S-48).
    public static let untieredTier = 2

    /// One session as it is compared: its figures and what happened to it.
    public struct Session: Equatable, Sendable {
        public var id: Int64
        public var item: String
        public var account: Provider
        public var startedAt: Date
        public var itemClass: QueueItem.ItemClass?
        public var tier: Int
        public var exit: ExitClass
        /// Each figure the session's record holds; a figure it does not hold is not compared.
        public var figures: [FrictionMeasure: Double]
        public var escalated: Bool
        public var handedOff: Bool
        public var refusedPush: RefusedPush?

        public init(
            id: Int64, item: String, account: Provider, startedAt: Date, itemClass: QueueItem.ItemClass?,
            tier: Int, exit: ExitClass, figures: [FrictionMeasure: Double], escalated: Bool = false,
            handedOff: Bool = false, refusedPush: RefusedPush? = nil
        ) {
            self.id = id
            self.item = item
            self.account = account
            self.startedAt = startedAt
            self.itemClass = itemClass
            self.tier = tier
            self.exit = exit
            self.figures = figures
            self.escalated = escalated
            self.handedOff = handedOff
            self.refusedPush = refusedPush
        }
    }

    public let sessions: [Session]
    public let factor: Double
    public let minimumSessions: Int

    public init(sessions: [Session], factor: Double, minimumSessions: Int = MetricsQuery.minimumCount) {
        self.sessions = sessions
        self.factor = factor
        self.minimumSessions = minimumSessions
    }

    /// Every session's evaluation, in the order given.
    public var evaluations: [SessionFriction] { sessions.map(evaluate) }

    /// `session`'s flags and skipped figures.
    public func evaluate(_ session: Session) -> SessionFriction {
        let target = session.itemClass?.settingName ?? FrictionSkip.classNotRecorded
        var result = SessionFriction(
            session: session.id, item: session.item, account: session.account, startedAt: session.startedAt,
            itemClass: session.itemClass?.settingName, tier: session.tier, factor: factor)
        let since = session.startedAt - TimeInterval(Self.windowDays) * 86_400
        let peers = sessions.filter {
            $0.id != session.id && $0.itemClass != nil && $0.itemClass == session.itemClass
                && $0.tier == session.tier && $0.startedAt >= since && $0.startedAt <= session.startedAt
        }
        for measure in FrictionMeasure.allCases {
            guard let figure = session.figures[measure] else { continue }
            guard session.itemClass != nil else {
                result.skipped.append(FrictionSkip(measure: measure, reason: FrictionSkip.classNotRecorded, sample: 0))
                continue
            }
            let values = peers.compactMap { $0.figures[measure] }
            guard values.count >= minimumSessions, let median = MetricsQuery.median(values) else {
                result.skipped.append(FrictionSkip(
                    measure: measure, reason: FrictionSkip.tooFewSessions, sample: values.count))
                continue
            }
            // A median of nothing has no multiple to be over (D-58).
            guard median > 0, figure > factor * median else { continue }
            result.flags.append(FrictionFlag(
                signal: measure.rawValue, category: measure.category, figure: figure, median: median,
                sample: values.count, target: target))
        }
        if let refusal = session.refusedPush {
            result.flags.append(FrictionFlag(
                signal: "protected push refused", category: .rulesAndSkills, target: refusal.instructionFile,
                refusedPush: refusal))
        }
        if session.escalated {
            result.flags.append(FrictionFlag(signal: "escalation", category: .dispatch, target: target))
        }
        if session.handedOff {
            result.flags.append(FrictionFlag(signal: "hand-off", category: .dispatch, target: target))
        }
        switch session.exit {
        case .failed: result.flags.append(FrictionFlag(signal: "failed exit", category: .tooling, target: target))
        case .crashed: result.flags.append(FrictionFlag(signal: "crashed exit", category: .tooling, target: target))
        case .completed, .limitReached, .killed: break
        }
        return result
    }
}

/// Evaluates the stored sessions (S-21) with their dispatches' class and tier (S-34, S-48), the
/// items' hand-offs (S-22) and escalations (S-48), under the stored factor, and stores each
/// evaluation in place of the session's earlier one. S-91 runs it when a session is captured; so
/// far only scenarios and tests do.
public struct FrictionCheck: Sendable {
    public let store: Store
    public let clock: any CroisquesseinClock

    public init(store: Store, clock: any CroisquesseinClock) {
        self.store = store
        self.clock = clock
    }

    /// Evaluates every stored session, stores the evaluations and returns them, oldest first.
    @discardableResult
    public func run() async throws -> [SessionFriction] {
        let settings = try await store.improvementSettings()
        let evaluations = FrictionFlags(sessions: try await sessions(), factor: settings.flagFactor).evaluations
        try await store.recordFriction(evaluations, at: clock.now)
        return evaluations
    }

    /// The stored sessions as they are compared.
    public func sessions() async throws -> [FrictionFlags.Session] {
        let stored = try await store.sessionsWithIDs()
        let escalations = MetricsQuery.escalations(try await store.allTierFailures())
        var byItem: [String: [(id: Int64, record: SessionRecord)]] = [:]
        for session in stored { byItem[session.record.item, default: []].append(session) }
        var dispatches: [String: [Decision]] = [:]
        var escalated: Set<Int64> = []
        var handedOff: Set<Int64> = []
        for (item, sessions) in byItem {
            dispatches[item] = try await store.decisions(item: item).filter { $0.kind == .dispatch }
            for handoff in try await store.handoffs(item: item) {
                if let id = Self.latest(sessions, endedBy: handoff.createdAt) { handedOff.insert(id) }
            }
            for escalation in escalations where escalation.item == item {
                if let id = Self.latest(sessions, endedBy: escalation.at) { escalated.insert(id) }
            }
        }
        return stored.map { id, record in
            let dispatch = dispatches[record.item]?.last { $0.at <= record.startedAt }
            var figures: [FrictionMeasure: Double] = [
                .tokens: Double(record.tokens.total), .duration: record.duration,
            ]
            figures[.toolCalls] = record.toolCalls.map(Double.init)
            figures[.leaseHeld] = record.leaseHeldSeconds
            figures[.leaseWaited] = record.leaseWaitedSeconds
            return FrictionFlags.Session(
                id: id, item: record.item, account: record.account, startedAt: record.startedAt,
                itemClass: dispatch?.inputs?.item.itemClass, tier: dispatch?.inputs?.item.tier ?? FrictionFlags.untieredTier,
                exit: record.exit, figures: figures, escalated: escalated.contains(id), handedOff: handedOff.contains(id),
                refusedPush: record.refusedPush)
        }
    }

    /// The item's latest session that ended at or before `moment`: the one a hand-off or an
    /// escalation at that moment came from, as S-55 puts each event down.
    static func latest(_ sessions: [(id: Int64, record: SessionRecord)], endedBy moment: Date) -> Int64? {
        sessions.last { $0.record.endedAt <= moment }?.id
    }
}

// MARK: - Store

extension Store {
    /// Settings → Improvements, or the defaults until the user sets them.
    public func improvementSettings() throws -> ImprovementSettings {
        guard let text = try setting(ImprovementSettings.settingKey) else { return ImprovementSettings() }
        return try JSONDecoder().decode(ImprovementSettings.self, from: Data(text.utf8))
    }

    public func setImprovementSettings(_ settings: ImprovementSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: ImprovementSettings.settingKey)
    }

    /// Stores each evaluation in place of its session's earlier one.
    func recordFriction(_ evaluations: [SessionFriction], at moment: Date) throws {
        let connection = try open()
        try connection.execute("BEGIN IMMEDIATE")
        do {
            for evaluation in evaluations {
                try connection.query(
                    """
                    INSERT OR REPLACE INTO friction (session_id, item, started_at, evaluated_at, record)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                    [
                        .integer(evaluation.session), .text(evaluation.item),
                        .integer(Int64(evaluation.startedAt.timeIntervalSince1970.rounded(.down))),
                        .integer(Int64(moment.timeIntervalSince1970.rounded(.down))), .text(try evaluation.encoded()),
                    ])
            }
            if evaluations.contains(where: { !$0.flags.isEmpty }) { try updateImprovementCandidates(at: moment) }
            try connection.execute("COMMIT")
        } catch {
            try? connection.execute("ROLLBACK")
            throw error
        }
    }

    /// Every stored evaluation, oldest session first.
    public func friction() throws -> [SessionFriction] {
        try open().query("SELECT record FROM friction ORDER BY started_at, session_id").compactMap { row in
            guard case .text(let text) = row.first else { return nil }
            return try SessionFriction.decoded(text)
        }
    }

    /// Every stored session with its row id, oldest first.
    func sessionsWithIDs() throws -> [(id: Int64, record: SessionRecord)] {
        try open().query("SELECT id, record FROM sessions ORDER BY started_at, id").compactMap { row in
            guard row.count == 2, case .integer(let id) = row[0], case .text(let text) = row[1] else { return nil }
            return (id, try SessionRecord.decoded(Data(text.utf8)))
        }
    }
}
