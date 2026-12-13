import Foundation

struct InterruptedLease: Sendable {
    let id: Int64
    let item: String
    let repository: String
    let account: Provider
    let run: String
    let takenAt: Date
    let running: RunningSession?
    let captured: Bool
}

enum SessionLeaseUpdate {
    case captured(ItemLease)
    case recovered(Int64, Date)
}

extension Store {
    func recordRunningSession(_ running: RunningSession, lease: ItemLease) throws -> Int64 {
        guard case .integer(let id) = try open().query(
            "SELECT id FROM leases WHERE item = ? AND repository = ? AND run = ? AND taken_at = ? AND released_at IS NULL",
            [.text(lease.item), .text(lease.repository), .text(lease.run),
             .integer(Int64(lease.takenAt.timeIntervalSince1970))]
        ).first?.first else {
            throw StoreError.sqlite(code: 0, message: "no live lease for the session of \(lease.item)")
        }
        if let attempt = running.attempt, attempt.stage == "finish" {
            // Claim the captured implementation atomically, before starting any process.
            let json = String(decoding: try JSONEncoder().encode(running), as: UTF8.self)
            guard let previous = attempt.previous, try !open().query("""
                UPDATE running_sessions SET record = ?, captured = 0 WHERE lease_id = ? AND captured = 1
                AND json_extract(record, '$.attempt.execution') = ?
                AND json_extract(record, '$.attempt.stage') = 'implement' RETURNING lease_id
                """, [.text(json), .integer(id), .text(previous.uuidString)]).isEmpty else {
                throw GateError.unavailable
            }
        } else {
            try updateRunningSession(running, leaseID: id)
        }
        return id
    }

    func updateRunningSession(_ running: RunningSession, leaseID: Int64) throws {
        let json = String(decoding: try JSONEncoder().encode(running), as: UTF8.self)
        try open().query("""
            INSERT INTO running_sessions (lease_id, record) VALUES (?, ?)
            ON CONFLICT (lease_id) DO UPDATE SET record = excluded.record, captured = 0
            """, [.integer(leaseID), .text(json)])
    }

    func refreshRunningExecutable(_ identity: SessionProcessIdentity, lease: ItemLease) throws {
        try open().query("""
            UPDATE running_sessions SET record = json_set(record, '$.process.executable', ?)
            WHERE captured = 0 AND lease_id = (
                SELECT id FROM leases WHERE item = ? AND repository = ? AND run = ? AND taken_at = ?
                AND released_at IS NULL
            )
            AND json_extract(record, '$.process.group') = ?
            AND json_extract(record, '$.process.startedSeconds') = ?
            AND json_extract(record, '$.process.startedMicroseconds') = ?
            """, [.text(identity.executable), .text(lease.item), .text(lease.repository), .text(lease.run),
                  .integer(Int64(lease.takenAt.timeIntervalSince1970)), .integer(Int64(identity.group)),
                  .integer(Int64(identity.startedSeconds)), .integer(Int64(identity.startedMicroseconds))])
    }

    func interruptedLeases() throws -> [InterruptedLease] {
        try open().query("""
            SELECT leases.id, item, repository, account, run, taken_at, record, captured
            FROM leases LEFT JOIN running_sessions ON leases.id = running_sessions.lease_id
            WHERE released_at IS NULL ORDER BY leases.id
            """).map { row in
                guard case .integer(let id) = row[0], case .text(let item) = row[1],
                      case .text(let repository) = row[2], case .text(let provider) = row[3],
                      let account = Provider(rawValue: provider), case .text(let run) = row[4],
                      case .integer(let seconds) = row[5] else { throw CocoaError(.coderReadCorrupt) }
                var running: RunningSession?
                if case .text(let json) = row[6] {
                    running = try JSONDecoder().decode(RunningSession.self, from: Data(json.utf8))
                }
                return InterruptedLease(
                    id: id, item: item, repository: repository, account: account, run: run,
                    takenAt: Date(timeIntervalSince1970: TimeInterval(seconds)), running: running,
                    captured: row[7] == .integer(1))
            }
    }

    func releaseRecoveredLease(_ id: Int64, at: Date) throws {
        try open().query(
            "UPDATE leases SET released_at = ? WHERE id = ? AND released_at IS NULL",
            [.integer(Int64(at.timeIntervalSince1970.rounded(.down))), .integer(id)])
    }

    func applySessionLeaseUpdate(_ update: SessionLeaseUpdate) throws {
        switch update {
        case .captured(let lease):
            try open().query("""
                UPDATE running_sessions SET captured = 1 WHERE lease_id = (
                    SELECT id FROM leases WHERE item = ? AND repository = ? AND run = ?
                    AND taken_at = ? AND released_at IS NULL
                )
                """, [.text(lease.item), .text(lease.repository), .text(lease.run),
                      .integer(Int64(lease.takenAt.timeIntervalSince1970))])
        case .recovered(let id, let date):
            try releaseRecoveredLease(id, at: date)
        }
    }

    func stopInterruptedRuns(at date: Date, reason: String) throws {
        try open().query("""
            UPDATE runs SET stopped_at = ?, stop_kind = ?, stop_reason = COALESCE((
                SELECT ? || ': ' || group_concat(item, ', ') FROM (
                    SELECT DISTINCT item FROM leases WHERE leases.run = runs.run AND released_at IS NULL ORDER BY item
                )
            ), (
                SELECT ? || ': ' || item FROM leases WHERE leases.run = runs.run ORDER BY id DESC LIMIT 1
            ), ?)
            WHERE stopped_at IS NULL
            """, [.integer(Int64(date.timeIntervalSince1970.rounded(.down))), .text(RunStop.Kind.agentRestarted.rawValue),
                  .text(reason), .text(reason), .text(reason)])
    }
}
