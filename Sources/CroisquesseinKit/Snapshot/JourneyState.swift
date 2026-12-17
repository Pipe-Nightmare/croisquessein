import Foundation

/// The latest queue observation for one Board item. A reader failure replaces any previous
/// observation so the Board cannot treat stale queue data as a new landing or rejection.
public enum JourneyState: Codable, Equatable, Sendable {
    /// A current S-94 observation. Supply `gateStartedAt` in Unix seconds when the start is
    /// available, and supply `failingTests` only from the rejection for this branch.
    /// A landed journey is supplied only after the reader confirms the landing.
    case followed(journey: QueueJourney, gateStartedAt: TimeInterval? = nil, failingTests: [String] = [])
    case notFollowed
    case unavailable(reason: String)
}

// MARK: - Landing follows (S-138)

/// Every item whose worker reported a way to master, and what the evidence says of it (S-138):
/// the merge queue's journey, the pull request's checks, the held batch or the remote's check.
/// A worker's report is only ever awaiting evidence; `confirmed` comes from a check that matched.
public struct LandingState: Codable, Equatable, Sendable {
    /// One per item, from its latest outcome step, in item order.
    public var follows: [LandingFollow]

    public init(follows: [LandingFollow] = []) {
        self.follows = follows
    }

    private enum CodingKeys: String, CodingKey { case follows }

    /// Absent `follows`: none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        follows = try container.decodeIfPresent([LandingFollow].self, forKey: .follows) ?? []
    }

    /// `item`'s follow. With `repository`, one recorded for another repository's item of the same
    /// name is left out; one recorded with none is kept.
    public func follow(item: String, repository: String? = nil) -> LandingFollow? {
        follows.first { $0.item == item && (repository == nil || $0.repository == nil || $0.repository == repository) }
    }
}

/// One item's way to master after its worker reported (S-138), read from its latest outcome step.
public struct LandingFollow: Codable, Equatable, Sendable, Identifiable {
    /// How the change reaches master.
    public enum Route: String, Codable, Sendable, CaseIterable {
        /// The worker pushed; the remote's own check confirms it.
        case direct
        /// A Lockkeeper merge queue, or the remote's check where the repository is not on one.
        case mergeQueue
        case pullRequest
        /// Tracker-only commits kept for one combined landing (S-73, S-74).
        case held
    }

    /// What the evidence says. Only `confirmed` is a landing.
    public enum Evidence: String, Codable, Sendable, CaseIterable {
        /// Only the worker's word, or a follower still waiting: nothing has matched yet.
        case awaiting
        /// A check ran and could not confirm: a failed fetch, an unreadable status, or a remote
        /// that does not hold the commit after an unrelated merge. It is checked again.
        case unconfirmed
        /// Refused: stacked on a built item that has not landed. Not a verification failure.
        case refused
        /// The verification failed: the remote lacks it, the queue rejected it or the pull request
        /// closed unmerged.
        case failed
        /// A check matched the change on the remote.
        case confirmed
    }

    /// A pull request's check, as the forge last reported it.
    public struct Check: Codable, Equatable, Sendable {
        public var name: String
        public var state: PullRequestStatus.Check.State
        /// Nil when the forge did not say; older wrappers report only required checks.
        public var required: Bool?
        public var log: String?

        public init(name: String, state: PullRequestStatus.Check.State, required: Bool? = nil, log: String? = nil) {
            self.name = name
            self.state = state
            self.required = required
            self.log = log
        }
    }

    /// The pull request followed, as its last status read left it.
    public struct PullRequest: Codable, Equatable, Sendable {
        public var number: Int
        /// Nil before the first status read.
        public var state: PullRequestStatus.State?
        public var autoMerge: Bool?
        public var mergeState: PullRequestStatus.MergeState?
        public var checks: [Check]
        /// Branch updates requested through the forge, and the most allowed.
        public var updates: Int
        public var updateLimit: Int?
        /// Open without auto-merge: a person must merge it.
        public var needsMerge: Bool

        public init(
            number: Int, state: PullRequestStatus.State? = nil, autoMerge: Bool? = nil,
            mergeState: PullRequestStatus.MergeState? = nil, checks: [Check] = [], updates: Int = 0,
            updateLimit: Int? = nil, needsMerge: Bool = false
        ) {
            self.number = number
            self.state = state
            self.autoMerge = autoMerge
            self.mergeState = mergeState
            self.checks = checks
            self.updates = updates
            self.updateLimit = updateLimit
            self.needsMerge = needsMerge
        }

        private enum CodingKeys: String, CodingKey {
            case number, state, autoMerge, mergeState, checks, updates, updateLimit, needsMerge
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            number = try container.decode(Int.self, forKey: .number)
            state = try container.decodeIfPresent(PullRequestStatus.State.self, forKey: .state)
            autoMerge = try container.decodeIfPresent(Bool.self, forKey: .autoMerge)
            mergeState = try container.decodeIfPresent(PullRequestStatus.MergeState.self, forKey: .mergeState)
            checks = try container.decodeIfPresent([Check].self, forKey: .checks) ?? []
            updates = try container.decodeIfPresent(Int.self, forKey: .updates) ?? 0
            updateLimit = try container.decodeIfPresent(Int.self, forKey: .updateLimit)
            needsMerge = try container.decodeIfPresent(Bool.self, forKey: .needsMerge) ?? false
        }
    }

    /// The item's queue key.
    public var item: String
    public var repository: String?
    /// The execution whose report this follows (S-127), when the step carries it.
    public var execution: String?
    public var branch: String?
    /// The outcome the worker reported.
    public var reported: Outcome?
    public var route: Route
    public var evidence: Evidence
    /// The latest step's reason, as logged.
    public var reason: String
    /// When the latest step was recorded.
    public var checkedAt: Date
    /// The merge queue's journey: place, batch, stage, elapsed and failing tests where supplied.
    public var journey: JourneyState?
    /// Commits on the branch that `origin/master` lacks, from the latest remote check.
    public var ahead: Int?
    /// The rejection's or failed check's log.
    public var log: String?
    /// The repair item a rejection created, and when.
    public var repair: String?
    public var repairedAt: Date?
    public var pullRequest: PullRequest?
    /// The combined landing a held change is part of.
    public var combined: String?

    public var id: String { execution ?? item }

    public init(
        item: String, repository: String? = nil, execution: String? = nil, branch: String? = nil,
        reported: Outcome? = nil, route: Route, evidence: Evidence, reason: String, checkedAt: Date,
        journey: JourneyState? = nil, ahead: Int? = nil, log: String? = nil, repair: String? = nil,
        repairedAt: Date? = nil, pullRequest: PullRequest? = nil, combined: String? = nil
    ) {
        self.item = item
        self.repository = repository
        self.execution = execution
        self.branch = branch
        self.reported = reported
        self.route = route
        self.evidence = evidence
        self.reason = reason
        self.checkedAt = checkedAt
        self.journey = journey
        self.ahead = ahead
        self.log = log
        self.repair = repair
        self.repairedAt = repairedAt
        self.pullRequest = pullRequest
        self.combined = combined
    }

    private enum CodingKeys: String, CodingKey {
        case item, repository, execution, branch, reported, route, evidence, reason, checkedAt, journey, ahead, log
        case repair, repairedAt, pullRequest, combined
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        item = try container.decode(String.self, forKey: .item)
        repository = try container.decodeIfPresent(String.self, forKey: .repository)
        execution = try container.decodeIfPresent(String.self, forKey: .execution)
        branch = try container.decodeIfPresent(String.self, forKey: .branch)
        reported = try container.decodeIfPresent(Outcome.self, forKey: .reported)
        route = try container.decode(Route.self, forKey: .route)
        evidence = try container.decode(Evidence.self, forKey: .evidence)
        reason = try container.decodeIfPresent(String.self, forKey: .reason) ?? ""
        checkedAt = try ISO8601Text.date(
            try container.decode(String.self, forKey: .checkedAt), key: CodingKeys.checkedAt, in: container)
        journey = try container.decodeIfPresent(JourneyState.self, forKey: .journey)
        ahead = try container.decodeIfPresent(Int.self, forKey: .ahead).map { max(0, $0) }
        log = try container.decodeIfPresent(String.self, forKey: .log).flatMap { $0.isEmpty ? nil : $0 }
        repair = try container.decodeIfPresent(String.self, forKey: .repair)
        repairedAt = try container.decodeIfPresent(String.self, forKey: .repairedAt).map {
            try ISO8601Text.date($0, key: CodingKeys.repairedAt, in: container)
        }
        pullRequest = try container.decodeIfPresent(PullRequest.self, forKey: .pullRequest)
        combined = try container.decodeIfPresent(String.self, forKey: .combined)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(item, forKey: .item)
        try container.encodeIfPresent(repository, forKey: .repository)
        try container.encodeIfPresent(execution, forKey: .execution)
        try container.encodeIfPresent(branch, forKey: .branch)
        try container.encodeIfPresent(reported, forKey: .reported)
        try container.encode(route, forKey: .route)
        try container.encode(evidence, forKey: .evidence)
        try container.encode(reason, forKey: .reason)
        try container.encode(ISO8601Text.text(checkedAt), forKey: .checkedAt)
        try container.encodeIfPresent(journey, forKey: .journey)
        try container.encodeIfPresent(ahead, forKey: .ahead)
        try container.encodeIfPresent(log, forKey: .log)
        try container.encodeIfPresent(repair, forKey: .repair)
        try container.encodeIfPresent(repairedAt.map(ISO8601Text.text), forKey: .repairedAt)
        try container.encodeIfPresent(pullRequest, forKey: .pullRequest)
        try container.encodeIfPresent(combined, forKey: .combined)
    }
}
