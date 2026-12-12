import Foundation

/// Actions submitted by the person at the Mac. The entry id identifies the exact inbox request.
public enum InboxAction: Codable, Equatable, Sendable {
    case answer(String)
    case requeue
    case retier(Int)
    case drop
}

public enum InboxActionStatus: Codable, Equatable, Sendable {
    case answering
    case waitingForDecisionSource
    case uncertain(String)
    case refused(String)
}

public enum InboxActionError: Error, Equatable, CustomStringConvertible {
    case staleEntry
    case missingRuling
    case decisionToolNotSet
    case invalidDecisionTool
    case alreadySubmitted
    case command(CommandFailure)

    public var description: String {
        switch self {
        case .staleEntry: "The current work source does not list this entry."
        case .missingRuling: "Enter the ruling before answering."
        case .decisionToolNotSet: "Set the decision tool command in Settings."
        case .invalidDecisionTool: "Use {repository}, {decision}, and {ruling} once each as separate command arguments."
        case .alreadySubmitted: "An answer was already sent. Wait for the decisions source to confirm it."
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

    public init(inbox: Inbox, tool: DecisionToolAdapter, clock: any CroisquesseinClock = SystemClock()) {
        self.inbox = inbox
        self.tool = tool
        self.clock = clock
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
        let entries = try await inbox.state(queue: queue).entries
        guard let entry = entries.first(where: { $0.id == entryID }), let repository = entry.repository else {
            throw InboxActionError.staleEntry
        }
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
            try await inbox.store.beginInboxAnswer(entry, at: clock.now)
            switch await tool.run(invocation) {
            case .success:
                try await inbox.store.finishInboxAnswer(entry, at: clock.now)
                return .waitingForDecisionSource
            case .failure(let problem):
                let failure = CommandFailure(at: clock.now, problem: problem)
                try await inbox.store.failInboxAnswer(entry, failure: failure)
                throw InboxActionError.command(failure)
            }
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
    fileprivate func beginInboxAnswer(_ entry: InboxItem, at: Date) throws {
        let record = InboxAnswerRecord(entry: entry, phase: .starting, at: at)
        let inserted = try open().query(
            "INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT (key) DO NOTHING RETURNING key",
            [.text(record.key), .text(try record.text())])
        guard !inserted.isEmpty else { throw InboxActionError.alreadySubmitted }
    }

    fileprivate func finishInboxAnswer(_ entry: InboxItem, at: Date) throws {
        let record = InboxAnswerRecord(entry: entry, phase: .submitted, at: at)
        try inboxTransaction {
            try setSetting(record.text(), for: record.key)
            try recordDecision(Decision(
                at: at, run: "inbox", item: entry.subject, repository: entry.repository ?? "", kind: .outcome,
                account: nil, reason: "ruling sent by the person at the Mac"))
        }
    }

    fileprivate func failInboxAnswer(_ entry: InboxItem, failure: CommandFailure) throws {
        let record = InboxAnswerRecord(entry: entry, phase: .uncertain(failure.description), at: failure.at)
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
        var actionStatus: [String: InboxActionStatus] = [:]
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
                try setSetting(record.text(), for: record.key)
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
        return InboxState(entries: entries, actionStatus: actionStatus)
    }

    fileprivate func applyInboxAction(_ action: InboxAction, to row: QueueItem, at: Date) throws {
        try inboxTransaction {
            let old = try itemOverride(item: row.id, repository: row.repository)
            var override = old
            let kind: Decision.Kind
            let reason: String
            switch action {
            case .answer:
                throw InboxActionError.staleEntry
            case .requeue:
                override.parked = false
                try open().query("DELETE FROM parked WHERE item = ?", [.text(row.id)])
                try requeueInboxOutcome(row, at: at)
                kind = .unpark
                reason = "requeued by the person at the Mac"
            case .retier(let tier):
                guard QueueItem.Tier.allowed.contains(tier) else { throw OverrideError.badTier(tier) }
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

    private func requeueInboxOutcome(_ row: QueueItem, at: Date) throws {
        guard let current = try latestOutcome(item: row.id), current.step == .parked,
              current.reason.hasPrefix(ResumePolicy.handoffLimitReason + ":") else { return }
        let action = OutcomeAction(item: row.id, outcome: nil, step: .requeued,
                                   reason: "requeued by the person at the Mac", repository: row.repository, at: at)
        try insertOutcome(action)
    }

    private func inboxTransaction(_ body: () throws -> Void) throws {
        let connection = try open()
        try connection.execute("BEGIN IMMEDIATE")
        do {
            try body()
            try connection.execute("COMMIT")
        } catch {
            try? connection.execute("ROLLBACK")
            throw error
        }
    }
}
