import Foundation

extension Scenario {
    /// An `unattended` step (S-42): an unattended run over a queue fixture, in the scratch
    /// repository, to its bound. Each account's fake CLI replays its stream from `streams`; each
    /// session takes `sessionSeconds` on the scenario's clock; at each boundary each account's usage
    /// is read from `usage`, one five-hour figure per read, so the accounts can change places.
    public struct UnattendedStep: Codable, Equatable, Sendable {
        public var queue: String
        public var bound: RunBound
        /// The stream each account's fake CLI replays, by account id (`claude-code`, `codex`).
        public var streams: [String: String]
        /// Each account's five-hour window's used percent at its first, second, … read, by account
        /// id; the last figure holds once they run out. Absent: no usage source.
        public var usage: [String: [Double]]?
        /// How long each session takes on the scenario's clock. Absent: no time.
        public var sessionSeconds: Double?
        /// The fixture for the decisions command, relative to the scenario.
        public var decisions: String?
        public var mode: RunMode?
        /// One answer per attended checkpoint.
        public var answers: [RunCheckpoint.Answer]?
        /// Test-only releases for fake CLIs using the worker-gate directive, in order.
        public var workerBatches: [WorkerBatch]?
        public var allowThirdWorker: Bool?
        /// Stored-ID fixture for a filing command's result, with no external filing command.
        public var filedImprovement: FiledImprovementSeed?
        public var improvementTurns: Int?

        public struct FiledImprovementSeed: Codable, Equatable, Sendable {
            public var id: String
            public var repository: String
        }

        public struct WorkerBatch: Codable, Equatable, Sendable {
            public var items: [String]
            public var waiting: String?

            public init(items: [String], waiting: String? = nil) {
                self.items = items
                self.waiting = waiting
            }
        }

        public init(
            queue: String, bound: RunBound, streams: [String: String], usage: [String: [Double]]? = nil,
            sessionSeconds: Double? = nil, decisions: String? = nil, mode: RunMode? = nil,
            answers: [RunCheckpoint.Answer]? = nil, workerBatches: [WorkerBatch]? = nil, allowThirdWorker: Bool? = nil,
            filedImprovement: FiledImprovementSeed? = nil, improvementTurns: Int? = nil
        ) {
            self.queue = queue
            self.bound = bound
            self.streams = streams
            self.usage = usage
            self.sessionSeconds = sessionSeconds
            self.decisions = decisions
            self.mode = mode
            self.answers = answers
            self.workerBatches = workerBatches
            self.allowThirdWorker = allowThirdWorker
            self.filedImprovement = filedImprovement
            self.improvementTurns = improvementTurns
        }
    }
}

extension ScenarioExport {
    /// An `unattended` step's run (S-42): every item it took, why it stopped, its ledger and the
    /// files its run folder holds.
    public struct UnattendedStepRecord: Codable, Equatable, Sendable {
        public struct Item: Codable, Equatable, Sendable {
            public var item: String
            public var number: Int
            public var accounts: [Provider]
            /// When the item's outcome was acted on.
            public var at: Date
            public var exits: [String]
            /// The step taken on its outcome, and why.
            public var step: String
            public var reason: String
            /// The brief's file, relative to the run folder.
            public var brief: String
        }

        public struct CheckpointAnswer: Codable, Equatable, Sendable {
            public var checkpoint: RunCheckpoint
            public var takenBeforeAnswer: Int
            public var waitedForAnswer: Bool
            public var answer: RunCheckpoint.Answer
        }

        public var step: String
        public var bound: RunBound
        public var items: [Item]
        public var stop: RunStop
        /// The run folder's `ledger.jsonl`.
        public var ledger: [RunLedgerEntry]
        /// Every file in the run folder, relative to it, sorted.
        public var files: [String]
        public var digests: [MilestoneDigest]?
        public var checkpoints: [CheckpointAnswer]?
        public var improvementCandidates: [ImprovementCandidate]?
    }
}

enum UnattendedScenario {
    /// Runs `step`'s unattended run through `dispatcher`, waiting for a reset by moving the
    /// scenario's clock, and returns its record.
    static func run(
        _ step: Scenario.UnattendedStep, label: String, dispatcher: Dispatcher, git: Git, clock: ScenarioClock,
        runner: any ProcessRunner, home: URL
    ) async throws -> ScenarioExport.UnattendedStepRecord {
        let run = UnattendedRun(
            dispatcher: dispatcher, git: git, bound: step.bound, runner: runner, home: home,
            sleep: { date in clock.advance(by: max(0, date.timeIntervalSince(clock.now))) },
            mode: step.mode ?? .unattended)
        if let request = step.allowThirdWorker {
            try await dispatcher.store.setWorkerPoolSettings(WorkerPoolSettings(allowThirdWorker: request))
        }
        if let turns = step.improvementTurns {
            var settings = try await dispatcher.store.improvementSettings()
            settings.turnsPerMilestone = turns
            try await dispatcher.store.setImprovementSettings(settings)
        }
        if let filed = step.filedImprovement {
            try await seedFiling(filed, store: dispatcher.store, clock: clock)
        }
        async let releases: Void = FixtureWorkerGate.release(step.workerBatches ?? [], in: run)
        var checkpoints: [ScenarioExport.UnattendedStepRecord.CheckpointAnswer] = []
        let stop: RunStop
        if step.mode == .attended {
            stop = try await runAttended(run, answers: step.answers ?? [], checkpoints: &checkpoints)
        } else {
            stop = try await run.run()
        }
        try await releases
        let items = await run.items.map { taken in
            ScenarioExport.UnattendedStepRecord.Item(
                item: taken.item, number: taken.number, accounts: taken.accounts, at: taken.at,
                exits: taken.sessions.map(\.exit.name), step: taken.step, reason: taken.reason, brief: taken.briefFile)
        }
        let folder = dispatcher.runFolder.url
        let root = folder.standardizedFileURL.path + "/"
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { $0 as? URL } ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map { $0.standardizedFileURL.path }
            .map { $0.hasPrefix(root) ? String($0.dropFirst(root.count)) : $0 }
            .sorted()
        let candidates = try await dispatcher.store.improvementCandidates()
        return ScenarioExport.UnattendedStepRecord(
            step: label, bound: step.bound, items: items, stop: stop, ledger: try RunFolder.ledger(runFolder: folder),
            files: files, digests: try RunFolder.digests(runFolder: folder),
            checkpoints: checkpoints.isEmpty ? nil : checkpoints,
            improvementCandidates: candidates.isEmpty ? nil : candidates)
    }

    static func seedFiling(
        _ row: Scenario.UnattendedStep.FiledImprovementSeed, store: Store, clock: ScenarioClock
    ) async throws {
        let evidence = ["First session", "Second session", "Third session"]
        let target = "Sources/Fixture.swift"
        let filing = FilingScenario(repository: row.repository, acceptTarget: target, dropTarget: "",
                                    proposal: "Reuse the fixture helper.", evidence: evidence, dropReason: "")
        try await filing.recordSightings(evidence, prefix: "S-998", target: target, store: store, clock: clock)
        guard let candidate = try await store.improvementCandidates().first else {
            throw InboxActionError.staleEntry
        }
        try await store.finishFilingCandidate(candidate, request: FilingRequest(candidate), rowID: row.id, at: clock.now)
    }

    private static func runAttended(
        _ run: UnattendedRun, answers: [RunCheckpoint.Answer],
        checkpoints: inout [ScenarioExport.UnattendedStepRecord.CheckpointAnswer]
    ) async throws -> RunStop {
        var remaining = answers[...]
        while true {
            switch try await run.next() {
            case .stopped(let stop): return stop
            case .checkpoint(let question):
                let taken = await run.items.count
                let repeated = try await run.next()
                let stillTaken = await run.items.count
                let waited = repeated == .checkpoint(question) && taken == stillTaken
                guard let answer = remaining.popFirst(), await run.answer(answer, at: question.number) else {
                    throw RunCheckpointError.answerRequired(question)
                }
                checkpoints.append(.init(
                    checkpoint: question, takenBeforeAnswer: taken, waitedForAnswer: waited, answer: answer))
            default: continue
            }
        }
    }

    /// Usage sources that read `usage`'s figures in turn, observed at the clock's now.
    static func usageSources(_ usage: [String: [Double]]?, clock: ScenarioClock, start: Date) -> [any UsageSource] {
        (usage ?? [:]).sorted { $0.key < $1.key }.compactMap { name, percents in
            guard let provider = Provider(rawValue: name), !percents.isEmpty else { return nil }
            return ScriptedUsageSource(provider: provider, percents: percents, clock: clock, resetsAt: start + 5 * 3600)
        }
    }
}

/// A usage source giving a scenario's figures for one account in turn (S-42).
actor ScriptedUsageSource: UsageSource {
    nonisolated let provider: Provider
    private let percents: [Double]
    private let clock: any CroisquesseinClock
    private let resetsAt: Date
    private var reads = 0

    init(provider: Provider, percents: [Double], clock: any CroisquesseinClock, resetsAt: Date) {
        self.provider = provider
        self.percents = percents
        self.clock = clock
        self.resetsAt = resetsAt
    }

    func read() async -> UsageRead {
        let used = percents[min(reads, percents.count - 1)]
        reads += 1
        return .snapshot(UsageSnapshot(
            provider: provider, source: .reported, observedAt: clock.now,
            windows: [UsageWindow(kind: .fiveHour, usedPercent: used, resetsAt: resetsAt)]))
    }
}

/// An adapter whose every session takes `seconds` on a scenario's clock before it starts (S-42).
struct TimedAdapter: AgentAdapter {
    let base: any AgentAdapter
    let clock: ScenarioClock
    let seconds: TimeInterval

    var provider: Provider { base.provider }
    var cliVersion: String? { provider == .codex ? "0.173.0" : "2.1.334" }
    var limitPatterns: LimitPatterns { base.limitPatterns }
    func arguments(for request: SessionRequest) -> [String] { base.arguments(for: request) }
    func launch(_ request: SessionRequest) throws -> AgentSession {
        if seconds > 0 { clock.advance(by: seconds) }
        return try base.launch(request)
    }
    func canaryArguments() -> [String] { base.canaryArguments() }
    func canary(in folder: URL) throws -> AgentSession { try base.canary(in: folder) }
    func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass {
        base.classifyExit(events, stopRequested: stopRequested)
    }
    func stop(_ session: AgentSession) async -> StopReport { await base.stop(session) }
    func readUsage() async -> UsageSnapshot? { await base.readUsage() }
}
