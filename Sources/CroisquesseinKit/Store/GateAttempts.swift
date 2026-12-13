import Foundation

extension Store {
    private func gateJSON(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private func gates(_ condition: String, _ arguments: [SQLValue] = []) throws -> [GateEvidence] {
        try open().query("SELECT record FROM gate_attempts " + condition, arguments).map { row in
            guard case .text(let json) = row[0] else { throw GateError.invalidRecord }
            return try JSONDecoder().decode(GateEvidence.self, from: Data(json.utf8))
        }
    }

    enum GateError: Error { case invalidRecord, unavailable }

    func gateAttempts(pendingOnly: Bool = false) throws -> [GateEvidence] {
        try gates(pendingOnly ? "WHERE terminal = 0" : "")
    }

    /// SQLite arbitrates across service instances. Only the inserting caller gets
    /// launch authority. There is no delete or replace on an observation failure.
    func reserveGate(_ ticket: GateTicket) throws -> (evidence: GateEvidence, owner: Bool) {
        let key = try gateJSON(ticket.key)
        let evidence = GateEvidence(ticket: ticket)
        let inserted = try open().query("""
            INSERT INTO gate_attempts(evidence_key, ticket, record) VALUES (?, ?, ?)
            ON CONFLICT(evidence_key) DO NOTHING RETURNING ticket
            """, [.text(key), .text(ticket.id.uuidString), .text(try gateJSON(evidence))])
        if !inserted.isEmpty { return (evidence, true) }
        guard let existing = try gates("WHERE evidence_key = ?", [.text(key)]).first else {
            throw GateError.invalidRecord
        }
        return (existing, false)
    }

    /// A late poll cannot rewind a terminal result or overwrite the first failure.
    func observeGate(_ ticket: GateTicket) throws -> GateEvidence {
        let id = SQLValue.text(ticket.id.uuidString)
        let observation = ticket.read()
        if let report = observation {
            let terminal = report.state != .running
            let record = GateEvidence(ticket: ticket, report: report, digest: terminal ? ticket.logDigest() : nil)
            try open().query("""
                UPDATE gate_attempts SET record = ?, terminal = ? WHERE ticket = ? AND terminal = 0
                """, [.text(try gateJSON(record)), .integer(terminal ? 1 : 0), id])
        }
        guard var current = try gates("WHERE ticket = ?", [id]).first else { throw GateError.invalidRecord }
        if current.report?.state == .running && observation == nil { current.report = nil }
        return current
    }
}
