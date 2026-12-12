import Foundation

public struct FiledImprovement: Codable, Equatable, Sendable {
    public let fingerprint: String
    public let rowID: String
    public let repository: String?
    public let filedAt: Date

    func matches(id: String, repository: String) -> Bool {
        rowID == id && (self.repository == nil || self.repository == repository)
    }
}

extension ImprovementCandidate {
    // Including the opening time makes an action on a stale, previously dropped card fail.
    var inboxID: String { "improvement:\(raisedAt.formatted(.iso8601)):\(fingerprint.key)" }
}

extension Store {
    public func filedImprovements() throws -> [FiledImprovement] {
        try open().query("""
            SELECT fingerprint, row_id, repository, filed_at FROM filed_improvements
            ORDER BY filed_at, fingerprint
            """).compactMap { row in
                guard case .text(let fingerprint) = row[0], case .text(let rowID) = row[1],
                      case .integer(let seconds) = row[3] else { return nil }
                let repository: String? = if case .text(let value) = row[2] { value } else { nil }
                return FiledImprovement(fingerprint: fingerprint, rowID: rowID, repository: repository,
                                        filedAt: Date(timeIntervalSince1970: TimeInterval(seconds)))
            }
    }

    func candidateActionStatuses() throws -> [String: InboxActionStatus] {
        let decoder = JSONDecoder()
        let rows = try open().query("""
            SELECT record, action_status FROM improvement_candidates
            WHERE record IS NOT NULL AND action_status IS NOT NULL AND muted_until IS NULL
            """)
        var statuses: [String: InboxActionStatus] = [:]
        for row in rows {
            guard case .text(let record) = row[0], case .text(let status) = row[1] else { continue }
            let candidate = try decoder.decode(ImprovementCandidate.self, from: Data(record.utf8))
            statuses[candidate.inboxID] = try decoder.decode(InboxActionStatus.self, from: Data(status.utf8))
        }
        return statuses
    }

    func beginFilingCandidate(entryID: String) throws
        -> (candidate: ImprovementCandidate, request: FilingRequest, command: String)
    {
        try inboxTransaction {
            let candidate = try actionableCandidate(entryID: entryID)
            let command = try improvementSettings().filingCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty else { throw InboxActionError.filingCommandNotSet }
            try setFilingStatus(.filing, for: candidate)
            return (candidate, FilingRequest(candidate), command)
        }
    }

    func finishFilingCandidate(
        _ candidate: ImprovementCandidate, request: FilingRequest, rowID: String, at: Date,
        queue: QueueState = QueueState()
    ) throws {
        try inboxTransaction {
            try open().query("""
                INSERT INTO filed_improvements (fingerprint, row_id, repository, filed_at) VALUES (?, ?, ?, ?)
                """, [.text(candidate.fingerprint.key), .text(rowID), request.repository.map(SQLValue.text) ?? .null,
                      .integer(Int64(at.timeIntervalSince1970.rounded(.down)))])
            try recordImprovementBaseline(candidate, at: at, queue: queue)
            try open().query("""
                UPDATE improvement_candidates SET record = NULL, action_status = NULL WHERE fingerprint = ?
                """, [.text(candidate.fingerprint.key)])
            try recordDecision(Decision(
                at: at, run: "inbox", item: rowID, repository: request.repository ?? "", kind: .outcome, account: nil,
                reason: "improvement accepted by the person at the Mac"))
        }
    }

    func failFilingCandidate(_ candidate: ImprovementCandidate, failure: CommandFailure) throws {
        let status: InboxActionStatus = switch failure.problem {
        case .couldNotStart, .exited: .refused(failure.description)
        case .signalled, .timedOut, .unreadable: .uncertain(failure.description)
        }
        try setFilingStatus(status, for: candidate)
    }

    func dropCandidate(entryID: String, reason: String, at: Date) throws {
        try inboxTransaction {
            let candidate = try actionableCandidate(entryID: entryID)
            let days = max(1, try improvementSettings().muteDays)
            let seconds = (at.timeIntervalSince1970 + Double(days) * 86_400).rounded(.up)
            let expiry = Int64(exactly: seconds) ?? Int64.max
            try open().query("""
                UPDATE improvement_candidates SET record = NULL, muted_until = ?, drop_reason = ?, action_status = NULL
                WHERE fingerprint = ?
                """, [.integer(expiry), .text(reason), .text(candidate.fingerprint.key)])
            try recordDecision(Decision(
                at: at, run: "inbox", item: candidate.fingerprint.key, repository: FilingRequest(candidate).repository ?? "",
                kind: .outcome, account: nil, reason: "improvement dropped by the person at the Mac: \(reason)"))
        }
    }

    private func actionableCandidate(entryID: String) throws -> ImprovementCandidate {
        guard let candidate = try improvementCandidates().first(where: { $0.inboxID == entryID }) else {
            throw InboxActionError.staleEntry
        }
        switch try candidateActionStatuses()[entryID] {
        case .filing, .uncertain: throw InboxActionError.filingAlreadySubmitted
        default: return candidate
        }
    }

    private func setFilingStatus(_ status: InboxActionStatus, for candidate: ImprovementCandidate) throws {
        let text = String(decoding: try JSONEncoder().encode(status), as: UTF8.self)
        try open().query("UPDATE improvement_candidates SET action_status = ? WHERE fingerprint = ?",
                         [.text(text), .text(candidate.fingerprint.key)])
    }
}
