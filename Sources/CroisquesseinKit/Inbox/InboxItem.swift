import Foundation

/// One current request for human attention, with the evidence that was available at its source.
public struct InboxItem: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case improvementCandidate
        case deferredDecision, gateDigest, built, runawayStop, handoffLimit, tierFailure, failedCanary, awaitingMerge
    }

    public let id: String
    public let kind: Kind
    public let subject: String
    public let title: String?
    public let repository: String?
    public let at: Date?
    public let reason: String
    public let lastOutput: String?
    public let snapshotDiff: String?
    public let blockedItems: Int
    public let sightingCount: Int?
    /// The execution the request speaks of (S-142), when its source names one: the attempt its
    /// target opens. Nil for a request about no single attempt, or a source that keeps none.
    public let attempt: String?
    /// The branch a built or merge-bound result is on (S-146), as its outcome names it.
    public let branch: String?
    /// What the project's policy lets the Mac do with a built result (S-146), from its queue row at
    /// the read. Empty without a row or a policy: the result stays with the repository owner.
    public let acceptance: [QueueItem.Disposition]
    /// The built items, not yet landed, that a built result waits on (S-146): while any is listed it
    /// cannot be accepted, since its landing would be refused.
    public let builtDependencies: [String]
    /// The pull request a merge-bound result waits on (S-146).
    public let pullRequest: Int?

    public init(
        id: String, kind: Kind, subject: String, title: String? = nil, repository: String? = nil, at: Date? = nil,
        reason: String, lastOutput: String? = nil, snapshotDiff: String? = nil, blockedItems: Int = 0,
        sightingCount: Int? = nil, attempt: String? = nil, branch: String? = nil,
        acceptance: [QueueItem.Disposition] = [], builtDependencies: [String] = [], pullRequest: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.subject = subject
        self.title = title
        self.repository = repository
        self.at = at
        self.reason = reason
        self.lastOutput = lastOutput
        self.snapshotDiff = snapshotDiff
        self.blockedItems = blockedItems
        self.sightingCount = sightingCount
        self.attempt = attempt
        self.branch = branch
        self.acceptance = acceptance
        self.builtDependencies = builtDependencies
        self.pullRequest = pullRequest
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, subject, title, repository, at, reason, lastOutput, snapshotDiff, blockedItems, sightingCount, attempt
        case branch, acceptance, builtDependencies, pullRequest
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            kind: try container.decode(Kind.self, forKey: .kind),
            subject: try container.decode(String.self, forKey: .subject),
            title: try container.decodeIfPresent(String.self, forKey: .title),
            repository: try container.decodeIfPresent(String.self, forKey: .repository),
            at: try container.decodeIfPresent(String.self, forKey: .at).map {
                try ISO8601Text.date($0, key: .at, in: container)
            },
            reason: try container.decode(String.self, forKey: .reason),
            lastOutput: try container.decodeIfPresent(String.self, forKey: .lastOutput),
            snapshotDiff: try container.decodeIfPresent(String.self, forKey: .snapshotDiff),
            blockedItems: try container.decodeIfPresent(Int.self, forKey: .blockedItems) ?? 0,
            sightingCount: try container.decodeIfPresent(Int.self, forKey: .sightingCount),
            attempt: try container.decodeIfPresent(String.self, forKey: .attempt),
            branch: try container.decodeIfPresent(String.self, forKey: .branch),
            acceptance: try container.decodeIfPresent([QueueItem.Disposition].self, forKey: .acceptance) ?? [],
            builtDependencies: try container.decodeIfPresent([String].self, forKey: .builtDependencies) ?? [],
            pullRequest: try container.decodeIfPresent(Int.self, forKey: .pullRequest))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(subject, forKey: .subject)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(repository, forKey: .repository)
        try container.encodeIfPresent(at.map(ISO8601Text.text), forKey: .at)
        try container.encode(reason, forKey: .reason)
        try container.encodeIfPresent(lastOutput, forKey: .lastOutput)
        try container.encodeIfPresent(snapshotDiff, forKey: .snapshotDiff)
        try container.encode(blockedItems, forKey: .blockedItems)
        try container.encodeIfPresent(sightingCount, forKey: .sightingCount)
        try container.encodeIfPresent(attempt, forKey: .attempt)
        try container.encodeIfPresent(branch, forKey: .branch)
        if !acceptance.isEmpty { try container.encode(acceptance, forKey: .acceptance) }
        if !builtDependencies.isEmpty { try container.encode(builtDependencies, forKey: .builtDependencies) }
        try container.encodeIfPresent(pullRequest, forKey: .pullRequest)
    }

    /// Where the request is handled (S-142), from the workspace design's intervention table.
    public var target: InboxTarget {
        InboxTarget(surface: kind.surface, request: id, project: repository, subject: subject, attempt: attempt)
    }

    /// Whether the request offers `action` (S-142). Only these are drawn, and the service refuses
    /// any other, so a submission made against an older kind of the same request is refused.
    public func offers(_ action: InboxAction) -> Bool {
        switch (kind, action) {
        case (.deferredDecision, .answer): repository != nil
        // A local discussion (S-145) about the question; the service also checks it has no options.
        case (.deferredDecision, .discuss), (.deferredDecision, .stopDiscussion): repository != nil
        case (.improvementCandidate, .acceptCandidate), (.improvementCandidate, .dropCandidate): true
        // A built result (S-146): only what the project's policy allows, and acceptance only while no
        // built dependency would refuse its landing.
        case (.built, .acceptResult):
            repository != nil && id == "item:\(subject)" && acceptance.contains(.accept) && builtDependencies.isEmpty
        case (.built, .returnResult):
            repository != nil && id == "item:\(subject)" && acceptance.contains(.return)
        // Requeue, retier and drop act on the queue row, and resolve a stop or a limit. A built or
        // merge-bound result is not resolved by them: its next step is on its own surface.
        case (.runawayStop, .requeue), (.runawayStop, .retier), (.runawayStop, .drop),
             (.handoffLimit, .requeue), (.handoffLimit, .retier), (.handoffLimit, .drop),
             (.tierFailure, .requeue), (.tierFailure, .retier), (.tierFailure, .drop):
            repository != nil && id == "item:\(subject)"
        default: false
        }
    }
}

extension InboxItem.Kind {
    /// The surface that owns the request's next step (S-142).
    public var surface: InboxTarget.Surface {
        switch self {
        case .deferredDecision: .question
        case .gateDigest: .runReview
        case .built: .result
        case .runawayStop: .stoppedAttempt
        case .handoffLimit: .handoffHistory
        case .tierFailure: .item
        case .failedCanary: .toolHealth
        case .improvementCandidate: .improvements
        // Since S-146 a merge-bound result opens its attempt in Results, beside the built ones.
        case .awaitingMerge: .result
        }
    }
}

/// One request's way to the surface that handles it (S-142): which surface, and the request,
/// project, subject and attempt it opens there, so the surface shows the same request.
public struct InboxTarget: Equatable, Hashable, Sendable {
    public enum Surface: String, CaseIterable, Sendable {
        /// Decisions → Question. Answered in the Inbox until Decisions opens the same record.
        case question
        /// Sessions → Run review.
        case runReview
        /// Projects → Result: the attempt awaiting acceptance or a merge (S-146).
        case result
        /// Sessions → Stopped attempt.
        case stoppedAttempt
        /// Sessions → Hand-off history.
        case handoffHistory
        /// Projects → Item.
        case item
        /// Configuration → Tool health.
        case toolHealth
        /// Inbox → Improvements: handled where it is listed.
        case improvements
        /// Projects → Landing.
        case landing

        /// Whether the request is handled in the Inbox itself rather than elsewhere.
        public var isInbox: Bool { self == .question || self == .improvements }
    }

    public let surface: Surface
    /// The Inbox entry's id: the same request across refreshes, the menu and the sidebar.
    public let request: String
    /// The repository, or nil for a request about no project.
    public let project: String?
    /// The queue key, run, decision or provider the request names.
    public let subject: String
    /// The execution, when the request's source names one.
    public let attempt: String?

    public init(surface: Surface, request: String, project: String?, subject: String, attempt: String?) {
        self.surface = surface
        self.request = request
        self.project = project
        self.subject = subject
        self.attempt = attempt
    }
}
