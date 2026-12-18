import Foundation

/// The inbox at the instant of the enclosing snapshot (S-142): each request once, by its id, ranked
/// by the work it blocks, then by age, the longest waiting first. A request with no time follows
/// the dated ones. The window's list, its sidebar badge and the menu all count these entries.
public struct InboxState: Codable, Equatable, Sendable {
    public let entries: [InboxItem]
    public let actionStatus: [String: InboxActionStatus]
    /// The human decisions whose rulings their sources confirmed (S-144), most recently confirmed
    /// first. Kept by the store apart from the live list, so they stay after the request is gone.
    public let answered: [AnsweredQuestion]
    /// The local discussions of the open questions (S-145), each attached to its request by id.
    public let discussions: [QuestionDiscussion]

    public init(
        entries: [InboxItem] = [], actionStatus: [String: InboxActionStatus] = [:], answered: [AnsweredQuestion] = [],
        discussions: [QuestionDiscussion] = []
    ) {
        let ranked = entries.sorted { left, right in
            if left.blockedItems != right.blockedItems { return left.blockedItems > right.blockedItems }
            switch (left.at, right.at) {
            case let (l?, r?) where l != r: return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            default: return left.id < right.id
            }
        }
        // A request listed twice keeps its higher-ranked listing.
        var seen: Set<String> = []
        self.entries = ranked.filter { seen.insert($0.id).inserted }
        self.actionStatus = actionStatus
        self.answered = answered.sorted { left, right in
            left.confirmedAt != right.confirmedAt ? left.confirmedAt > right.confirmedAt : left.id < right.id
        }
        self.discussions = discussions.sorted { $0.entry < $1.entry }
    }

    /// The discussion attached to the request `entryID` (S-145), or nil before anything was said.
    public func discussion(_ entryID: String) -> QuestionDiscussion? {
        discussions.first { $0.entry == entryID }
    }

    /// How many distinct requests are owed: the Inbox badge and the menu's count.
    public var count: Int { entries.count }

    private enum CodingKeys: String, CodingKey { case entries, actionStatus, answered, discussions }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            entries: try container.decodeIfPresent([InboxItem].self, forKey: .entries) ?? [],
            actionStatus: try container.decodeIfPresent([String: InboxActionStatus].self, forKey: .actionStatus) ?? [:],
            answered: try container.decodeIfPresent([AnsweredQuestion].self, forKey: .answered) ?? [],
            discussions: try container.decodeIfPresent([QuestionDiscussion].self, forKey: .discussions) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entries, forKey: .entries)
        if !actionStatus.isEmpty { try container.encode(actionStatus, forKey: .actionStatus) }
        if !answered.isEmpty { try container.encode(answered, forKey: .answered) }
        if !discussions.isEmpty { try container.encode(discussions, forKey: .discussions) }
    }
}

/// A human decision answered from Inbox or Decisions whose source confirmed the ruling (S-144):
/// the request and the question as they stood when the person answered, the ruling sent, the option
/// it chose, and the work that resumes once the project acts on it. Only a fresh decisions read
/// that stops listing the request makes one; a typed answer or a successful tool run never does.
public struct AnsweredQuestion: Codable, Equatable, Sendable, Identifiable {
    /// The request as the Inbox listed it when it was answered.
    public let entry: InboxItem
    /// The question as its source asked it, or nil when the source no longer described it.
    public let question: OwedDecision?
    /// The ruling sent to the decision tool, as sent.
    public let ruling: String
    /// The option the ruling chose, by id, or nil for a written answer.
    public let choice: String?
    /// The items that cited the decision when it was answered, each once: the work that resumes.
    public let resumes: [String]
    public let answeredAt: Date
    /// When the read that confirmed it was taken.
    public let confirmedAt: Date

    public init(
        entry: InboxItem, question: OwedDecision?, ruling: String, answeredAt: Date, confirmedAt: Date
    ) {
        self.entry = entry
        self.question = question
        self.ruling = ruling
        self.choice = question?.options.first { $0.title == ruling.trimmingCharacters(in: .whitespacesAndNewlines) }?.id
        var seen: Set<String> = []
        self.resumes = (question?.citedBy ?? []).filter { seen.insert($0).inserted }
        self.answeredAt = answeredAt
        self.confirmedAt = confirmedAt
    }

    /// One answer to one request: a decision answered again after it is asked again is another.
    public var id: String { "answered:\(entry.id)@\(Int(answeredAt.timeIntervalSince1970))" }
    /// The decision's id, such as `D-70`.
    public var decision: String { entry.subject }
    /// The project that asked it.
    public var project: String { entry.repository ?? question?.repository ?? "" }
    /// The option chosen, or nil for a written answer.
    public var chosen: OwedDecision.Option? { question?.options.first { $0.id == choice } }
    /// Whether the chosen option was the one the source recommended.
    public var choseRecommendation: Bool { choice != nil && choice == question?.recommended }

    private enum CodingKeys: String, CodingKey {
        case entry, question, ruling, choice, resumes, answeredAt, confirmedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entry = try container.decode(InboxItem.self, forKey: .entry)
        question = try container.decodeIfPresent(OwedDecision.self, forKey: .question)
        ruling = try container.decode(String.self, forKey: .ruling)
        choice = try container.decodeIfPresent(String.self, forKey: .choice)
        resumes = try container.decodeIfPresent([String].self, forKey: .resumes) ?? []
        answeredAt = try ISO8601Text.date(container.decode(String.self, forKey: .answeredAt), key: .answeredAt, in: container)
        confirmedAt = try ISO8601Text.date(
            container.decode(String.self, forKey: .confirmedAt), key: .confirmedAt, in: container)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entry, forKey: .entry)
        try container.encodeIfPresent(question, forKey: .question)
        try container.encode(ruling, forKey: .ruling)
        try container.encodeIfPresent(choice, forKey: .choice)
        try container.encode(resumes, forKey: .resumes)
        try container.encode(ISO8601Text.text(answeredAt), forKey: .answeredAt)
        try container.encode(ISO8601Text.text(confirmedAt), forKey: .confirmedAt)
    }
}

extension QueueState {
    /// The owed decision behind the Inbox request `entryID` (S-143), the one record Inbox and
    /// Decisions both read: a decision the source lists more than once is its first listing, with
    /// its question, and every item any listing cites, as the Inbox counts it (S-142). Nil when the
    /// source no longer lists it, or for a request that is not a decision.
    public func owedDecision(for entryID: String) -> OwedDecision? {
        var merged: OwedDecision?
        for decision in decisions where decision.inboxID == entryID {
            if var first = merged {
                first.citedBy += decision.citedBy.filter { !first.citedBy.contains($0) }
                merged = first
            } else {
                merged = decision
            }
        }
        return merged
    }
}
