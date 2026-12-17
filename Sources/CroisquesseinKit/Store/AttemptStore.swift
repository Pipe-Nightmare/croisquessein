import Foundation

/// Stored with the live lease before spawn. A handoff starts a new execution in the
/// same lifecycle. Neither item name nor wall clock alone identifies a session.
struct AttemptIdentity: Codable, Equatable, Sendable {
    let repository: String?
    let item: String
    let lifecycle: UUID
    let run: String
    let stage: String
    let attempt: Int
    let execution: UUID
    let previous: UUID?
    let skill: String?
    let sourceRevision: String?
    let config: SourceCommit?
    var worker: WorkerLaunch?
}

/// A worker claim is not proof of a landing. Only Outcomes can confirm one.
struct AttemptReceipt: Codable, Equatable, Sendable {
    let identity: AttemptIdentity
    let provider: Provider
    let session: String?
    let startedAt: Date
    let endedAt: Date
    let baseCommit: String?
    let snapshot: String?
    let exit: String
    let reportedOutcome: Outcome?
    let evidence: String
    let usage: TokenCounts?
    let usageSource: String?
    var attemptUsage: AttemptUsage?
    let missing: [String]
    let next: String
    var lockedDefault: Bool?
    var preparedCommit: String?

    /// Allowlist only. Never interpolate the worker's message, identifiers, paths or error text.
    var summary: String {
        """
        Exit: \(exit)
        Reported outcome: \(reportedOutcome?.rawValue ?? "unknown")
        Missing: \(missing.joined(separator: ", "))
        Next: \(next)

        """
    }

    var fileStem: String { "\(identity.stage)-\(identity.attempt)-\(identity.execution.uuidString)" }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func decode(_ text: String) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Self.self, from: Data(text.utf8))
    }
}

extension Store {
    func latestAttempt(repository: String, item: String) throws -> AttemptReceipt? {
        guard case .text(let text) = try open().query("""
            SELECT record FROM attempts WHERE repository = ? AND item = ? ORDER BY session_id DESC LIMIT 1
            """, [.text(repository), .text(item)]).first?.first else { return nil }
        return try AttemptReceipt.decode(text)
    }

    func attemptIdentity(
        repository: String?, item: String, run: String, account: Provider, row: QueueItem? = nil,
        handoff: Bool = false, plannedStage: StagePlan.Stage? = nil
    ) throws -> AttemptIdentity {
        let prior = try repository.flatMap { try latestAttempt(repository: $0, item: item)?.identity }
        let config = try configState()
        return AttemptIdentity(
            repository: repository, item: item, lifecycle: prior?.lifecycle ?? UUID(), run: run,
            stage: plannedStage?.rawValue ?? (handoff ? "handoff" : "single"),
            attempt: (prior?.attempt ?? 0) + (plannedStage == .finish ? 0 : 1),
            execution: UUID(), previous: prior?.execution, skill: row?.skill ?? (handoff ? prior?.skill : nil),
            sourceRevision: row?.sourceRevision ?? (handoff ? prior?.sourceRevision : nil),
            config: config.tool(account)?.target?.commit ?? config.render?.commit)
    }

    /// Persist the original message and stream evidence before the potentially slow git snapshot.
    func checkpoint(_ record: SessionRecord, lease: ItemLease, observedUsage: Bool) throws -> AttemptIdentity {
        let json = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        let row = try open().query("""
            UPDATE running_sessions SET record = json_set(record, '$.partial', json(?), '$.observedUsage', json(?))
            WHERE captured = 0 AND json_extract(record, '$.attempt.execution') IS NOT NULL AND lease_id = (
                SELECT id FROM leases WHERE item = ? AND repository = ? AND run = ? AND taken_at = ?
                AND released_at IS NULL
            ) RETURNING json_extract(record, '$.attempt')
            """, [.text(json), .text(observedUsage ? "true" : "false"), .text(lease.item),
                  .text(lease.repository), .text(lease.run), .integer(Int64(lease.takenAt.timeIntervalSince1970))])
        guard case .text(let value) = row.first?.first else {
            throw StoreError.sqlite(code: 0, message: "missing live attempt")
        }
        let identity = try JSONDecoder().decode(AttemptIdentity.self, from: Data(value.utf8))
        return identity
    }

    /// The committed attempt itself is the lock. It is written in the same
    /// transaction as session capture, before the lease can be released.
    func lockedDefault(repository: String, item: String) throws -> Bool {
        try !open().query("""
            SELECT 1 FROM attempts WHERE repository = ? AND item = ?
            AND json_extract(record, '$.lockedDefault') = 1 LIMIT 1
            """, [.text(repository), .text(item)]).isEmpty
    }

    func attempts() throws -> [AttemptReceipt] {
        try open().query("SELECT record FROM attempts ORDER BY session_id").map { row in
            guard case .text(let text) = row[0] else { throw CocoaError(.coderReadCorrupt) }
            return try AttemptReceipt.decode(text)
        }
    }

    /// Every stored attempt with the latest step taken on it (S-137), oldest first: what Projects
    /// → Results and Activity reopen after the item has left the queue, or after a relaunch.
    ///
    /// An outcome action belongs to the attempt of its item, and of its repository when both name
    /// one, that started at or before it and before the next attempt at the same item started.
    /// Two attempts at one item therefore keep their own steps.
    public func resultHistory() throws -> [ItemResult] {
        let receipts = try attempts()
        var actions: [String: [OutcomeAction]] = [:]
        for item in Set(receipts.map(\.identity.item)) { actions[item] = try outcomes(item: item) }
        return receipts.map { receipt in
            let identity = receipt.identity
            let same = { (other: AttemptReceipt) in
                other.identity.item == identity.item && other.identity.repository == identity.repository
            }
            let next = receipts.filter { same($0) && $0.startedAt > receipt.startedAt }.map(\.startedAt).min()
            let latest = (actions[identity.item] ?? []).last { action in
                (action.repository == nil || identity.repository == nil || action.repository == identity.repository)
                    && action.at >= receipt.startedAt && next.map { action.at < $0 } ?? true
            }
            return ItemResult(receipt, latest: latest)
        }
    }

    /// Called inside the transaction that saves the session and settles its lease.
    func insertAttempt(_ receipt: AttemptReceipt, sessionID: Int64, directory: URL) throws {
        let key = SQLValue.text(receipt.identity.execution.uuidString)
        try open().query("INSERT INTO attempts (execution, session_id, repository, item, record) VALUES (?, ?, ?, ?, ?)",
                         [key, .integer(sessionID), receipt.identity.repository.map(SQLValue.text) ?? .null,
                          .text(receipt.identity.item), .text(String(decoding: try receipt.encoded(), as: UTF8.self))])
        try open().query("INSERT INTO pending_attempt_files VALUES (?, ?)", [key, .text(directory.path)])
    }

    /// Interrupted file publication resumes from the committed bytes, never by reclassifying a worker.
    func publishAttempts() throws {
        let connection = try open()
        for row in try connection.query("""
            SELECT execution, directory, record FROM pending_attempt_files JOIN attempts USING (execution)
            """) {
            guard case .text(let directory) = row[1], case .text(let text) = row[2] else {
                throw CocoaError(.coderReadCorrupt)
            }
            let receipt = try AttemptReceipt.decode(text)
            let root = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for (suffix, content) in [(".json", text), (".md", receipt.summary)] {
                let file = root.appendingPathComponent(receipt.fileStem + suffix)
                let bytes = Data(content.utf8)
                if FileManager.default.fileExists(atPath: file.path) {
                    guard try Data(contentsOf: file) == bytes else { throw CocoaError(.fileWriteFileExists) }
                } else {
                    try bytes.write(to: file, options: .atomic)
                }
            }
            try connection.query("DELETE FROM pending_attempt_files WHERE execution = ?", [row[0]])
        }
    }
}

extension Store {
    func finishCapture(
        _ record: SessionRecord, identity: AttemptIdentity, observedUsage: Bool,
        sizingItem: QueueItem? = nil, leaseUpdate: SessionLeaseUpdate?, delivered: Bool = false
    ) throws {
        guard let folder = record.folder else { throw CocoaError(.fileNoSuchFile) }
        // The outcome handler still reports malformed settings. Capture must survive that error.
        let outcome = record.exit == .completed ? (try? outcomeSettings())?.read(record.receipt).outcome : nil
        var missing = ["requestedModel", "selectedModel", "observedModel", "requestedEffort", "selectedEffort"]
        if let worker = identity.worker {
            if worker.requestedModel != nil { missing.removeAll { $0 == "requestedModel" } }
            if worker.requestedEffort != nil { missing.removeAll { $0 == "requestedEffort" } }
            if worker.inputs.choice.model != nil { missing.removeAll { $0 == "selectedModel" } }
            if worker.inputs.choice.effort != nil { missing.removeAll { $0 == "selectedEffort" } }
        }
        if identity.repository == nil { missing.append("repository") }
        if identity.skill == nil { missing.append("skill") }
        if identity.sourceRevision == nil { missing.append("sourceRevision") }
        if identity.config == nil { missing.append("config") }
        if record.session == nil { missing.append("session") }
        if record.receipt == nil { missing.append("receipt") }
        let pending = identity.stage == "implement" && record.exit == .completed && StagePlan.Transition(record.receipt) == .ready
        if outcome == nil && !pending { missing.append("outcome") }
        if !observedUsage { missing.append("usage") }
        if let usage = record.attemptUsage {
            if !usage.observations.isEmpty && usage.observations.allSatisfy({ $0.model != nil }) {
                missing.removeAll { $0 == "observedModel" }
            }
            if !usage.complete { missing.append("completeUsage") }
        }
        let evidence = URL(fileURLWithPath: folder).lastPathComponent
        let next: String
        if pending { next = "verify prepared candidate" }
        else if case .limitReached = record.exit { next = "continue the unfinished " + identity.stage + " work" }
        else { next = outcome == nil ? "inspect incomplete session" : "check reported outcome" }
        var receipt = AttemptReceipt(
            identity: identity, provider: record.account, session: record.session,
            startedAt: record.startedAt, endedAt: record.endedAt, baseCommit: record.baseCommit,
            snapshot: record.snapshot, exit: record.exit.name, reportedOutcome: outcome,
            evidence: "\(record.item)/\(evidence)/\(RunFolder.sessionFile)",
            usage: observedUsage ? record.tokens : nil, usageSource: observedUsage ? "session events" : nil,
            attemptUsage: record.attemptUsage, missing: missing,
            next: next)
        if pending { receipt.preparedCommit = record.checkpointHead }
        if let worker = identity.worker {
            let failure: Bool = switch record.exit {
            case .failed, .crashed: true
            case .completed: outcome == .failed || outcome == .blocked || outcome == .escalated
            case .limitReached, .killed: false
            }
            receipt.lockedDefault = worker.lockedDefault || failure
                || (identity.stage == "finish" && (record.exit != .completed || !delivered))
        }
        try recordSession(record, sizingItem: sizingItem, leaseUpdate: leaseUpdate, attempt: receipt)
        try publishAttempts()
    }
}

extension Store {
    /// A completed capture and its original reservation identify the only
    /// execution allowed to continue. A later worker replaces the running row.
    func preparedFinish(_ lease: InterruptedLease) throws -> AttemptReceipt? {
        guard lease.captured, let identity = lease.running?.attempt, identity.stage == "implement",
              let receipt = try latestAttempt(repository: lease.repository, item: lease.item),
              receipt.identity.execution == identity.execution,
              receipt.preparedCommit != nil else { return nil }
        return receipt
    }

    /// Bind the original ticket before any external gate launch. A changed
    /// configuration on restart must never allocate a replacement.
    func bindGate(_ ticket: GateTicket, execution: UUID) throws {
        let json = String(decoding: try JSONEncoder().encode(ticket), as: UTF8.self)
        guard try !open().query("""
            UPDATE running_sessions SET record = json_set(record, '$.ticket', json(?))
            WHERE captured = 1 AND json_extract(record, '$.attempt.execution') = ?
            AND json_extract(record, '$.ticket') IS NULL
            AND lease_id IN (SELECT id FROM leases WHERE released_at IS NULL) RETURNING lease_id
            """, [.text(json), .text(execution.uuidString)]).isEmpty else { throw GateError.unavailable }
    }
}

extension ItemResult {
    /// The attempt as Results shows it: its identity and receipt, and the latest step taken on it.
    init(_ receipt: AttemptReceipt, latest: OutcomeAction?) {
        let identity = receipt.identity
        self.init(
            execution: identity.execution.uuidString, repository: identity.repository, item: identity.item,
            run: identity.run, stage: identity.stage, attempt: identity.attempt, startedAt: receipt.startedAt,
            endedAt: receipt.endedAt, exit: receipt.exit, reported: receipt.reportedOutcome ?? latest?.outcome,
            step: latest?.step, reason: latest?.reason, journey: latest?.journey?.state, decision: latest?.decision,
            pullRequest: latest?.pullRequest?.number, branch: latest?.branch,
            evidence: receipt.evidence.isEmpty ? nil : receipt.evidence, missing: receipt.missing)
    }
}
