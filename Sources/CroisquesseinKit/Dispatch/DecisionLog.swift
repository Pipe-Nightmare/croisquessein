import Foundation

/// One decision of the dispatcher, with its reason (SPEC.md, Work model → Decision log). Its line
/// reads like SPEC's example, `S-14 → Codex, tier 1, …`: here, for an item dropped on an account,
/// `S-14 → Codex, chosen by hand`. The reason is kept verbatim; nothing rewrites it. Each decision
/// carries what it was made from (S-75); one stored before S-75 reads "inputs not recorded".
public struct Decision: Codable, Equatable, Sendable {
    /// What was decided. S-34 records dispatches; S-37 adds the rest; an unattended run (S-42) adds
    /// its outcomes, hand-offs and stop (B-02).
    public enum Kind: String, Codable, Sendable {
        /// The item was sent to `account`.
        case dispatch
        /// No account may take the item; the reason says what it waits for (S-37).
        case wait
        /// The item's tier was changed by hand (S-37).
        case tierChange = "tier change"
        /// The item was parked, or unparked, by hand (S-37).
        case park
        case unpark
        /// The step an unattended run took on an item's outcome (S-41): `landed → closed (…)`.
        case outcome
        /// The resume policy handed a stopped item off to `account` (S-50).
        case resume
        /// The unattended run stopped; the decision's item is the run's name.
        case stop

        /// Whether the decision starts an attempt at its item (S-150): a dispatch, or a resume that
        /// hands a stopped item to another account. An outcome follows an attempt instead.
        public var startsAttempt: Bool { self == .dispatch || self == .resume }
    }

    public var at: Date
    /// The run the decision belongs to: its run folder's name, such as `run-20261210T120000Z`.
    public var run: String
    public var item: String
    /// The repository the item lands in, as the work source names it.
    public var repository: String
    public var kind: Kind
    /// The account the item went to; nil for a decision that sent it nowhere.
    public var account: Provider?
    public var reason: String
    /// What the decision was made from (S-75), or nil for one stored before it was recorded.
    public var inputs: DecisionInputs?

    public init(
        at: Date, run: String, item: String, repository: String, kind: Kind = .dispatch, account: Provider?,
        reason: String, inputs: DecisionInputs? = nil
    ) {
        self.at = at
        self.run = run
        self.item = item
        self.repository = repository
        self.kind = kind
        self.account = account
        self.reason = reason
        self.inputs = inputs
    }

    /// Whether the decision's inputs were recorded: "inputs recorded", or "inputs not recorded"
    /// for a decision stored before S-75.
    public var inputsNote: String {
        inputs == nil ? DecisionInputs.notRecorded : "inputs recorded"
    }

    /// `S-14 → Codex, chosen by hand`, or `S-14: <reason>` when it went to no account.
    public var line: String {
        guard let account else { return "\(item): \(reason)" }
        return "\(item) → \(account.displayName), \(reason)"
    }

    private enum CodingKeys: String, CodingKey {
        case at, run, item, repository, kind, account, reason, line, inputs
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        at = try container.decode(Date.self, forKey: .at)
        run = try container.decode(String.self, forKey: .run)
        item = try container.decode(String.self, forKey: .item)
        repository = try container.decode(String.self, forKey: .repository)
        kind = try container.decode(Kind.self, forKey: .kind)
        account = try container.decodeIfPresent(Provider.self, forKey: .account)
        reason = try container.decode(String.self, forKey: .reason)
        // A decision without inputs is written as the text "inputs not recorded", or not at all.
        if (try? container.decode(String.self, forKey: .inputs)) != nil {
            inputs = nil
        } else {
            inputs = try container.decodeIfPresent(DecisionInputs.self, forKey: .inputs)
        }
    }

    /// Encodes `line` too, so the run folder's file reads without the code; decoding works it out.
    /// A decision without inputs writes `"inputs": "inputs not recorded"`.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(at, forKey: .at)
        try container.encode(run, forKey: .run)
        try container.encode(item, forKey: .item)
        try container.encode(repository, forKey: .repository)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(account, forKey: .account)
        try container.encode(reason, forKey: .reason)
        try container.encode(line, forKey: .line)
        if let inputs {
            try container.encode(inputs, forKey: .inputs)
        } else {
            try container.encode(DecisionInputs.notRecorded, forKey: .inputs)
        }
    }
}

/// The decision log: every decision is stored, in the `decisions` table, and appended to its run
/// folder's `decisions.jsonl`, one JSON object per line, so a crashed run can be read by hand.
public struct DecisionLog: Sendable {
    public static let fileName = "decisions.jsonl"

    public let store: Store
    public let runFolder: RunFolder

    public init(store: Store, runFolder: RunFolder) {
        self.store = store
        self.runFolder = runFolder
    }

    /// The run's name, as each decision records it.
    public var run: String { runFolder.url.lastPathComponent }

    /// The run folder's decision file.
    public var file: URL { runFolder.url.appendingPathComponent(Self.fileName) }

    /// Stores `decision`, then appends it to the run folder's file. Its time is kept to the
    /// whole second, as the store holds it, and its inputs as they read back from their record, so
    /// the returned, stored and filed decisions are equal.
    @discardableResult
    public func record(_ decision: Decision) async throws -> Decision {
        var kept = decision
        kept.at = Date(timeIntervalSince1970: decision.at.timeIntervalSince1970.rounded(.down))
        kept.inputs = try decision.inputs.map { try DecisionInputs.decoded($0.encoded()) }
        try await store.recordDecision(kept, in: runFolder)
        return kept
    }

    /// Every decision in a run folder's `decisions.jsonl`, in the order written.
    public static func read(runFolder: URL) throws -> [Decision] {
        let text = try String(contentsOf: runFolder.appendingPathComponent(fileName), encoding: .utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try text.split(separator: "\n").map { try decoder.decode(Decision.self, from: Data($0.utf8)) }
    }

    /// One decision as a line of the file: sorted keys, ISO 8601 time.
    static func encoded(_ decision: Decision) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(decision)
    }
}

// MARK: - Store

extension Store {
    /// One actor turn preserves append order and prevents concurrent writers seeking to the same
    /// offset while independent workers record decisions for the same run.
    fileprivate func recordDecision(_ decision: Decision, in runFolder: RunFolder) throws {
        try FileManager.default.createDirectory(at: runFolder.url, withIntermediateDirectories: true)
        let line = try DecisionLog.encoded(decision) + Data("\n".utf8)
        let file = runFolder.url.appendingPathComponent(DecisionLog.fileName)
        try recordDecision(decision)
        if FileManager.default.fileExists(atPath: file.path) {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: file, options: .atomic)
        }
    }

    /// Stores one decision, with its inputs as JSON (S-75).
    public func recordDecision(_ decision: Decision) throws {
        let inputs: SQLValue = try decision.inputs.map { .text(String(decoding: try $0.encoded(), as: UTF8.self)) } ?? .null
        try open().query(
            """
            INSERT INTO decisions (at, run, item, repository, kind, account, reason, inputs)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .integer(Int64(decision.at.timeIntervalSince1970.rounded(.down))), .text(decision.run), .text(decision.item),
                .text(decision.repository), .text(decision.kind.rawValue),
                decision.account.map { .text($0.rawValue) } ?? .null, .text(decision.reason), inputs,
            ])
    }

    /// Every stored decision, oldest first, or only `item`'s. A row stored before S-75 has no
    /// inputs and reads "inputs not recorded"; so does one whose inputs no longer decode.
    public func decisions(item: String? = nil) throws -> [Decision] {
        let select = "SELECT at, run, item, repository, kind, account, reason, inputs FROM decisions"
        let rows = if let item {
            try open().query(select + " WHERE item = ? ORDER BY at, id", [.text(item)])
        } else {
            try open().query(select + " ORDER BY at, id")
        }
        return rows.compactMap { row in
            guard row.count == 8, case .integer(let at) = row[0], case .text(let run) = row[1],
                  case .text(let item) = row[2], case .text(let repository) = row[3], case .text(let kindName) = row[4],
                  let kind = Decision.Kind(rawValue: kindName), case .text(let reason) = row[6] else { return nil }
            var account: Provider?
            if case .text(let name) = row[5] { account = Provider(rawValue: name) }
            var inputs: DecisionInputs?
            if case .text(let json) = row[7] { inputs = try? DecisionInputs.decoded(Data(json.utf8)) }
            return Decision(
                at: Date(timeIntervalSince1970: TimeInterval(at)), run: run, item: item, repository: repository, kind: kind,
                account: account, reason: reason, inputs: inputs)
        }
    }
}
