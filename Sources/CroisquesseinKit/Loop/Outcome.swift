import Foundation

/// What a worker says it did, as its receipt states it (SPEC.md, Outcomes). Which words mean which
/// outcome is a setting (`OutcomeSettings`), because the receipt format belongs to the worker's
/// skill; Croisquessein then checks and acts mechanically (`Outcomes`). A receipt matching no
/// pattern has no outcome: it is an unknown outcome, parked, never guessed.
public enum Outcome: String, Codable, CaseIterable, Sendable {
    case landed
    case queued
    /// The only change records tracker state, committed on the branch for one combined landing (S-73).
    case held
    case built
    case blocked
    case deferred
    case escalated
    case failed
}

/// Settings → Runs, the outcome part (S-41): the text that marks each outcome in a receipt, one
/// pattern per line, and the command that prints the repository's merge queue.
public struct OutcomeSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under, as JSON.
    public static let settingKey = "runs.outcomes"

    /// `Outcome: <name>`, the line the reference setup's receipts carry (`Outcome: landed`).
    public static func defaultPatterns(_ outcome: Outcome) -> String { "Outcome: \(outcome.rawValue)" }

    public var landed: String
    public var queued: String
    /// S-73's held outcome.
    public var held: String
    public var built: String
    public var blocked: String
    public var deferred: String
    public var escalated: String
    public var failed: String
    /// The command that prints the merge queue's entries (`docs/ADAPTERS.md#outcomes`), run by
    /// `/bin/sh -c`. Empty means not set: a queued item is then followed by nothing, and a landed
    /// claim is confirmed on the remote only.
    public var mergeQueueCommand: String

    public init(
        landed: String = OutcomeSettings.defaultPatterns(.landed),
        queued: String = OutcomeSettings.defaultPatterns(.queued),
        held: String = OutcomeSettings.defaultPatterns(.held),
        built: String = OutcomeSettings.defaultPatterns(.built),
        blocked: String = OutcomeSettings.defaultPatterns(.blocked),
        deferred: String = OutcomeSettings.defaultPatterns(.deferred),
        escalated: String = OutcomeSettings.defaultPatterns(.escalated),
        failed: String = OutcomeSettings.defaultPatterns(.failed),
        mergeQueueCommand: String = ""
    ) {
        self.landed = landed
        self.queued = queued
        self.held = held
        self.built = built
        self.blocked = blocked
        self.deferred = deferred
        self.escalated = escalated
        self.failed = failed
        self.mergeQueueCommand = mergeQueueCommand
    }

    private enum CodingKeys: String, CodingKey {
        case landed, queued, held, built, blocked, deferred, escalated, failed, mergeQueueCommand
    }

    /// Settings stored before a field existed read it as its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func patterns(_ key: CodingKeys, _ outcome: Outcome) throws -> String {
            try container.decodeIfPresent(String.self, forKey: key) ?? Self.defaultPatterns(outcome)
        }
        landed = try patterns(.landed, .landed)
        queued = try patterns(.queued, .queued)
        held = try patterns(.held, .held)
        built = try patterns(.built, .built)
        blocked = try patterns(.blocked, .blocked)
        deferred = try patterns(.deferred, .deferred)
        escalated = try patterns(.escalated, .escalated)
        failed = try patterns(.failed, .failed)
        mergeQueueCommand = try container.decodeIfPresent(String.self, forKey: .mergeQueueCommand) ?? ""
    }

    /// The field holding `outcome`'s patterns, for Settings to bind.
    public static func keyPath(_ outcome: Outcome) -> WritableKeyPath<OutcomeSettings, String> {
        switch outcome {
        case .landed: \.landed
        case .queued: \.queued
        case .held: \.held
        case .built: \.built
        case .blocked: \.blocked
        case .deferred: \.deferred
        case .escalated: \.escalated
        case .failed: \.failed
        }
    }

    /// `outcome`'s patterns: each line, trimmed, blank lines dropped.
    public func patterns(_ outcome: Outcome) -> [String] {
        self[keyPath: Self.keyPath(outcome)].split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Whether the merge queue command is set.
    public var hasMergeQueue: Bool {
        !mergeQueueCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The outcome `receipt` states. Lines are read from the top; the first line containing any
    /// outcome's pattern (any case) decides. A line containing the patterns of two outcomes, a
    /// receipt with no such line, and no receipt at all are each an unknown outcome, with why.
    public func read(_ receipt: String?) -> ReceiptOutcome {
        guard let receipt, !receipt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ReceiptOutcome(outcome: nil, unknownReason: "the session left no receipt")
        }
        for line in receipt.components(separatedBy: .newlines) {
            var found: [(outcome: Outcome, end: String.Index)] = []
            for outcome in Outcome.allCases {
                if let range = patterns(outcome).lazy.compactMap({ line.range(of: $0, options: .caseInsensitive) }).first {
                    found.append((outcome, range.upperBound))
                }
            }
            let text = line.trimmingCharacters(in: .whitespaces)
            if found.count > 1 {
                let names = found.map(\.outcome.rawValue).joined(separator: " and ")
                return ReceiptOutcome(outcome: nil, line: text, unknownReason: "'\(text)' matches the patterns of \(names)")
            }
            if let match = found.first {
                let detail = String(line[match.end...]).trimmingCharacters(in: Self.separators)
                return ReceiptOutcome(
                    outcome: match.outcome, line: text, detail: detail,
                    decision: match.outcome == .deferred ? Self.decision(in: detail) ?? Self.decision(in: receipt) : nil)
            }
        }
        return ReceiptOutcome(outcome: nil, unknownReason: "no line matches an outcome pattern")
    }

    /// What is trimmed from either end of the text after a pattern.
    private static let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":;,.-–—"))

    /// The first decision id (`D-NN`) in `text`.
    static func decision(in text: String) -> String? {
        text.firstMatch(of: /\bD-[0-9]+\b/).map { String($0.output) }
    }
}

/// The outcome read from one receipt.
public struct ReceiptOutcome: Codable, Equatable, Sendable {
    /// The outcome, or nil for an unknown outcome.
    public var outcome: Outcome?
    /// The receipt's line that decided it, trimmed.
    public var line: String?
    /// The line's text after the pattern, trimmed of separators: a blocker's name, a reason.
    public var detail: String
    /// For *deferred*, the `D-NN` the worker wrote: the first in `detail`, else in the receipt.
    public var decision: String?
    /// Why the outcome is unknown; nil when it is known.
    public var unknownReason: String?

    public init(
        outcome: Outcome?, line: String? = nil, detail: String = "", decision: String? = nil,
        unknownReason: String? = nil
    ) {
        self.outcome = outcome
        self.line = line
        self.detail = detail
        self.decision = decision
        self.unknownReason = unknownReason
    }
}

/// A repair item Croisquessein creates when the merge queue rejects an item: what the repair worker
/// gets (SPEC.md, Outcomes: "the branch, blocker and log"). It lives in Croisquessein's store, not
/// in a tracker.
public struct RepairItem: Codable, Equatable, Sendable {
    /// `repair-<item>-<n>`, `n` counting the item's repairs from 1.
    public var id: String
    /// The item repaired.
    public var item: String
    public var branch: String
    public var blocker: String
    public var log: String
    public var createdAt: Date

    public init(id: String, item: String, branch: String, blocker: String, log: String, createdAt: Date) {
        self.id = id
        self.item = item
        self.branch = branch
        self.blocker = blocker
        self.log = log
        self.createdAt = createdAt
    }
}

/// What Croisquessein did with one item's outcome: the step it took and why. The item's latest
/// action is its state; the store keeps every one.
public struct OutcomeAction: Codable, Equatable, Sendable, CustomStringConvertible {
    public enum Step: String, Codable, Sendable, CaseIterable {
        /// Confirmed on the remote, or the merge queue says landed: the item is done.
        case closed
        /// A landed claim that does not check out (S-43 counts two).
        case failedLanding = "failed landing"
        /// A landed claim the remote could not be asked about: checked again later, counted as
        /// neither.
        case landingUnconfirmed = "landing unconfirmed"
        /// A landed claim from an item stacked on a built item that has not landed.
        case landingRefused = "landing refused"
        /// Queued: followed through the merge queue command.
        case followingQueue = "following the merge queue"
        /// Rejected by the merge queue: a repair item holds the branch, blocker and log.
        case repair
        /// Held (S-73): only tracker files change; the branch and its commits are kept for one
        /// combined landing.
        case held
        /// Built: held for acceptance. Dependents may build stacked on its branch, never land first.
        case heldForAcceptance = "held for acceptance"
        /// Blocked: waits on its blocker.
        case waitingOnBlocker = "waiting on its blocker"
        /// Deferred (the item and its dependents), an unknown outcome, or a stopped item at its
        /// hand-off limit (S-50).
        case parked
        /// Escalated or failed: the row is marked and the loop moves on.
        case marked
    }

    public var item: String
    /// The outcome the receipt stated; nil for an unknown outcome, or a stopped session's.
    public var outcome: Outcome?
    /// For a session that stopped before giving an outcome (S-50's resume policy), its exit class.
    public var exit: String?
    public var step: Step
    public var reason: String
    /// The item's branch, as its worktree has it.
    public var branch: String?
    /// For *deferred*, the `D-NN` the worker wrote.
    public var decision: String?
    /// For a dependent parked by another item's outcome, that item.
    public var cause: String?
    /// The repair item a merge queue rejection created.
    public var repair: RepairItem?
    public var at: Date

    public init(
        item: String, outcome: Outcome?, exit: String? = nil, step: Step, reason: String, branch: String? = nil,
        decision: String? = nil, cause: String? = nil, repair: RepairItem? = nil, at: Date
    ) {
        self.item = item
        self.outcome = outcome
        self.exit = exit
        self.step = step
        self.reason = reason
        self.branch = branch
        self.decision = decision
        self.cause = cause
        self.repair = repair
        self.at = at
    }

    /// The outcome's name: its own, `stopped: <exit class>` for a stopped session, or `unknown outcome`.
    public var outcomeName: String { outcome?.rawValue ?? exit.map { "stopped: \($0)" } ?? "unknown outcome" }

    /// One line for the log, for example `S-14: landed → closed (origin/master..HEAD counts 0 after a fetch)`.
    public var description: String {
        "\(item): \(outcomeName) → \(step.rawValue) (\(reason))"
    }

    /// The JSON the store holds: sorted keys, ISO 8601 times.
    func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    static func decoded(_ text: String) throws -> OutcomeAction {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(OutcomeAction.self, from: Data(text.utf8))
    }
}

/// Why following the merge queue gave nothing.
public enum OutcomeError: Error, Equatable, CustomStringConvertible {
    case mergeQueue(CommandFailure.Problem)

    public var description: String {
        switch self {
        case .mergeQueue(let problem):
            "the merge queue command " + CommandFailure(at: Date(timeIntervalSince1970: 0), problem: problem).description
        }
    }
}

/// Acts on a finished session's outcome (SPEC.md, Outcomes): reads it from the receipt with
/// `settings`, checks a landing on the remote, follows a queued item through the merge queue, and
/// records the step taken for the item, and for every dependent a deferral parks.
public struct Outcomes: Sendable {
    public let store: Store
    public let git: Git
    public let clock: any CroisquesseinClock
    public let settings: OutcomeSettings
    /// The tracker patterns a held result is checked against (S-73).
    public let held: HeldSettings
    private let mergeQueue: MergeQueueAdapter

    /// `runner` and `home` run the merge queue command, as the work-source commands run.
    public init(
        store: Store, git: Git, clock: any CroisquesseinClock, settings: OutcomeSettings,
        held: HeldSettings = HeldSettings(), runner: any ProcessRunner = SystemProcessRunner(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.store = store
        self.git = git
        self.clock = clock
        self.settings = settings
        self.held = held
        mergeQueue = MergeQueueAdapter(command: WorkSourceCommand(runner: runner, clock: clock, home: home))
    }

    /// Acts on `record`'s receipt. `queue` is the ranked queue as last read: it names the item's
    /// dependents (rows waiting on it) and what the item itself waits on. Returns the item's
    /// action first, then one for each dependent a deferral parks; each is stored.
    @discardableResult
    public func act(on record: SessionRecord, queue: [QueueItem] = []) async throws -> [OutcomeAction] {
        let item = record.item
        let reading = settings.read(record.receipt)
        let worktree = URL(fileURLWithPath: record.worktree, isDirectory: true)
        let branch = await branch(of: item, in: worktree)
        let now = clock.now
        var actions: [OutcomeAction]
        switch reading.outcome {
        case nil:
            actions = [OutcomeAction(
                item: item, outcome: nil, step: .parked,
                reason: "\(reading.unknownReason ?? "no pattern matched"); never guessed",
                branch: branch, at: now)]
        case .landed?:
            actions = [try await landed(item, worktree: worktree, branch: branch, queue: queue, at: now)]
        case .queued?:
            actions = [OutcomeAction(
                item: item, outcome: .queued, step: .followingQueue,
                reason: settings.hasMergeQueue
                    ? "waits for the merge queue to land or reject it" : "no merge queue command is set to follow it",
                branch: branch, at: now)]
        case .held?:
            actions = [try await HeldResults(store: store, git: git, settings: held)
                .hold(item, worktree: worktree, branch: branch, at: now)]
        case .built?:
            actions = [OutcomeAction(
                item: item, outcome: .built, step: .heldForAcceptance,
                reason: "dependents may build on \(branch), never land first", branch: branch, at: now)]
        case .blocked?:
            let blocker = reading.detail.isEmpty ? "the receipt names no blocker" : reading.detail
            actions = [OutcomeAction(
                item: item, outcome: .blocked, step: .waitingOnBlocker, reason: blocker, branch: branch, at: now)]
        case .deferred?:
            let to = reading.decision.map { "deferred to \($0)" } ?? "deferred"
            actions = [OutcomeAction(
                item: item, outcome: .deferred, step: .parked, reason: "\(to), with its dependents", branch: branch,
                decision: reading.decision, at: now)]
            for dependent in Self.dependents(of: item, in: queue) {
                actions.append(OutcomeAction(
                    item: dependent, outcome: .deferred, step: .parked, reason: "depends on \(item), \(to)",
                    decision: reading.decision, cause: item, at: now))
            }
        case .escalated?, .failed?:
            let reason = reading.detail.isEmpty ? "the receipt gives no reason" : reading.detail
            actions = [OutcomeAction(
                item: item, outcome: reading.outcome, step: .marked, reason: reason, branch: branch, at: now)]
        }
        return try await store.recordOutcomes(actions)
    }

    /// Asks the merge queue about every item whose latest step is following it. One the queue says
    /// landed is closed; one it rejected becomes a repair item with the branch, blocker and log;
    /// one still waiting, or not listed, keeps being followed and records nothing. Returns the
    /// actions taken, each stored. A merge queue command that fails throws, changing nothing.
    @discardableResult
    public func followQueue() async throws -> [OutcomeAction] {
        let following = try await store.latestOutcomes().filter { $0.step == .followingQueue }
        guard !following.isEmpty, settings.hasMergeQueue else { return [] }
        let reading: MergeQueueReading
        switch await mergeQueue.read(settings.mergeQueueCommand) {
        case .success(let read): reading = read
        case .failure(let problem): throw OutcomeError.mergeQueue(problem)
        }
        var actions: [OutcomeAction] = []
        for queued in following {
            guard let entry = reading.entry(queued.item) else { continue }
            let branch = entry.branch ?? queued.branch ?? WorktreeManager.branch(for: queued.item)
            switch entry.state {
            case .waiting: continue
            case .landed:
                actions.append(OutcomeAction(
                    item: queued.item, outcome: .queued, step: .closed, reason: "the merge queue says landed",
                    branch: branch, at: clock.now))
            case .rejected:
                let number = try await store.repairItems(item: queued.item).count + 1
                let blocker = entry.blocker ?? "rejected by the merge queue"
                let repair = RepairItem(
                    id: "repair-\(queued.item)-\(number)", item: queued.item, branch: branch, blocker: blocker,
                    log: entry.log ?? "", createdAt: clock.now)
                actions.append(OutcomeAction(
                    item: queued.item, outcome: .queued, step: .repair,
                    reason: "rejected by the merge queue (\(blocker)); repair item \(repair.id)", branch: branch,
                    repair: repair, at: clock.now))
            }
        }
        return try await store.recordOutcomes(actions)
    }

    /// Where `item`'s worktree starts: the branch of the one built item it waits on, so it builds
    /// stacked on it (S-19), or nil (from `origin/master`) when it waits on nothing, on anything
    /// not built, or on more than one item.
    public func stackBase(for item: QueueItem) async throws -> WorktreeBase? {
        guard item.waitsOnItems.count == 1, let dependency = item.waitsOnItems.first,
              let latest = try await store.latestOutcome(item: dependency), latest.step == .heldForAcceptance,
              let branch = latest.branch
        else { return nil }
        return .branch(branch)
    }

    /// The built items, not yet landed, that `item` waits on in `queue`: while any is listed, its
    /// landing is refused.
    public func builtDependencies(of item: String, in queue: [QueueItem]) async throws -> [String] {
        guard let row = queue.first(where: { $0.id == item }) else { return [] }
        var built: [String] = []
        for dependency in row.waitsOnItems where try await store.latestOutcome(item: dependency)?.step == .heldForAcceptance {
            built.append(dependency)
        }
        return built
    }

    /// Every row of `queue` that waits on `item`, directly or through another row, in queue order.
    public static func dependents(of item: String, in queue: [QueueItem]) -> [String] {
        var found: Set<String> = [item]
        var changed = true
        while changed {
            changed = false
            for row in queue where !found.contains(row.id) && row.waitsOnItems.contains(where: found.contains) {
                found.insert(row.id)
                changed = true
            }
        }
        return queue.map(\.id).filter { $0 != item && found.contains($0) }
    }

    // MARK: - Landed

    private func landed(
        _ item: String, worktree: URL, branch: String, queue: [QueueItem], at now: Date
    ) async throws -> OutcomeAction {
        let built = try await builtDependencies(of: item, in: queue)
        guard built.isEmpty else {
            return OutcomeAction(
                item: item, outcome: .landed, step: .landingRefused,
                reason: "lands only after \(built.joined(separator: ", ")), built and not landed", branch: branch, at: now)
        }
        let check = await LandingCheck(git: git).check(worktree: worktree)
        if check == .confirmed {
            return OutcomeAction(item: item, outcome: .landed, step: .closed, reason: check.description, branch: branch, at: now)
        }
        if settings.hasMergeQueue, case .success(let reading) = await mergeQueue.read(settings.mergeQueueCommand),
           reading.entry(item)?.state == .landed {
            return OutcomeAction(
                item: item, outcome: .landed, step: .closed, reason: "the merge queue says landed", branch: branch, at: now)
        }
        if case .couldNotCheck = check {
            return OutcomeAction(
                item: item, outcome: .landed, step: .landingUnconfirmed, reason: check.description, branch: branch, at: now)
        }
        return OutcomeAction(
            item: item, outcome: .landed, step: .failedLanding, reason: check.description,
            branch: branch, at: now)
    }

    /// The worktree's branch, or the one S-19 names for the item when git cannot say.
    private func branch(of item: String, in worktree: URL) async -> String {
        if let name = try? await git.run(["rev-parse", "--abbrev-ref", "HEAD"], in: worktree).first,
           !name.isEmpty, name != "HEAD" {
            return name
        }
        return WorktreeManager.branch(for: item)
    }
}

// MARK: - Store

extension Store {
    /// Settings → Runs' outcome settings, or the defaults until the user sets them.
    public func outcomeSettings() throws -> OutcomeSettings {
        guard let text = try setting(OutcomeSettings.settingKey) else { return OutcomeSettings() }
        return try JSONDecoder().decode(OutcomeSettings.self, from: Data(text.utf8))
    }

    public func setOutcomeSettings(_ settings: OutcomeSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: OutcomeSettings.settingKey)
    }

    /// Stores each action, and each one's repair item, and returns them read back as stored.
    @discardableResult
    func recordOutcomes(_ actions: [OutcomeAction]) throws -> [OutcomeAction] {
        try actions.map { action in
            let text = try action.encoded()
            let stored = try OutcomeAction.decoded(text)
            try open().query(
                "INSERT INTO outcomes (item, outcome, step, created_at, record) VALUES (?, ?, ?, ?, ?)",
                [
                    .text(stored.item), .text(stored.outcomeName), .text(stored.step.rawValue),
                    .integer(Int64(stored.at.timeIntervalSince1970.rounded(.down))), .text(text),
                ])
            if let repair = stored.repair {
                try open().query(
                    "INSERT INTO repair_items (id, item, branch, blocker, log, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                    [
                        .text(repair.id), .text(repair.item), .text(repair.branch), .text(repair.blocker), .text(repair.log),
                        .integer(Int64(repair.createdAt.timeIntervalSince1970.rounded(.down))),
                    ])
            }
            return stored
        }
    }

    /// Every action taken on `item`'s outcomes, first first.
    public func outcomes(item: String) throws -> [OutcomeAction] {
        try open().query("SELECT record FROM outcomes WHERE item = ? ORDER BY id", [.text(item)]).compactMap { row in
            guard case .text(let text) = row.first else { return nil }
            return try OutcomeAction.decoded(text)
        }
    }

    /// `item`'s latest action: its state now. Nil before its first outcome.
    public func latestOutcome(item: String) throws -> OutcomeAction? {
        try outcomes(item: item).last
    }

    /// Each item's latest action, by item id.
    public func latestOutcomes() throws -> [OutcomeAction] {
        try open().query(
            "SELECT record FROM outcomes WHERE id IN (SELECT MAX(id) FROM outcomes GROUP BY item) ORDER BY item"
        ).compactMap { row in
            guard case .text(let text) = row.first else { return nil }
            return try OutcomeAction.decoded(text)
        }
    }

    /// Every repair item, or only `item`'s, oldest first.
    public func repairItems(item: String? = nil) throws -> [RepairItem] {
        let rows = if let item {
            try open().query(
                "SELECT id, item, branch, blocker, log, created_at FROM repair_items WHERE item = ? ORDER BY rowid",
                [.text(item)])
        } else {
            try open().query("SELECT id, item, branch, blocker, log, created_at FROM repair_items ORDER BY rowid")
        }
        return rows.compactMap { row in
            guard row.count == 6, case .text(let id) = row[0], case .text(let item) = row[1],
                  case .text(let branch) = row[2], case .text(let blocker) = row[3], case .text(let log) = row[4],
                  case .integer(let seconds) = row[5] else { return nil }
            return RepairItem(
                id: id, item: item, branch: branch, blocker: blocker, log: log,
                createdAt: Date(timeIntervalSince1970: TimeInterval(seconds)))
        }
    }
}
