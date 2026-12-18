import Foundation

/// The decision log as views read it (S-36): every decision S-34's `DecisionLog` recorded, in the
/// order logged, each with its reason verbatim. Nothing here rewrites a reason.
public struct DecisionsState: Codable, Equatable, Sendable {
    /// Every decision, oldest first, as logged.
    public var decisions: [LoggedDecision]

    public init(decisions: [LoggedDecision] = []) {
        self.decisions = decisions
    }

    /// The log as the store or a run folder holds it.
    public init(_ decisions: [Decision]) {
        self.init(decisions: decisions.map(LoggedDecision.init))
    }

    private enum CodingKeys: String, CodingKey {
        case decisions
    }

    /// Absent `decisions`: none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        decisions = try container.decodeIfPresent([LoggedDecision].self, forKey: .decisions) ?? []
    }
}

extension ResultHistory {
    /// The stored attempt a logged decision belongs to (S-150), by what the decision does:
    ///
    /// - a dispatch or resume starts one: the oldest attempt at its item in its run that had not
    ///   ended when it was made, so a resume names the attempt it began, never the one it replaced;
    /// - an outcome follows one: the newest attempt at its item in its run that had ended by then,
    ///   or, outside any run's attempts, the newest at the item that had ended by then;
    /// - a wait, tier change, park or unpark names the attempt running at that moment in its run;
    /// - a run's stop names none.
    ///
    /// Nil when the store holds no such attempt, which a view says rather than guessing.
    public func attempt(for decision: LoggedDecision) -> ItemResult? {
        let repository = decision.repository.isEmpty ? nil : decision.repository
        // Oldest first, so "the oldest not yet ended" and "the newest ended" read directly.
        let attempts = Array(results(item: decision.item, repository: repository).reversed())
        let inRun = attempts.filter { $0.run == decision.run }
        switch decision.kind {
        case .dispatch, .resume:
            return inRun.first { $0.endedAt >= decision.at }
        case .outcome:
            return inRun.last { $0.endedAt <= decision.at } ?? attempts.last { $0.endedAt <= decision.at }
        case .wait, .tierChange, .park, .unpark:
            return inRun.first { $0.startedAt <= decision.at && decision.at <= $0.endedAt }
        case .stop:
            return nil
        }
    }
}

/// One logged decision as a state file writes it: its time as ISO 8601 text, and its reason
/// exactly as `DecisionLog` stored it.
public struct LoggedDecision: Codable, Equatable, Sendable {
    public var at: Date
    /// The run folder's name, such as `run-20261210T120000Z`.
    public var run: String
    public var item: String
    public var repository: String
    public var kind: Decision.Kind
    /// The account the item went to; nil for a decision that sent it nowhere.
    public var account: Provider?
    public var reason: String

    public init(
        at: Date, run: String, item: String, repository: String, kind: Decision.Kind = .dispatch,
        account: Provider?, reason: String
    ) {
        self.at = at
        self.run = run
        self.item = item
        self.repository = repository
        self.kind = kind
        self.account = account
        self.reason = reason
    }

    public init(_ decision: Decision) {
        self.init(
            at: decision.at, run: decision.run, item: decision.item, repository: decision.repository,
            kind: decision.kind, account: decision.account, reason: decision.reason)
    }

    private enum CodingKeys: String, CodingKey {
        case at, run, item, repository, kind, account, reason
    }

    /// `kind` absent: a dispatch, as S-34 logged only those.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        at = try ISO8601Text.date(try container.decode(String.self, forKey: .at), key: CodingKeys.at, in: container)
        run = try container.decode(String.self, forKey: .run)
        item = try container.decode(String.self, forKey: .item)
        repository = try container.decode(String.self, forKey: .repository)
        kind = try container.decodeIfPresent(Decision.Kind.self, forKey: .kind) ?? .dispatch
        account = try container.decodeIfPresent(Provider.self, forKey: .account)
        reason = try container.decode(String.self, forKey: .reason)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ISO8601Text.text(at), forKey: .at)
        try container.encode(run, forKey: .run)
        try container.encode(item, forKey: .item)
        try container.encode(repository, forKey: .repository)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(account, forKey: .account)
        try container.encode(reason, forKey: .reason)
    }
}
