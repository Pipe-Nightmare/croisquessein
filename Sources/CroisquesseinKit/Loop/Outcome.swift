import Foundation

/// What a worker says it did, as its receipt states it (SPEC.md, Outcomes). Which words mean which
/// outcome is a setting (`OutcomeSettings`), because the receipt format belongs to the worker's
/// skill; Croisquessein then checks and acts mechanically (`Outcomes`). A receipt matching no
/// pattern has no outcome: it is an unknown outcome, parked, never guessed.
public enum Outcome: String, Codable, CaseIterable, Sendable {
    case landed
    case queued
    case pullRequest = "pull request"
    /// The only change records tracker state, committed on the branch for one combined landing (S-73).
    case held
    case built
    case blocked
    case deferred
    case escalated
    case failed
}

/// Settings → Runs, the outcome part (S-41): the text that marks each outcome in a receipt, one
/// pattern per line.
public struct OutcomeSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under, as JSON.
    public static let settingKey = "runs.outcomes"

    /// `Outcome: <name>`, the line the reference setup's receipts carry (`Outcome: landed`).
    public static func defaultPatterns(_ outcome: Outcome) -> String { "Outcome: \(outcome.rawValue)" }

    public var landed: String
    public var queued: String
    public var pullRequest: String
    /// The read-only command prefix; the follower appends the pull request number.
    public var pullRequestStatusCommand: String
    /// Optional forge command prefix. An empty command leaves the follower read-only.
    public var pullRequestUpdateCommand: String
    public static let defaultPullRequestUpdateLimit = 2
    public var pullRequestUpdateLimit: Int
    /// S-73's held outcome.
    public var held: String
    public var built: String
    public var blocked: String
    public var deferred: String
    public var escalated: String
    public var failed: String

    public init(
        landed: String = OutcomeSettings.defaultPatterns(.landed),
        queued: String = OutcomeSettings.defaultPatterns(.queued),
        pullRequest: String = OutcomeSettings.defaultPatterns(.pullRequest),
        pullRequestStatusCommand: String = "",
        pullRequestUpdateCommand: String = "",
        pullRequestUpdateLimit: Int = OutcomeSettings.defaultPullRequestUpdateLimit,
        held: String = OutcomeSettings.defaultPatterns(.held),
        built: String = OutcomeSettings.defaultPatterns(.built),
        blocked: String = OutcomeSettings.defaultPatterns(.blocked),
        deferred: String = OutcomeSettings.defaultPatterns(.deferred),
        escalated: String = OutcomeSettings.defaultPatterns(.escalated),
        failed: String = OutcomeSettings.defaultPatterns(.failed)
    ) {
        self.landed = landed
        self.queued = queued
        self.pullRequest = pullRequest
        self.pullRequestStatusCommand = pullRequestStatusCommand
        self.pullRequestUpdateCommand = pullRequestUpdateCommand
        self.pullRequestUpdateLimit = max(0, pullRequestUpdateLimit)
        self.held = held
        self.built = built
        self.blocked = blocked
        self.deferred = deferred
        self.escalated = escalated
        self.failed = failed
    }

    private enum CodingKeys: String, CodingKey {
        case landed, queued, held, built, blocked, deferred, escalated, failed
        case pullRequest, pullRequestStatusCommand, pullRequestUpdateCommand, pullRequestUpdateLimit
    }

    /// Settings stored before a field existed read it as its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func patterns(_ key: CodingKeys, _ outcome: Outcome) throws -> String {
            try container.decodeIfPresent(String.self, forKey: key) ?? Self.defaultPatterns(outcome)
        }
        landed = try patterns(.landed, .landed)
        queued = try patterns(.queued, .queued)
        pullRequest = try patterns(.pullRequest, .pullRequest)
        pullRequestStatusCommand = try container.decodeIfPresent(String.self, forKey: .pullRequestStatusCommand) ?? ""
        pullRequestUpdateCommand = try container.decodeIfPresent(String.self, forKey: .pullRequestUpdateCommand) ?? ""
        pullRequestUpdateLimit = max(0, try container.decodeIfPresent(
            Int.self, forKey: .pullRequestUpdateLimit) ?? Self.defaultPullRequestUpdateLimit)
        held = try patterns(.held, .held)
        built = try patterns(.built, .built)
        blocked = try patterns(.blocked, .blocked)
        deferred = try patterns(.deferred, .deferred)
        escalated = try patterns(.escalated, .escalated)
        failed = try patterns(.failed, .failed)
    }

    /// The field holding `outcome`'s patterns, for Settings to bind.
    public static func keyPath(_ outcome: Outcome) -> WritableKeyPath<OutcomeSettings, String> {
        switch outcome {
        case .landed: \.landed
        case .queued: \.queued
        case .pullRequest: \.pullRequest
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

    /// The outcome `receipt` states. Lines are read from the top; the first line containing any
    /// outcome's pattern (any case) decides. A line containing the patterns of two outcomes, a
    /// receipt with no such line, and no receipt at all are each an unknown outcome, with why.
    public func read(_ receipt: String?) -> ReceiptOutcome {
        if StagePlan.Transition(receipt) != nil {
            return ReceiptOutcome(outcome: nil, unknownReason: "pending verification")
        }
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

    /// The section a dispatched brief ends with (B-16): the session's final message is what `read`
    /// is given, so it must end with one line holding an outcome's pattern. It lists each outcome's
    /// first pattern as the exact text to write, and says what goes after it. Because `read` takes
    /// the first matching line from the top, it forbids any other line holding a pattern. With
    /// `implementing`, the line is asked for only when the session does not return
    /// ready-for-verification, which must stay the whole message. Empty when no outcome has a pattern.
    public func briefInstruction(implementing: Bool = false) -> String {
        let choices = Outcome.allCases.compactMap { outcome in
            patterns(outcome).first.map { "- \($0) — \(Self.meaning(of: outcome))" }
        }
        guard !choices.isEmpty else { return "" }
        let lead = implementing ? "Unless you return exactly ready-for-verification, end" : "End"
        return (["## Outcome", "",
                 "\(lead) your final message with exactly one line naming your outcome, after any close-out "
                     + "block or summary. Write it as plain text, exactly as one line below begins, with no bold, "
                     + "backticks or other formatting, and write no other line containing any of these phrases. "
                     + "The worker's own close-out, receipt or verdict words do not count; only this line is read.",
                 ""] + choices).joined(separator: "\n")
    }

    /// What each outcome means to the worker, and what follows its pattern on the line.
    static func meaning(of outcome: Outcome) -> String {
        switch outcome {
        case .landed: "the change is on the repository's target branch on the remote."
        case .queued: "the branch is in the repository's merge queue and has not landed yet."
        case .pullRequest: "a pull request is open for the branch; put its number or link after this."
        case .held: "your only change records tracker state, committed on your branch for a later combined landing."
        case .built: "the work is complete and verified on its branch, waiting for acceptance before it lands."
        case .blocked: "you cannot go on without something outside this checkout; name the blocker after this."
        case .deferred: "you raised a decision for a person; put its D-NN after this."
        case .escalated: "the item needs a person or a more capable worker; say why after this."
        case .failed: "the item cannot be done as written; say why after this."
        }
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
    public var failingTests: [String]?
    public var createdAt: Date

    public init(
        id: String, item: String, branch: String, blocker: String, log: String, failingTests: [String]? = nil, createdAt: Date
    ) {
        self.id = id
        self.item = item
        self.branch = branch
        self.blocker = blocker
        self.log = log
        self.failingTests = failingTests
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
        /// Queued: followed through the Lockkeeper status file.
        case followingQueue = "following the merge queue"
        /// A worker left a pull request. Poll the forge without reserving a worker.
        case awaitingMerge = "awaiting merge"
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
        /// The person at the Mac cleared a hand-off park from the inbox.
        case requeued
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
    /// The repository name as the work source supplies it.
    public var repository: String?
    /// The last current observation of the item's branch.
    public var journey: QueueJourney?
    public var pullRequest: PullRequestFollow?
    /// Seconds from queue to start for the first required check of a confirmed merge.
    public var runnerWaitSeconds: TimeInterval?
    /// The execution whose receipt this acts on, as a Sessions read names it (S-127). Every later
    /// step of the same landing carries it on, so a remote client follows that execution, never a
    /// later attempt of the item or a same-label item elsewhere. Nil for an action no session of
    /// this item produced, such as a dependent's park.
    public var execution: String?
    public var at: Date

    public init(
        item: String, outcome: Outcome?, exit: String? = nil, step: Step, reason: String, branch: String? = nil,
        decision: String? = nil, cause: String? = nil, repair: RepairItem? = nil,
        repository: String? = nil, journey: QueueJourney? = nil, pullRequest: PullRequestFollow? = nil, at: Date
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
        self.repository = repository
        self.journey = journey
        self.pullRequest = pullRequest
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
    private let queueLocations: [String: QueueStatusLocation]

    /// `queueLocations` is keyed by the repository name supplied by the work source.
    public init(
        store: Store, git: Git, clock: any CroisquesseinClock, settings: OutcomeSettings,
        held: HeldSettings = HeldSettings(), queueLocations: [String: QueueStatusLocation] = [:]
    ) {
        self.store = store
        self.git = git
        self.clock = clock
        self.settings = settings
        self.held = held
        self.queueLocations = queueLocations
    }

    /// Acts on `record`'s receipt. `queue` is the ranked queue as last read: it names the item's
    /// dependents (rows waiting on it) and what the item itself waits on. Returns the item's
    /// action first, then one for each dependent a deferral parks; each is stored.
    /// `execution` tags the item's own action with the execution it came from (S-127).
    @discardableResult
    public func act(
        on record: SessionRecord, queue: [QueueItem] = [], repository: String? = nil, execution: String? = nil
    ) async throws -> [OutcomeAction] {
        let item = record.item
        let repository = repository ?? queue.first { $0.id == item }?.repository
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
            actions = [try await landed(
                item, worktree: worktree, branch: branch, repository: repository, queue: queue, at: now)]
        case .queued?:
            actions = [OutcomeAction(
                item: item, outcome: .queued, step: .followingQueue,
                reason: repository.flatMap { queueLocations[$0] } == nil
                    ? LandingWatch.notFollowedReason : "waiting for Lockkeeper status",
                branch: branch, repository: repository, at: now)]
        case .pullRequest?:
            if let number = PullRequestFollow.number(in: reading.detail) {
                let follow = PullRequestFollow(number: number, worktree: worktree.path, nextPollAt: now)
                actions = [OutcomeAction(
                    item: item, outcome: .pullRequest, step: .awaitingMerge,
                    reason: "waiting for pull request #\(number)", branch: branch, repository: repository,
                    pullRequest: follow, at: now)]
            } else {
                actions = [OutcomeAction(
                    item: item, outcome: .pullRequest, step: .parked,
                    reason: "the receipt names no valid pull request number", branch: branch,
                    repository: repository, at: now)]
            }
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
        actions[0].execution = execution
        return try await store.recordOutcomes(actions)
    }

    /// Follow the latest queued actions. Each repository is read once per pass.
    @discardableResult
    public func followQueue() async throws -> [OutcomeAction] {
        let following = try await store.latestOutcomes().filter { $0.step == .followingQueue }
        guard !following.isEmpty else { return [] }
        let now = clock.now
        let worktrees = try await store.worktrees().filter { $0.removedAt == nil }
        var observations: [String: Result<QueueObservation, QueueObservation.ReadError>] = [:]
        var actions: [OutcomeAction] = []
        for queued in following {
            let branch = WorktreeManager.branch(for: queued.item)
            if let repository = queued.repository, let location = queueLocations[repository] {
                let reading = observations[repository] ?? Result { () throws(QueueObservation.ReadError) in
                    try QueueObservation.read(location, at: now)
                }
                observations[repository] = reading
                if let action = try await follow(queued, branch: branch, reading: reading, at: now) {
                    actions.append(action)
                }
            } else {
                let candidates = worktrees.filter { $0.item == queued.item && $0.branch == queued.branch }
                guard candidates.count == 1, let worktree = candidates.first else { continue }
                let folder = URL(fileURLWithPath: worktree.path, isDirectory: true)
                guard let head = try? await git.run(["rev-parse", "--abbrev-ref", "HEAD"], in: folder).first,
                      head == worktree.branch else { continue }
                let check = await LandingCheck(git: git).check(worktree: folder)
                if check == .confirmed {
                    var closed = OutcomeAction(
                        item: queued.item, outcome: .queued, step: .closed, reason: check.description,
                        branch: queued.branch, repository: queued.repository, at: now)
                    closed.execution = queued.execution
                    actions.append(closed)
                }
            }
        }
        return try await store.recordOutcomes(actions, replacing: following)
    }

    private func follow(
        _ queued: OutcomeAction, branch: String, reading: Result<QueueObservation, QueueObservation.ReadError>, at now: Date
    ) async throws -> OutcomeAction? {
        var action = queued
        action.at = now
        switch reading {
        case .failure(let error):
            guard queued.reason != error.description else { return nil }
            action.reason = error.description
        case .success(let observation):
            guard let item = observation.items.first(where: { $0.branch == branch }) else {
                let reason = "Lockkeeper status does not list \(branch)"
                guard queued.reason != reason else { return nil }
                action.reason = reason
                return action
            }
            let journey = observation.journey(for: item)
            action.branch = branch
            action.journey = journey
            switch item.state {
            case .landed where item.confirmsLanding:
                action.step = .closed
                action.reason = "Lockkeeper says landed"
            case .landed:
                let reason = "Lockkeeper cannot confirm the recorded landing"
                guard queued.reason != reason else { return nil }
                action.journey = queued.journey
                action.reason = reason
            case .rejected, .conflict:
                let red = observation.rejection(for: branch)
                let blocker = red?.failingTests.joined(separator: ", ") ?? item.detail
                let number = try await store.repairItems(item: queued.item).count + 1
                let repair = RepairItem(
                    id: "repair-\(queued.item)-\(number)", item: queued.item, branch: branch, blocker: blocker,
                    log: red?.log ?? "", failingTests: red?.failingTests, createdAt: now)
                action.step = .repair
                action.reason = "Lockkeeper reports \(item.state.rawValue) (\(blocker)); repair item \(repair.id)"
                action.repair = repair
            case .needsIntervention, .withdrawn:
                action.step = .parked
                action.reason = item.detail
            default:
                let reason = "Lockkeeper reports \(item.state.rawValue)"
                guard queued.journey?.state != journey.state || queued.journey?.batch != journey.batch
                    || queued.journey?.stage != journey.stage || queued.reason != reason else { return nil }
                action.reason = reason
            }
        }
        return action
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
        _ item: String, worktree: URL, branch: String, repository: String?, queue: [QueueItem], at now: Date
    ) async throws -> OutcomeAction {
        let built = try await builtDependencies(of: item, in: queue)
        guard built.isEmpty else {
            return OutcomeAction(
                item: item, outcome: .landed, step: .landingRefused,
                reason: "lands only after \(built.joined(separator: ", ")), built and not landed", branch: branch, at: now)
        }
        if let repository, let location = queueLocations[repository] {
            do {
                let observation = try QueueObservation.read(location, at: now)
                let branch = WorktreeManager.branch(for: item)
                let entry = observation.items.first { $0.branch == branch }
                let confirmed = entry?.confirmsLanding == true
                let reason: String
                if let entry {
                    reason = entry.state == .landed && !confirmed
                        ? "Lockkeeper cannot confirm the recorded landing" : "Lockkeeper says \(entry.state.rawValue)"
                } else {
                    reason = "Lockkeeper status does not list \(branch)"
                }
                return OutcomeAction(
                    item: item, outcome: .landed, step: confirmed ? .closed : .landingUnconfirmed,
                    reason: reason, branch: branch, repository: repository,
                    journey: entry.flatMap { $0.state == .landed && !confirmed ? nil : observation.journey(for: $0) }, at: now)
            } catch {
                return OutcomeAction(
                    item: item, outcome: .landed, step: .landingUnconfirmed, reason: error.description,
                    branch: branch, repository: repository, at: now)
            }
        }
        let check = await LandingCheck(git: git).check(worktree: worktree)
        if check == .confirmed {
            return OutcomeAction(item: item, outcome: .landed, step: .closed, reason: check.description, branch: branch, at: now)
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
    func recordOutcomes(_ actions: [OutcomeAction], replacing previous: [OutcomeAction] = []) throws -> [OutcomeAction] {
        guard !actions.isEmpty else { return [] }
        let connection = try open()
        try connection.execute("BEGIN IMMEDIATE")
        do {
            var storedActions: [OutcomeAction] = []
            for action in actions {
                // A second follow pass may have finished while this one checked a worktree.
                if let expected = previous.first(where: { $0.item == action.item }),
                   try latestOutcome(item: action.item) != expected { continue }
                var next = action
                if previous.isEmpty, let follow = action.pullRequest,
                   let latest = try latestOutcome(item: action.item), let tracked = latest.pullRequest,
                   follow.number == tracked.number, follow.worktree == tracked.worktree,
                   action.repository == latest.repository {
                    // A replay of the same receipt must not reset an active poll or its update budget.
                    if latest.step == .awaitingMerge {
                        storedActions.append(latest)
                        continue
                    }
                    next.pullRequest?.updateAttempts = tracked.updateAttempts
                }
                storedActions.append(try insertOutcome(next))
            }
            try connection.execute("COMMIT")
            return storedActions
        } catch {
            try? connection.execute("ROLLBACK")
            throw error
        }
    }

    /// Inserts an outcome while the caller holds a write transaction.
    @discardableResult
    func insertOutcome(_ action: OutcomeAction) throws -> OutcomeAction {
        let connection = try open()
        let text = try action.encoded()
        let stored = try OutcomeAction.decoded(text)
        try connection.query(
            "INSERT INTO outcomes (item, outcome, step, created_at, record) VALUES (?, ?, ?, ?, ?)",
            [
                .text(stored.item), .text(stored.outcomeName), .text(stored.step.rawValue),
                .integer(Int64(stored.at.timeIntervalSince1970.rounded(.down))), .text(text),
            ])
        if let repair = stored.repair {
            try connection.query(
                "INSERT INTO repair_items (id, item, branch, blocker, log, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                [
                    .text(repair.id), .text(repair.item), .text(repair.branch), .text(repair.blocker), .text(repair.log),
                    .integer(Int64(repair.createdAt.timeIntervalSince1970.rounded(.down))),
                ])
        }
        return stored
    }

    /// Every action taken on `item`'s outcomes, first first.
    public func outcomes(item: String) throws -> [OutcomeAction] {
        try open().query("SELECT record FROM outcomes WHERE item = ? ORDER BY id", [.text(item)]).compactMap { row in
            guard case .text(let text) = row.first else { return nil }
            return try OutcomeAction.decoded(text)
        }
    }

    /// The latest action taken on the outcome of `execution` of `item` (S-127): only actions that
    /// execution's own session left, and their later steps, so a later attempt of the item or an
    /// untagged step never stands in for it. With `repository`, one recorded for another
    /// repository's item of the same name is not its own either.
    func latestOutcome(item: String, execution: String, repository: String? = nil) throws -> OutcomeAction? {
        let place: SQLValue = repository.map(SQLValue.text) ?? .null
        let rows = try open().query(
            """
            SELECT record FROM outcomes WHERE item = ? AND json_extract(record, '$.execution') = ?
              AND (? IS NULL OR json_extract(record, '$.repository') IS NULL OR json_extract(record, '$.repository') = ?)
            ORDER BY id DESC LIMIT 1
            """, [.text(item), .text(execution), place, place])
        guard case .text(let text) = rows.first?.first else { return nil }
        return try OutcomeAction.decoded(text)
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
        // Test IDs live in the outcome JSON so the scalar repair table needs no migration.
        let selection = """
            SELECT repair.id, repair.item, repair.branch, repair.blocker, repair.log, repair.created_at,
                   (SELECT json_extract(outcome.record, '$.repair.failingTests') FROM outcomes outcome
                    WHERE outcome.item = repair.item AND outcome.step = 'repair'
                      AND json_extract(outcome.record, '$.repair.id') = repair.id)
            FROM repair_items repair
            """
        let rows = if let item {
            try open().query(selection + " WHERE repair.item = ? ORDER BY repair.rowid", [.text(item)])
        } else {
            try open().query(selection + " ORDER BY repair.rowid")
        }
        return try rows.compactMap { row in
            guard row.count == 7, case .text(let id) = row[0], case .text(let item) = row[1],
                  case .text(let branch) = row[2], case .text(let blocker) = row[3], case .text(let log) = row[4],
                  case .integer(let seconds) = row[5] else { return nil }
            let failingTests: [String]?
            if case .text(let text) = row[6] {
                failingTests = try JSONDecoder().decode([String].self, from: Data(text.utf8))
            } else {
                failingTests = nil
            }
            return RepairItem(
                id: id, item: item, branch: branch, blocker: blocker, log: log, failingTests: failingTests,
                createdAt: Date(timeIntervalSince1970: TimeInterval(seconds)))
        }
    }
}
