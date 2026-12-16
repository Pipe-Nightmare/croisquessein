import Foundation

/// The output of the last tool call whose command matched a test command pattern (Settings →
/// Runs): the command as the agent ran it, what the tool returned, and whether it failed.
public struct CapturedOutput: Codable, Equatable, Sendable {
    public var command: String
    /// The tool's output as the CLI reported it; empty when it reported none.
    public var output: String
    public var isError: Bool

    public init(command: String, output: String, isError: Bool) {
        self.command = command
        self.output = output
        self.isError = isError
    }
}

/// A session's token total at one runaway check (B-25): what its working rate is measured from.
public struct TokenCheck: Codable, Equatable, Sendable {
    public var at: Date
    public var tokens: Int

    public init(at: Date, tokens: Int) {
        self.at = at
        self.tokens = tokens
    }
}

/// Everything a session left, captured when its CLI exited (SPEC.md, Execution → Capture on exit).
/// The store keeps one per session and its run folder holds the same values as plain files
/// (`RunFolder`), so a crashed run can be resumed by hand. Nothing here is written by a model:
/// the receipt is the worker's own last message, kept verbatim, and reading an outcome from it
/// is S-41's.
public struct SessionRecord: Codable, Equatable, Sendable {
    public var item: String
    public var account: Provider
    /// The CLI's own session id, when it reported one.
    public var session: String?
    public var startedAt: Date
    public var endedAt: Date
    public var exit: ExitClass
    /// The session's final assistant message, verbatim, or nil when it wrote none.
    public var receipt: String?
    /// The receipt's traps section (a heading containing "Traps" and everything under it), verbatim,
    /// for the next worker on the same repository. Empty when the receipt has none.
    public var traps: String
    /// The worktree's folder.
    public var worktree: String
    /// The commit the diffstat is measured from: the worktree's base.
    public var baseCommit: String?
    /// The commit recovery preserved before releasing an interrupted session.
    public var snapshot: String?
    /// The checkout identity at exit, independent of the hidden snapshot's parent.
    public var checkpointHead: String?
    /// `git diff --stat` from the base to the worktree's content at exit, untracked files included;
    /// empty when nothing changed or the folder is not a git worktree.
    public var diffstat: String
    /// The last lines of the CLI's JSON stream, exactly as printed, oldest first.
    public var tail: [String]
    /// The last test or build command's output, or nil when no command matched.
    public var lastOutput: CapturedOutput?
    /// The first branch-protection refusal seen in the full stream (S-72).
    public var refusedPush: RefusedPush?
    /// Every token the session reported, summed by kind.
    public var tokens: TokenCounts
    var attemptUsage: AttemptUsage?
    /// The config source commit the account's rules were last rendered from (S-14), or nil
    /// before the first render.
    public var configCommit: SourceCommit?
    /// The session's folder in the run folder, or nil when none was written.
    public var folder: String?
    /// The strongest build lease or UI gate use the runaway monitor's checks saw (S-23): held,
    /// waited on, none, or not read. Nil for a session no monitor watched.
    public var lease: LeaseRecord?
    /// The runaway rule that stopped the session, or nil when none did (S-23).
    public var runaway: RunawayStop?
    /// How many tool calls the session made (S-60), or nil for a record captured before they were
    /// counted.
    public var toolCalls: Int?
    /// Seconds the session held a build lease or UI gate, and seconds it waited on one (S-60); nil
    /// while nothing records them ([D-58](../../../DECISIONS.md)).
    public var leaseHeldSeconds: Double?
    public var leaseWaitedSeconds: Double?
    /// The session's token total at each runaway check, oldest first (B-25), from which the burn-rate
    /// rule learns its working rate. Nil for a session no check reached or captured before they were kept.
    public var tokenChecks: [TokenCheck]?

    public init(
        item: String, account: Provider, session: String? = nil, startedAt: Date, endedAt: Date, exit: ExitClass,
        receipt: String? = nil, traps: String = "", worktree: String, baseCommit: String? = nil, diffstat: String = "",
        tail: [String] = [], lastOutput: CapturedOutput? = nil, tokens: TokenCounts = .zero,
        configCommit: SourceCommit? = nil, folder: String? = nil, lease: LeaseRecord? = nil,
        runaway: RunawayStop? = nil, toolCalls: Int? = nil, leaseHeldSeconds: Double? = nil,
        leaseWaitedSeconds: Double? = nil, refusedPush: RefusedPush? = nil, tokenChecks: [TokenCheck]? = nil
    ) {
        self.item = item
        self.account = account
        self.session = session
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.exit = exit
        self.receipt = receipt
        self.traps = traps
        self.worktree = worktree
        self.baseCommit = baseCommit
        self.diffstat = diffstat
        self.tail = tail
        self.lastOutput = lastOutput
        self.refusedPush = refusedPush
        self.tokens = tokens
        self.configCommit = configCommit
        self.folder = folder
        self.lease = lease
        self.runaway = runaway
        self.toolCalls = toolCalls
        self.leaseHeldSeconds = leaseHeldSeconds
        self.leaseWaitedSeconds = leaseWaitedSeconds
        self.tokenChecks = tokenChecks
    }

    /// Seconds from start to exit on the injected clock.
    public var duration: TimeInterval { endedAt.timeIntervalSince(startedAt) }

    private enum CodingKeys: String, CodingKey {
        case item, account, session, startedAt, endedAt, duration, exit, receipt, traps, worktree, baseCommit
        case diffstat, tail, lastOutput, tokens, attemptUsage, configCommit, folder, lease, runaway, toolCalls, leaseHeldSeconds, snapshot, checkpointHead
        case leaseWaitedSeconds, refusedPush, tokenChecks
    }

    /// Encodes `duration` too, so `session.json` shows it; decoding works it out again.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(item, forKey: .item)
        try container.encode(account, forKey: .account)
        try container.encodeIfPresent(session, forKey: .session)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encode(endedAt, forKey: .endedAt)
        try container.encode(duration, forKey: .duration)
        try container.encode(exit, forKey: .exit)
        try container.encodeIfPresent(receipt, forKey: .receipt)
        try container.encode(traps, forKey: .traps)
        try container.encode(worktree, forKey: .worktree)
        try container.encodeIfPresent(baseCommit, forKey: .baseCommit)
        try container.encodeIfPresent(snapshot, forKey: .snapshot)
        try container.encodeIfPresent(checkpointHead, forKey: .checkpointHead)
        try container.encode(diffstat, forKey: .diffstat)
        try container.encode(tail, forKey: .tail)
        try container.encodeIfPresent(lastOutput, forKey: .lastOutput)
        try container.encodeIfPresent(refusedPush, forKey: .refusedPush)
        try container.encodeIfPresent(attemptUsage, forKey: .attemptUsage)
        try container.encode(tokens, forKey: .tokens)
        try container.encodeIfPresent(configCommit, forKey: .configCommit)
        try container.encodeIfPresent(folder, forKey: .folder)
        try container.encodeIfPresent(lease, forKey: .lease)
        try container.encodeIfPresent(runaway, forKey: .runaway)
        try container.encodeIfPresent(toolCalls, forKey: .toolCalls)
        try container.encodeIfPresent(leaseHeldSeconds, forKey: .leaseHeldSeconds)
        try container.encodeIfPresent(leaseWaitedSeconds, forKey: .leaseWaitedSeconds)
        try container.encodeIfPresent(tokenChecks, forKey: .tokenChecks)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        item = try container.decode(String.self, forKey: .item)
        account = try container.decode(Provider.self, forKey: .account)
        session = try container.decodeIfPresent(String.self, forKey: .session)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        endedAt = try container.decode(Date.self, forKey: .endedAt)
        exit = try container.decode(ExitClass.self, forKey: .exit)
        receipt = try container.decodeIfPresent(String.self, forKey: .receipt)
        traps = try container.decodeIfPresent(String.self, forKey: .traps) ?? ""
        worktree = try container.decode(String.self, forKey: .worktree)
        baseCommit = try container.decodeIfPresent(String.self, forKey: .baseCommit)
        snapshot = try container.decodeIfPresent(String.self, forKey: .snapshot)
        checkpointHead = try container.decodeIfPresent(String.self, forKey: .checkpointHead)
        diffstat = try container.decodeIfPresent(String.self, forKey: .diffstat) ?? ""
        tail = try container.decodeIfPresent([String].self, forKey: .tail) ?? []
        lastOutput = try container.decodeIfPresent(CapturedOutput.self, forKey: .lastOutput)
        refusedPush = try container.decodeIfPresent(RefusedPush.self, forKey: .refusedPush)
        attemptUsage = try container.decodeIfPresent(AttemptUsage.self, forKey: .attemptUsage)
        tokens = try container.decodeIfPresent(TokenCounts.self, forKey: .tokens) ?? .zero
        configCommit = try container.decodeIfPresent(SourceCommit.self, forKey: .configCommit)
        folder = try container.decodeIfPresent(String.self, forKey: .folder)
        lease = try container.decodeIfPresent(LeaseRecord.self, forKey: .lease)
        runaway = try container.decodeIfPresent(RunawayStop.self, forKey: .runaway)
        toolCalls = try container.decodeIfPresent(Int.self, forKey: .toolCalls)
        leaseHeldSeconds = try container.decodeIfPresent(Double.self, forKey: .leaseHeldSeconds)
        leaseWaitedSeconds = try container.decodeIfPresent(Double.self, forKey: .leaseWaitedSeconds)
        tokenChecks = try container.decodeIfPresent([TokenCheck].self, forKey: .tokenChecks)
    }

    /// The record as `session.json` and the store hold it: pretty, sorted keys, ISO 8601 times.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// A record read back from `encoded()`.
    public static func decoded(_ data: Data) throws -> SessionRecord {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SessionRecord.self, from: data)
    }
}

// MARK: - Store

extension Store {
    /// Stores a finished session's record, and returns its row id.
    @discardableResult
    public func recordSession(_ record: SessionRecord, sizingItem: QueueItem? = nil) throws -> Int64 {
        try recordSession(record, sizingItem: sizingItem, leaseUpdate: nil)
    }

    @discardableResult
    func recordSession(
        _ record: SessionRecord, sizingItem: QueueItem? = nil, leaseUpdate: SessionLeaseUpdate?,
        attempt: AttemptReceipt? = nil
    ) throws -> Int64 {
        let connection = try open()
        let sizingItem = sizingItem.flatMap { $0.id == record.item ? $0 : nil }
        let notes = ImprovementNotes.parse(record.receipt, settings: try improvementSettings().receiptNotes)
        try connection.execute("BEGIN IMMEDIATE")
        do {
            try connection.query(
                """
                INSERT INTO sessions (
                    item, provider, started_at, ended_at, exit_class, input_tokens, output_tokens, cache_write_tokens,
                    cache_read_tokens, config_commit, folder, record, sizing_repository, sizing_tier, sizing_class)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                [
                    .text(record.item), .text(record.account.rawValue),
                    .integer(Int64(record.startedAt.timeIntervalSince1970.rounded(.down))),
                    .integer(Int64(record.endedAt.timeIntervalSince1970.rounded(.down))),
                    .text(record.exit.name), .integer(Int64(record.tokens.input)), .integer(Int64(record.tokens.output)),
                    .integer(Int64(record.tokens.cacheWrite)), .integer(Int64(record.tokens.cacheRead)),
                    record.configCommit.map { .text($0.sha) } ?? .null, record.folder.map { .text($0) } ?? .null,
                    .text(String(decoding: try record.encoded(), as: UTF8.self)),
                    sizingItem.map { .text($0.repository) } ?? .null,
                    sizingItem.map { .integer(Int64(AccountChooser.tier($0.tier))) } ?? .null,
                    sizingItem?.size.map { .text($0.rawValue) } ?? .null,
                ])
            guard case .integer(let id) = try connection.query("SELECT last_insert_rowid()").first?.first else {
                throw StoreError.sqlite(code: 0, message: "no row id after storing a session")
            }
            try connection.query(
                "INSERT INTO improvement_notes (session_id, record) VALUES (?, ?)",
                [.integer(id), .text(String(decoding: try JSONEncoder().encode(notes), as: UTF8.self))])
            if !notes.notes.isEmpty { try updateImprovementCandidates(at: record.endedAt) }
            if let attempt, let folder = record.folder {
                let run = URL(fileURLWithPath: folder).deletingLastPathComponent().deletingLastPathComponent()
                try insertAttempt(attempt, sessionID: id, directory: run.appendingPathComponent("attempts"))
            }
            if let leaseUpdate { try applySessionLeaseUpdate(leaseUpdate) }
            try connection.execute("COMMIT")
            return id
        } catch {
            try? connection.execute("ROLLBACK")
            throw error
        }
    }

    /// Every stored session, oldest first, or only `item`'s.
    public func sessions(item: String? = nil) throws -> [SessionRecord] {
        let rows = if let item {
            try open().query("SELECT record FROM sessions WHERE item = ? ORDER BY started_at, id", [.text(item)])
        } else {
            try open().query("SELECT record FROM sessions ORDER BY started_at, id")
        }
        return try rows.compactMap { row in
            guard case .text(let text) = row.first else { return nil }
            return try SessionRecord.decoded(Data(text.utf8))
        }
    }
}
