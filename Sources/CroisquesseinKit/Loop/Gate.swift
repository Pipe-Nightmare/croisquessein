import Foundation

/// The owner of a checkpoint decides whether a run waits for a response.
public enum RunMode: String, Codable, Sendable {
    case attended, unattended
}

/// One action a run proposes, or one whose next step belongs to the maintainer.
public struct GateRow: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var repository: String
    public var nextAction: String?

    public init(id: String, title: String, repository: String, nextAction: String? = nil) {
        self.id = id
        self.title = title
        self.repository = repository
        self.nextAction = nextAction
    }

    init(_ item: QueueItem, nextAction: String? = nil) {
        self.init(id: item.id, title: item.title, repository: item.repository, nextAction: nextAction)
    }
}

/// An attended run's proposed plan, shown together before any work is dispatched.
public struct RunGate: Codable, Equatable, Sendable {
    public var decisions: [OwedDecision]
    public var maintainerRows: [GateRow]
    public var plan: [GateRow]
    public var bound: RunBound

    public init(decisions: [OwedDecision], maintainerRows: [GateRow], plan: [GateRow], bound: RunBound) {
        self.decisions = decisions
        self.maintainerRows = maintainerRows
        self.plan = plan
        self.bound = bound
    }
}

/// One question for the maintainer. Its number protects a later sheet from a stale answer.
public struct RunCheckpoint: Codable, Equatable, Sendable {
    public enum Content: Codable, Equatable, Sendable {
        case gate(RunGate)
        case digest(MilestoneDigest)
    }

    public enum Answer: String, Codable, Sendable {
        case proceed = "continue"
        case replan = "re-plan"
        case stop
    }

    public let number: Int
    public let content: Content

    public init(number: Int, content: Content) {
        self.number = number
        self.content = content
    }

    public var answers: [Answer] {
        switch content {
        case .gate: [.proceed, .stop]
        case .digest: [.proceed, .replan, .stop]
        }
    }
}

public enum RunCheckpointError: Error {
    /// The caller must respond through the checkpoint API before driving an attended run again.
    case answerRequired(RunCheckpoint)
    /// Another caller is currently stepping this run.
    case boundaryInProgress
}

/// The run review a person answers (S-148): an attended run's open checkpoint, named by its run
/// and number so the Inbox and Sessions open the same one and an answer meant for it can never
/// settle a later one. An unattended run never waits on a review: its milestones are logged and
/// reach the person by the notification settings, as Inbox digests.
public struct GateReview: Equatable, Identifiable, Sendable {
    public let run: String
    public let number: Int
    public let content: RunCheckpoint.Content

    public init(run: String, number: Int, content: RunCheckpoint.Content) {
        self.run = run
        self.number = number
        self.content = content
    }

    public var id: String { Self.id(run: run, number: number) }

    public static func id(run: String, number: Int) -> String { "review:\(run):\(number)" }

    /// True for the gate before item one; false for a milestone.
    public var beforeFirstItem: Bool {
        if case .gate = content { return true }
        return false
    }

    /// Continue and Stop at the gate; Continue, Replan and Stop at a milestone.
    public var answers: [RunCheckpoint.Answer] {
        RunCheckpoint(number: number, content: content).answers
    }

    /// The review the hosted run waits on, or nil: none open, the run ended or is stopping, or
    /// the run is unattended and so never waits.
    public static func pending(in run: HostedRunState?, checkpoint: RunCheckpoint?) -> GateReview? {
        guard let run, run.running, !run.stopping, let name = run.run, let checkpoint,
              run.request?.mode != .unattended else { return nil }
        return GateReview(run: name, number: checkpoint.number, content: checkpoint.content)
    }

    /// Whether an answer to this review may release `open`: the same run at the same number.
    /// An answer read from an earlier review never releases a later gate.
    public func settles(_ open: GateReview?) -> Bool {
        open.map { $0.run == run && $0.number == number } ?? false
    }

    /// This review as an Inbox request, opening the run's review in Sessions.
    public var inboxEntry: InboxItem {
        let reason: String
        switch content {
        case .gate(let gate):
            reason = "Review #\(number): the plan of \(gate.plan.count) items waits for your answer before item one."
        case .digest(let digest):
            reason = "Review #\(number): a milestone after \(digest.taken) items waits for your answer."
        }
        return InboxItem(id: id, kind: .gateDigest, subject: run, reason: reason)
    }
}

extension CroisquesseinSnapshot {
    /// The review the hosted run waits on, if any (S-148).
    public var pendingReview: GateReview? { GateReview.pending(in: hostedRun, checkpoint: runCheckpoint) }

    /// This snapshot with its pending review listed once at the top of the Inbox, so the Inbox
    /// and Sessions open the same review.
    public func listingPendingReview() -> CroisquesseinSnapshot {
        guard let review = pendingReview, !inbox.entries.contains(where: { $0.id == review.id }) else { return self }
        var listed = self
        listed.inbox = InboxState(
            entries: [review.inboxEntry] + inbox.entries, actionStatus: inbox.actionStatus,
            answered: inbox.answered, discussions: inbox.discussions)
        return listed
    }
}
