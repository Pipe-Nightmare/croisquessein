import Foundation

/// A month of stored records for the figures (S-55), as a fixture writes them: each session with
/// the tier its dispatch read and the outcome it ended in, each hand-off, each tier failure and
/// each cooldown. `seed(into:)` stores them as the engine would, so `MetricsQuery` reads them back
/// from the store like any other records.
public struct MetricsMonth: Codable, Equatable, Sendable {
    public struct Session: Codable, Equatable, Sendable {
        public var item: String
        public var account: Provider
        public var start: Date
        public var end: Date
        /// `completed`, `failed`, `crashed` or `limit reached`.
        public var exit: String
        public var input: Int
        public var output: Int
        /// The config commit's sha. Absent: before the first render.
        public var commit: String?
        /// Whether a dispatch started it, logged with `tier`. Absent: true. A resumed session after a
        /// hand-off has none.
        public var dispatched: Bool?
        /// The tier the dispatch read. Absent: untiered.
        public var tier: Int?
        /// `closed` (landed and confirmed) or `failed` (marked). Absent: no outcome acted on.
        public var outcome: String?
        /// The runaway rule that stopped it. Absent: none.
        public var runaway: String?
        /// The item's class as Settings → Prompts names it (`slice`, `chore`), logged with its
        /// dispatch (S-60). Absent: none logged.
        public var `class`: String?
        /// Its tool calls, and seconds it held and waited on a build lease (S-60). Absent: not recorded.
        public var toolCalls: Int?
        public var leaseHeld: Double?
        public var leaseWaited: Double?
        /// Absent in historic months. Only explicitly staged rows get a durable identity.
        public var stage: String?
        public var row: QueueItem?
        public var run: String?
        var execution: UUID?
        var usage: AttemptUsage?
        var policy: WorkerPolicy?
        var skill: String?
        var absent: Bool?
    }

    public struct Handoff: Codable, Equatable, Sendable {
        public var item: String
        public var from: Provider
        public var to: Provider
        public var at: Date
    }

    public struct Failure: Codable, Equatable, Sendable {
        public var item: String
        public var tier: Int
        public var at: Date
    }

    public struct Cooldown: Codable, Equatable, Sendable {
        public var account: Provider
        public var since: Date
        public var until: Date
    }

    /// The figures worked out by hand, one line each, for a reader checking the tests.
    public var notes: [String]?
    /// The moment the figures are worked out at.
    public var now: Date
    public var sessions: [Session]
    public var handoffs: [Handoff]?
    public var failures: [Failure]?
    public var cooldowns: [Cooldown]?
    var parents: [ParentUsage]?

    /// The repository every record is in.
    public static let repository = "example/metrics"

    /// Reads a month file: ISO 8601 times.
    public static func read(_ url: URL) throws -> MetricsMonth {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MetricsMonth.self, from: Data(contentsOf: url))
    }

    /// Stores every record: a dispatch decision with its tier, the session, its outcome, then each
    /// hand-off, tier failure and cooldown (as the inferred full window S-27 writes).
    public func seed(into store: Store) async throws {
        for session in sessions {
            if session.dispatched ?? true {
                try await store.recordDecision(Decision(
                    at: session.start, run: "run-month", item: session.item, repository: Self.repository,
                    account: session.account, reason: session.tier.map { "tier \($0), from the month" } ?? "untiered",
                    inputs: DecisionInputs(mode: .automatic, item: ItemInputs(
                        id: session.item, tier: session.tier,
                        itemClass: QueueItem.ItemClass.allCases.first { $0.settingName == session.class }))))
            }
            let exit: ExitClass = switch session.exit {
            case "failed": .failed(reason: "the tests still fail")
            case "limit reached": .limitReached(resetsAt: nil)
            case "crashed": .crashed(reason: "the output stopped short")
            default: .completed
            }
            var record = SessionRecord(
                item: session.item, account: session.account, startedAt: session.start, endedAt: session.end,
                exit: exit, worktree: "", tokens: TokenCounts(input: session.input, output: session.output),
                configCommit: session.commit.map { SourceCommit(sha: $0, dirty: false) },
                runaway: session.runaway.map { RunawayStop(rule: $0, at: session.end, detail: "") },
                toolCalls: session.toolCalls, leaseHeldSeconds: session.leaseHeld,
                leaseWaitedSeconds: session.leaseWaited)
            let repository = session.row?.repository ?? Self.repository
            if let stage = session.stage {
                let prior = try await store.latestAttempt(repository: repository, item: session.item)
                var policy = WorkerPolicy()
                policy.capable = "large"
                policy.fast = "small"
                policy.allowance = .init(model: "small", start: session.start, end: session.end, factor: 2)
                if let override = session.policy { policy = override }
                let worker = WorkerLaunch(
                    provider: session.account, version: "0.173.0", policy: policy, item: session.row,
                    locked: prior?.lockedDefault == true, fresh: true, at: session.start, finishing: stage == "finish")
                let identity = AttemptIdentity(
                    repository: repository, item: session.item, lifecycle: prior?.identity.lifecycle ?? UUID(),
                    run: session.run ?? "run-month", stage: stage,
                    attempt: (prior?.identity.attempt ?? 0) + (stage == "finish" ? 0 : 1),
                    execution: session.execution ?? UUID(), previous: prior?.identity.execution, skill: session.skill ?? session.row?.skill,
                    sourceRevision: nil, config: record.configCommit, worker: worker)
                record.folder = store.fileURL.deletingLastPathComponent()
                    .appendingPathComponent(identity.run).appendingPathComponent("item/\(identity.execution)").path
                guard identity.run.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._-]*\z"#, options: .regularExpression) != nil
                else { throw CocoaError(.fileWriteInvalidFileName) }
                record.attemptUsage = session.usage
                if let tokens = session.usage?.tokens { record.tokens = tokens }
                if session.outcome == "ready" {
                    record.receipt = StagePlan.Transition.ready.rawValue
                    record.checkpointHead = "prepared"
                } else if let outcome = session.outcome {
                    record.receipt = "Outcome: " + (outcome == "closed" ? "landed" : outcome)
                }
                try await store.finishCapture(record, identity: identity, observedUsage: session.absent != true, leaseUpdate: nil,
                                              delivered: session.outcome == "closed")
            } else {
                try await store.recordSession(record)
            }
            switch session.outcome {
            case "closed":
                try await store.recordOutcomes([OutcomeAction(
                    item: session.item, outcome: .landed, step: .closed, reason: "confirmed on the remote",
                    repository: repository, at: session.end)])
            case "abandoned":
                try await store.recordDecision(Decision(
                    at: session.end, run: "inbox", item: session.item, repository: repository, kind: .park,
                    account: nil, reason: "dropped"))
            case "failed":
                try await store.recordOutcomes([OutcomeAction(
                    item: session.item, outcome: .failed, step: .marked, reason: "the tests still fail",
                    repository: repository, at: session.end)])
            default: break
            }
        }
        for parent in parents ?? [] {
            guard sessions.contains(where: { $0.stage != nil && $0.run == parent.run }) else {
                throw CocoaError(.coderReadCorrupt)
            }
            let folder = store.fileURL.deletingLastPathComponent().appendingPathComponent(parent.run)
            let file = folder.appendingPathComponent("fixture-\(UUID()).json")
            try JSONEncoder().encode(parent).write(to: file, options: .withoutOverwriting)
            _ = try RunUsage(folder: folder, importing: file)
        }
        for handoff in handoffs ?? [] {
            try await store.recordMonthHandoff(handoff)
        }
        for failure in failures ?? [] {
            try await store.recordTierFailure(TierFailure(
                item: failure.item, repository: Self.repository, tier: failure.tier, reason: "the tests still fail",
                at: failure.at))
        }
        for cooldown in cooldowns ?? [] {
            try await store.recordUsage(UsageSnapshot(
                provider: cooldown.account, source: .inferred, observedAt: cooldown.since,
                windows: [UsageWindow(kind: .fiveHour, usedPercent: 100, resetsAt: cooldown.until)]))
        }
    }
}

extension Scenario {
    /// A `metrics` step (S-55): stores the month file's records in a fresh store and works out
    /// every account's figures at the month's `now`.
    public struct MetricsStep: Codable, Equatable, Sendable {
        /// The month file, relative to the scenario file.
        public var month: String
        /// Whether to evaluate every session's friction too (S-60), under `factor` when it is given.
        public var flags: Bool?
        public var factor: Double?

        public init(month: String, flags: Bool? = nil, factor: Double? = nil) {
            self.month = month
            self.flags = flags
            self.factor = factor
        }
    }
}

extension ScenarioExport {
    /// A `metrics` step's figures (S-55).
    public struct MetricsStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var now: Date
        public var metrics: MetricsState
        /// Each session's flags and skipped figures (S-60), when the step asked for them.
        public var friction: [SessionFriction]? = nil
    }
}

enum MetricsScenario {
    /// Seeds a store in `scratch` from the step's month and works out the figures.
    static func run(_ step: Scenario.MetricsStep, folder: URL, scratch: URL, label: String) async throws
        -> ScenarioExport.MetricsStepRecord {
        let month = try MetricsMonth.read(folder.appendingPathComponent(step.month))
        let store = try Store(folder: scratch.appendingPathComponent("metrics-store", isDirectory: true))
        try await month.seed(into: store)
        let clock = ScenarioClock(now: month.now)
        let metrics = try await MetricsQuery(store: store, clock: clock).state()
        var record = ScenarioExport.MetricsStepRecord(step: label, now: month.now, metrics: metrics)
        if step.flags == true {
            if let factor = step.factor {
                try await store.setImprovementSettings(ImprovementSettings(flagFactor: factor))
            }
            record.friction = try await FrictionCheck(store: store, clock: clock).run()
        }
        return record
    }
}

extension Store {
    /// Stores one of a month file's hand-offs, numbered after the item's earlier ones.
    fileprivate func recordMonthHandoff(_ handoff: MetricsMonth.Handoff) throws {
        let number = try handoffCount(item: handoff.item) + 1
        try open().query(
            """
            INSERT INTO handoffs (item, number, from_provider, to_provider, exit_class, snapshot, bundle, created_at)
            VALUES (?, ?, ?, ?, ?, NULL, ?, ?)
            """,
            [
                .text(handoff.item), .integer(Int64(number)), .text(handoff.from.rawValue), .text(handoff.to.rawValue),
                .text("limit reached"), .text(""), .integer(Int64(handoff.at.timeIntervalSince1970.rounded(.down))),
            ])
    }
}
