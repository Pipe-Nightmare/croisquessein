import Foundation

/// Actions submitted by the person at the Mac. The entry id identifies the exact inbox request.
public enum InboxAction: Codable, Equatable, Sendable {
    case answer(String)
    case requeue
    case retier(Int)
    case drop
    case acceptCandidate
    case dropCandidate(String)
    /// Says this to the question's local discussion (S-145): starts it, or reopens its conversation.
    /// Never an answer: nothing reaches the decision tool and no work is unblocked.
    case discuss(String)
    /// Stops the discussion's reply on its way (S-145). The question stays open.
    case stopDiscussion
    /// Accepts a built result where its project's policy allows it (S-146): the item goes back to
    /// the queue so the next worker lands its branch.
    case acceptResult
    /// Returns a built result where its project's policy allows it (S-146), saying why: the item goes
    /// back to the queue for another attempt.
    case returnResult(String)
}

public enum InboxActionStatus: Codable, Equatable, Sendable {
    case answering
    case filing
    case waitingForDecisionSource
    case uncertain(String)
    case refused(String)
}

public enum InboxActionError: Error, Equatable, CustomStringConvertible {
    case staleEntry
    /// The request is listed, but does not offer the action now (S-142): it was submitted against
    /// an older kind of the same request, or the request never offered it.
    case notOffered
    case missingRuling
    case decisionToolNotSet
    case invalidDecisionTool
    case alreadySubmitted
    case filingCommandNotSet
    case missingDropReason
    case filingAlreadySubmitted
    /// A discussion turn with nothing said (S-145).
    case missingPrompt
    /// A reply to this question's discussion is still on its way (S-145).
    case discussionUnderway
    /// The project's policy does not let the Mac take this disposition on the built result (S-146).
    case notAllowedByPolicy
    /// A built result waits on these built items, not yet landed (S-146), so its landing would be refused.
    case acceptanceBlocked([String])
    /// A return with nothing said about why (S-146).
    case missingReturnReason
    /// A retier to the tier the item already has (S-146).
    case sameTier
    case command(CommandFailure)

    public var description: String {
        switch self {
        case .staleEntry: "The current work source does not list this entry."
        case .notOffered: "This request no longer offers that action."
        case .missingRuling: "Enter the ruling before answering."
        case .decisionToolNotSet: "Set the decision tool command in Settings."
        case .invalidDecisionTool: "Use {repository}, {decision}, and {ruling} once each as separate command arguments."
        case .alreadySubmitted: "An answer was already sent. Wait for the decisions source to confirm it."
        case .filingCommandNotSet: "Set the filing command in Improvements settings."
        case .missingDropReason: "Enter a reason to drop the improvement candidate."
        case .filingAlreadySubmitted: "The filing command was already submitted for this candidate."
        case .missingPrompt: "Write what you want to ask first."
        case .discussionUnderway: "A reply is still on its way. Wait for it or stop it first."
        case .notAllowedByPolicy: "This project's policy leaves that to its repository owner. The request stays open."
        case .acceptanceBlocked(let items):
            "Accepting waits on \(items.joined(separator: ", ")), built and not landed. The request stays open."
        case .missingReturnReason: "Say why the result goes back before returning it."
        case .sameTier: "The item already has that tier."
        case .command(let failure): failure.description
        }
    }
}

/// Runs the action against a current source snapshot. Repository files are the responsibility of
/// the configured decision tool. Item actions change the local store and decision log together.
public struct InboxActions: Sendable {
    public let inbox: Inbox
    private let tool: DecisionToolAdapter
    private let clock: any CroisquesseinClock
    private let filing: any FilingAdapter

    public init(
        inbox: Inbox, tool: DecisionToolAdapter, clock: any CroisquesseinClock = SystemClock(),
        filing: (any FilingAdapter)? = nil
    ) {
        self.inbox = inbox
        self.tool = tool
        self.clock = clock
        self.filing = filing ?? CommandFilingAdapter(command: tool.command)
    }

    /// A successful command stays visible until a fresh decisions read confirms its absence.
    public func state(queue: QueueState, digests: [Inbox.Digest] = []) async throws -> InboxState {
        let current = try await inbox.state(queue: queue, digests: digests)
        return try await inbox.store.inboxAnswerState(current, queue: queue)
    }

    @discardableResult
    public func perform(
        _ action: InboxAction, entryID: String, queue: QueueState, settings: WorkSourceSettings
    ) async throws -> InboxActionStatus? {
        switch action {
        case .acceptCandidate:
            let filing = try await inbox.store.beginFilingCandidate(entryID: entryID)
            switch await self.filing.file(filing.request, command: filing.command) {
            case .success(let rowID):
                try await inbox.store.finishFilingCandidate(
                    filing.candidate, request: filing.request, rowID: rowID, at: clock.now, queue: queue)
            case .failure(let problem):
                let failure = CommandFailure(at: clock.now, problem: problem)
                try await inbox.store.failFilingCandidate(filing.candidate, failure: failure)
                throw InboxActionError.command(failure)
            }
            return nil
        case .dropCandidate(let reason):
            let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reason.isEmpty else { throw InboxActionError.missingDropReason }
            try await inbox.store.dropCandidate(entryID: entryID, reason: reason, at: clock.now)
            return nil
        case .answer, .requeue, .retier, .drop, .acceptResult, .returnResult: break
        case .discuss, .stopDiscussion:
            // The service's discussions own these (S-145); here they would answer nothing.
            throw InboxActionError.notOffered
        }

        let entries = try await inbox.state(queue: queue).entries
        guard let entry = entries.first(where: { $0.id == entryID }), let repository = entry.repository else {
            throw InboxActionError.staleEntry
        }
        if entry.kind == .built {
            // Why a built result's disposition is refused, in its own words (S-146): missing
            // authority first, then a dependency that would refuse its landing.
            switch action {
            case .acceptResult where !entry.acceptance.contains(.accept),
                 .returnResult where !entry.acceptance.contains(.return):
                throw InboxActionError.notAllowedByPolicy
            case .acceptResult where !entry.builtDependencies.isEmpty:
                throw InboxActionError.acceptanceBlocked(entry.builtDependencies)
            default: break
            }
        }
        guard entry.offers(action) else { throw InboxActionError.notOffered }
        switch action {
        case .answer(let ruling):
            guard entry.kind == .deferredDecision, queue.decisionsRead.status == .fresh else {
                throw InboxActionError.staleEntry
            }
            guard !ruling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw InboxActionError.missingRuling
            }
            let invocation = try tool.invocation(
                template: settings.decisionToolCommand, repository: repository, decision: entry.subject, ruling: ruling)
            // The question and the ruling are kept with the claim (S-144), so the answer outlives the
            // request once its source confirms it, across restarts.
            let record = try await inbox.store.beginInboxAnswer(
                entry, ruling: ruling, question: queue.owedDecision(for: entry.id), at: clock.now)
            switch await tool.run(invocation) {
            case .success:
                try await inbox.store.finishInboxAnswer(record, at: clock.now)
                return .waitingForDecisionSource
            case .failure(let problem):
                let failure = CommandFailure(at: clock.now, problem: problem)
                try await inbox.store.failInboxAnswer(record, failure: failure)
                throw InboxActionError.command(failure)
            }
        case .acceptCandidate, .dropCandidate, .discuss, .stopDiscussion:
            throw InboxActionError.staleEntry
        case .acceptResult, .returnResult:
            var reason = "accepted by the person at the Mac; the next worker lands its branch"
            if case .returnResult(let why) = action {
                let why = why.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !why.isEmpty else { throw InboxActionError.missingReturnReason }
                reason = "returned by the person at the Mac: \(why)"
            }
            try await inbox.store.resolveBuiltResult(entry, reason: reason, at: clock.now)
            return nil
        case .requeue, .retier, .drop:
            guard entry.id == "item:\(entry.subject)",
                  let row = queue.items.first(where: { $0.id == entry.subject && $0.repository == repository }) else {
                throw InboxActionError.staleEntry
            }
            try await inbox.store.applyInboxAction(action, to: row, at: clock.now)
            return nil
        }
    }
}

private struct InboxAnswerRecord: Codable {
    let entry: InboxItem
    var phase: Phase
    var at: Date
    /// The ruling sent (S-144). Nil in a claim made before S-144, which confirms without a record.
    var ruling: String?
    /// The question as the source asked it when answered (S-144), or nil without a description.
    var question: OwedDecision?
    /// When the person sent the ruling (S-144); `at` moves on with each phase.
    var answeredAt: Date?

    enum Phase: Codable {
        case starting, submitted, confirmed, uncertain(String)
    }

    static let prefix = "inbox.answer:"
    var key: String { Self.prefix + entry.id }

    func text() throws -> String {
        String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    }
}

extension Store {
    fileprivate func beginInboxAnswer(
        _ entry: InboxItem, ruling: String, question: OwedDecision?, at: Date
    ) throws -> InboxAnswerRecord {
        let record = InboxAnswerRecord(
            entry: entry, phase: .starting, at: at, ruling: ruling, question: question, answeredAt: at)
        let inserted = try open().query(
            "INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT (key) DO NOTHING RETURNING key",
            [.text(record.key), .text(try record.text())])
        guard !inserted.isEmpty else { throw InboxActionError.alreadySubmitted }
        return record
    }

    fileprivate func finishInboxAnswer(_ started: InboxAnswerRecord, at: Date) throws {
        var record = started
        record.phase = .submitted
        record.at = at
        let entry = record.entry
        try inboxTransaction {
            try setSetting(record.text(), for: record.key)
            try recordDecision(Decision(
                at: at, run: "inbox", item: entry.subject, repository: entry.repository ?? "", kind: .outcome,
                account: nil, reason: "ruling sent by the person at the Mac"))
        }
    }

    fileprivate func failInboxAnswer(_ started: InboxAnswerRecord, failure: CommandFailure) throws {
        var record = started
        record.phase = .uncertain(failure.description)
        record.at = failure.at
        let entry = record.entry
        try inboxTransaction {
            switch failure.problem {
            case .couldNotStart, .exited: try setSetting(nil, for: record.key)
            case .signalled, .timedOut, .unreadable: try setSetting(record.text(), for: record.key)
            }
            try recordDecision(Decision(
                at: failure.at, run: "inbox", item: entry.subject, repository: entry.repository ?? "", kind: .outcome,
                account: nil, reason: "ruling attempt by the person at the Mac did not succeed"))
        }
    }

    fileprivate func inboxAnswerState(_ current: InboxState, queue: QueueState) throws -> InboxState {
        var entries = current.entries
        var actionStatus = current.actionStatus
        let present = Set(entries.map(\.id))
        let rows = try open().query(
            "SELECT value FROM settings WHERE key LIKE ?", [.text(InboxAnswerRecord.prefix + "%")])
        for row in rows {
            guard case .text(let text) = row.first else { continue }
            var record = try JSONDecoder().decode(InboxAnswerRecord.self, from: Data(text.utf8))
            let id = record.entry.id
            let omitted = !present.contains(id)
            let confirmed = omitted && queue.decisionsRead.status == .fresh
                && queue.decisionsRead.readAt.map { $0 >= record.at } == true
                && !queue.refusedDecisions.contains { $0.id == nil || $0.id == record.entry.subject }
            if case .confirmed = record.phase {
                if !omitted { actionStatus[id] = .waitingForDecisionSource }
                continue
            }
            if confirmed {
                record.phase = .confirmed
                try inboxTransaction {
                    try setSetting(record.text(), for: record.key)
                    if let ruling = record.ruling, let readAt = queue.decisionsRead.readAt {
                        try recordAnswered(AnsweredQuestion(
                            entry: record.entry, question: record.question, ruling: ruling,
                            answeredAt: record.answeredAt ?? record.at, confirmedAt: readAt))
                    }
                }
                continue
            }
            switch record.phase {
            case .starting:
                actionStatus[id] = .answering
            case .submitted, .uncertain:
                if case .uncertain(let reason) = record.phase {
                    actionStatus[id] = .uncertain(reason)
                } else {
                    actionStatus[id] = .waitingForDecisionSource
                }
            case .confirmed:
                continue
            }
            if omitted { entries.append(record.entry) }
        }
        return InboxState(entries: entries, actionStatus: actionStatus, answered: try answeredQuestions())
    }

    /// Keeps a confirmed answer (S-144). Confirming the same answer again changes nothing.
    private func recordAnswered(_ answered: AnsweredQuestion) throws {
        let text = String(decoding: try JSONEncoder().encode(answered), as: UTF8.self)
        try open().query("""
            INSERT INTO answered_questions (entry, answered_at, confirmed_at, record) VALUES (?, ?, ?, ?)
            ON CONFLICT (entry, answered_at) DO NOTHING
            """, [.text(answered.entry.id), .integer(Int64(answered.answeredAt.timeIntervalSince1970)),
                  .integer(Int64(answered.confirmedAt.timeIntervalSince1970)), .text(text)])
    }

    /// The confirmed answers (S-144), the most recently confirmed first, at most
    /// `answeredLimit` of them. A record this build cannot read is left out, never fatal.
    func answeredQuestions() throws -> [AnsweredQuestion] {
        let rows = try open().query(
            "SELECT record FROM answered_questions ORDER BY confirmed_at DESC, entry LIMIT ?",
            [.integer(Int64(Self.answeredLimit))])
        return rows.compactMap { row in
            guard case .text(let text) = row.first else { return nil }
            return try? JSONDecoder().decode(AnsweredQuestion.self, from: Data(text.utf8))
        }
    }

    /// How many confirmed answers the snapshot carries (S-144).
    static let answeredLimit = 200

    fileprivate func applyInboxAction(_ action: InboxAction, to row: QueueItem, at: Date) throws {
        try inboxTransaction {
            let old = try itemOverride(item: row.id, repository: row.repository)
            var override = old
            let kind: Decision.Kind
            let reason: String
            switch action {
            case .answer, .acceptCandidate, .dropCandidate, .discuss, .stopDiscussion, .acceptResult, .returnResult:
                throw InboxActionError.staleEntry
            case .requeue:
                override.parked = false
                try open().query("DELETE FROM parked WHERE item = ?", [.text(row.id)])
                try requeueInboxOutcome(row, at: at)
                kind = .unpark
                reason = "requeued by the person at the Mac"
            case .retier(let tier):
                guard QueueItem.Tier.allowed.contains(tier) else { throw OverrideError.badTier(tier) }
                // Only another tier is a change (S-146): the same one would log a move that is none.
                guard old.applied(to: row).tier != .tier(tier) else { throw InboxActionError.sameTier }
                override.tier = tier
                kind = .tierChange
                reason = "changed from \(old.applied(to: row).tier) to tier \(tier) by the person at the Mac"
            case .drop:
                override.parked = true
                kind = .park
                reason = "dropped by the person at the Mac"
            }
            try setItemOverride(override, item: row.id, repository: row.repository, at: at)
            try recordDecision(Decision(
                at: at, run: "inbox", item: row.id, repository: row.repository, kind: kind, account: nil, reason: reason,
                inputs: DecisionInputs(mode: .byHand, item: ItemInputs(old.applied(to: row), override: old))))
        }
    }

    /// Sends a built result back to the queue (S-146), accepted or returned with `reason`, in one
    /// transaction with its decision. Refused when the item's latest outcome is no longer the built
    /// result the request was read from, so a stale request changes nothing.
    fileprivate func resolveBuiltResult(_ entry: InboxItem, reason: String, at: Date) throws {
        try inboxTransaction {
            guard let built = try latestOutcome(item: entry.subject), built.step == .heldForAcceptance,
                  built.execution == entry.attempt else {
                throw InboxActionError.staleEntry
            }
            var action = OutcomeAction(
                item: built.item, outcome: built.outcome, step: .requeued, reason: reason, branch: built.branch,
                repository: built.repository ?? entry.repository, at: at)
            action.execution = built.execution
            try insertOutcome(action)
            try recordDecision(Decision(
                at: at, run: "inbox", item: built.item, repository: entry.repository ?? "", kind: .outcome,
                account: nil, reason: reason))
        }
    }

    private func requeueInboxOutcome(_ row: QueueItem, at: Date) throws {
        guard let current = try latestOutcome(item: row.id), current.step == .parked,
              current.reason.hasPrefix(ResumePolicy.handoffLimitReason + ":") else { return }
        let action = OutcomeAction(item: row.id, outcome: nil, step: .requeued,
                                   reason: "requeued by the person at the Mac", repository: row.repository, at: at)
        try insertOutcome(action)
    }

    func inboxTransaction<Result>(_ body: () throws -> Result) throws -> Result {
        let connection = try open()
        try connection.execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try connection.execute("COMMIT")
            return result
        } catch {
            try? connection.execute("ROLLBACK")
            throw error
        }
    }
}
