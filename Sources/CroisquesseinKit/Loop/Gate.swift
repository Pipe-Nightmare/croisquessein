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
