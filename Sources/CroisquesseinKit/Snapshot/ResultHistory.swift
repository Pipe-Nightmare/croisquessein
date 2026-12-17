import Foundation

/// Every stored attempt as Projects → Results and Activity read them (S-137): what each execution
/// of an item reported and what Croisquessein then did with it, read from the store, so a result
/// stays reachable after its row leaves the queue, after a session ends and after a relaunch.
///
/// The snapshot's `results` is nil when the store is not open, which views read as "history
/// unavailable"; a store that opened but could not read its attempts keeps the reason in `failure`.
public struct ResultHistory: Codable, Equatable, Sendable {
    /// Every attempt, in the order the store recorded them: oldest first.
    public var results: [ItemResult]
    /// Why the store's attempts could not be read, or nil when they were.
    public var failure: String?

    public init(results: [ItemResult] = [], failure: String? = nil) {
        self.results = results
        self.failure = failure
    }

    private enum CodingKeys: String, CodingKey {
        case results, failure
    }

    /// Absent `results`: none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        results = try container.decodeIfPresent([ItemResult].self, forKey: .results) ?? []
        failure = try container.decodeIfPresent(String.self, forKey: .failure)
    }

    /// The attempt `execution` names, whatever item or repository it belongs to.
    public func result(execution: String) -> ItemResult? {
        results.first { $0.execution == execution }
    }

    /// Every attempt at `item`, newest first. With `repository`, one recorded for another
    /// repository's item of the same name is left out; one recorded with none is kept.
    public func results(item: String, repository: String? = nil) -> [ItemResult] {
        results.enumerated()
            .filter { $0.element.item == item && (repository == nil || $0.element.repository == nil || $0.element.repository == repository) }
            .sorted { lhs, rhs in
                lhs.element.startedAt != rhs.element.startedAt
                    ? lhs.element.startedAt > rhs.element.startedAt : lhs.offset > rhs.offset
            }
            .map(\.element)
    }

    /// The attempt a logged decision speaks of: the newest attempt at `item` in `run` that ended
    /// by `at`, else that run's first; outside any run's attempts, the newest attempt at the item
    /// that ended by `at`. Nil when the store holds none, which a view says rather than guessing.
    public func result(run: String, item: String, repository: String? = nil, at: Date) -> ItemResult? {
        let attempts = results(item: item, repository: repository?.isEmpty == true ? nil : repository)
        let inRun = attempts.filter { $0.run == run }
        if let match = inRun.first(where: { $0.endedAt <= at }) ?? inRun.last { return match }
        return attempts.first { $0.endedAt <= at }
    }
}

/// One stored attempt (S-137): its identity, how its session ended, the outcome its worker
/// reported and the latest step Croisquessein took on it. A worker's report is never a landing:
/// `landingCheck` says whether the remote confirmed one.
public struct ItemResult: Codable, Equatable, Sendable, Identifiable {
    /// The execution's own identity, unique across items, repositories and attempts.
    public var execution: String
    public var repository: String?
    /// The item's queue key.
    public var item: String
    /// The run folder's name.
    public var run: String
    /// `single`, `implement`, `finish` or `handoff`.
    public var stage: String
    /// The attempt's number for its item, from 1.
    public var attempt: Int
    public var startedAt: Date
    public var endedAt: Date
    /// How the session ended: `completed`, `failed`, `limit reached`, `crashed` or `killed`.
    public var exit: String
    /// The outcome the worker's receipt stated, or nil when it stated none.
    public var reported: Outcome?
    /// The latest step Croisquessein took on this attempt's outcome, or nil before any.
    public var step: OutcomeAction.Step?
    /// Why it took that step, as logged.
    public var reason: String?
    /// The merge queue's latest word on the branch, when the step followed it.
    public var journey: QueueJourney.State?
    /// For a deferred outcome, the `D-NN` the worker wrote.
    public var decision: String?
    public var pullRequest: Int?
    public var branch: String?
    /// The session evidence inside the run folder, relative to it; nil when none was kept.
    public var evidence: String?
    /// The fields the capture could not record.
    public var missing: [String]

    public var id: String { execution }

    public init(
        execution: String, repository: String?, item: String, run: String, stage: String = "single", attempt: Int,
        startedAt: Date, endedAt: Date, exit: String, reported: Outcome?, step: OutcomeAction.Step? = nil,
        reason: String? = nil, journey: QueueJourney.State? = nil, decision: String? = nil, pullRequest: Int? = nil,
        branch: String? = nil, evidence: String?, missing: [String] = []
    ) {
        self.execution = execution
        self.repository = repository
        self.item = item
        self.run = run
        self.stage = stage
        self.attempt = attempt
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.exit = exit
        self.reported = reported
        self.step = step
        self.reason = reason
        self.journey = journey
        self.decision = decision
        self.pullRequest = pullRequest
        self.branch = branch
        self.evidence = evidence
        self.missing = missing
    }

    /// What the attempt came to, explicit for every state a view must not guess at: a withdrawn
    /// branch, an unknown outcome parked, a session that stopped before giving one, and an attempt
    /// whose receipt could not be read.
    public var state: ResultState {
        if journey == .withdrawn { return .withdrawn }
        if journey == .needsIntervention { return .parked }
        if let reported { return .outcome(reported) }
        if exit != "completed" { return .stopped }
        if step == .parked { return .parked }
        return .unknown
    }

    /// For a reported landing, whether the remote confirmed it; nil for any other outcome.
    public var landingCheck: ResultLandingCheck? {
        guard reported == .landed else { return nil }
        switch step {
        case .closed?: return .confirmed
        case .landingUnconfirmed?: return .unconfirmed
        case .landingRefused?: return .refused
        case .failedLanding?: return .failed
        default: return .reportOnly
        }
    }

    /// Whether the attempt kept session evidence to inspect.
    public var hasEvidence: Bool { evidence != nil && !missing.contains("receipt") }

    private enum CodingKeys: String, CodingKey {
        case execution, repository, item, run, stage, attempt, startedAt, endedAt, exit, reported, step, reason
        case journey, decision, pullRequest, branch, evidence, missing
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        execution = try container.decode(String.self, forKey: .execution)
        repository = try container.decodeIfPresent(String.self, forKey: .repository)
        item = try container.decode(String.self, forKey: .item)
        run = try container.decode(String.self, forKey: .run)
        stage = try container.decodeIfPresent(String.self, forKey: .stage) ?? "single"
        attempt = try container.decode(Int.self, forKey: .attempt)
        startedAt = try ISO8601Text.date(
            try container.decode(String.self, forKey: .startedAt), key: CodingKeys.startedAt, in: container)
        endedAt = try ISO8601Text.date(
            try container.decode(String.self, forKey: .endedAt), key: CodingKeys.endedAt, in: container)
        exit = try container.decode(String.self, forKey: .exit)
        reported = try container.decodeIfPresent(Outcome.self, forKey: .reported)
        step = try container.decodeIfPresent(OutcomeAction.Step.self, forKey: .step)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        journey = try container.decodeIfPresent(QueueJourney.State.self, forKey: .journey)
        decision = try container.decodeIfPresent(String.self, forKey: .decision)
        pullRequest = try container.decodeIfPresent(Int.self, forKey: .pullRequest)
        branch = try container.decodeIfPresent(String.self, forKey: .branch)
        evidence = try container.decodeIfPresent(String.self, forKey: .evidence)
        missing = try container.decodeIfPresent([String].self, forKey: .missing) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(execution, forKey: .execution)
        try container.encodeIfPresent(repository, forKey: .repository)
        try container.encode(item, forKey: .item)
        try container.encode(run, forKey: .run)
        try container.encode(stage, forKey: .stage)
        try container.encode(attempt, forKey: .attempt)
        try container.encode(ISO8601Text.text(startedAt), forKey: .startedAt)
        try container.encode(ISO8601Text.text(endedAt), forKey: .endedAt)
        try container.encode(exit, forKey: .exit)
        try container.encodeIfPresent(reported, forKey: .reported)
        try container.encodeIfPresent(step, forKey: .step)
        try container.encodeIfPresent(reason, forKey: .reason)
        try container.encodeIfPresent(journey, forKey: .journey)
        try container.encodeIfPresent(decision, forKey: .decision)
        try container.encodeIfPresent(pullRequest, forKey: .pullRequest)
        try container.encodeIfPresent(branch, forKey: .branch)
        try container.encodeIfPresent(evidence, forKey: .evidence)
        if !missing.isEmpty { try container.encode(missing, forKey: .missing) }
    }
}

/// What one attempt came to (S-137): one of the nine worker outcomes, or a state that has none.
public enum ResultState: Equatable, Hashable, Sendable {
    case outcome(Outcome)
    /// An unknown outcome parked, never guessed, or a branch the merge queue says needs a person.
    case parked
    /// The merge queue withdrew the branch.
    case withdrawn
    /// The session stopped before its worker gave an outcome.
    case stopped
    /// The session completed and nothing could be read from it: its evidence is missing.
    case unknown

    /// Every state, the nine outcomes first in the design table's order.
    public static let all: [ResultState] = Outcome.allCases.map(ResultState.outcome) + [.parked, .withdrawn, .stopped, .unknown]

    /// A stable name: the outcome's own, or the state's.
    public var name: String {
        switch self {
        case .outcome(let outcome): outcome == .pullRequest ? "pullRequest" : outcome.rawValue
        case .parked: "parked"
        case .withdrawn: "withdrawn"
        case .stopped: "stopped"
        case .unknown: "unknown"
        }
    }
}

/// Whether a reported landing was confirmed on the remote (S-137). Only `confirmed` is a landing.
public enum ResultLandingCheck: String, Equatable, Sendable, CaseIterable {
    case confirmed
    /// The remote could not be asked; checked again later.
    case unconfirmed
    /// Stacked on a built item that has not landed.
    case refused
    /// The remote does not hold it.
    case failed
    /// Nothing has checked the worker's claim yet.
    case reportOnly
}
