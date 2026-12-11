import Foundation

extension Scenario {
    /// A `resume` step (S-50): the resume policy decides for the scenario's item, stopped in the
    /// last captured session. A resume hands it off as a `handoff` step does, on the account the
    /// policy chose, replaying that account's stream; a wait or a park launches nothing.
    public struct ResumeStep: Codable, Equatable, Sendable {
        /// One account's state for the decision.
        public struct AccountState: Codable, Equatable, Sendable {
            public var paused: Bool?
            /// Cooling after a limit error until this time; eligible from it on.
            public var coolingUntil: Date?

            public init(paused: Bool? = nil, coolingUntil: Date? = nil) {
                self.paused = paused
                self.coolingUntil = coolingUntil
            }
        }

        /// A queue fixture (the work-source format): rows waiting on the item make it block others.
        public var queue: String?
        /// Each account that could take the item, by its id (`claude-code`, `codex`), in
        /// `Provider` order. Absent: both, eligible.
        public var accounts: [String: AccountState]?
        /// The stream each account's fake CLI replays if the item resumes there, by account id.
        public var streams: [String: String]
        /// Settings → Runs' resume settings. Absent: the defaults.
        public var settings: ResumeSettings?

        public init(
            queue: String? = nil, accounts: [String: AccountState]? = nil, streams: [String: String],
            settings: ResumeSettings? = nil
        ) {
            self.queue = queue
            self.accounts = accounts
            self.streams = streams
            self.settings = settings
        }
    }
}

extension ScenarioExport {
    /// A `resume` step's decision (S-50), and what the item kept.
    public struct ResumeStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var clock: Date
        /// The item's hand-offs before the decision.
        public var handoffsBefore: Int
        public var decision: ResumeDecision
        /// Whether the item's worktree folder and branch exist after the decision.
        public var worktreeExists: Bool
        public var branchExists: Bool
        /// The item's snapshot ref's commit after the decision, if it has one.
        public var snapshot: String?
        /// The item's latest stored state's step (S-41's `outcomes`): `parked` after a park.
        public var state: String?
    }
}

enum ResumeScenario {
    /// Decides for `item`, stopped in `stopped`, and returns the record and, for a resume, the
    /// hand-off to run.
    static func decide(
        _ step: Scenario.ResumeStep, item: String, stopped: SessionRecord, store: Store, git: Git, clock: ScenarioClock,
        folder: URL, label: String
    ) async throws -> (record: ScenarioExport.ResumeStepRecord, handoff: Scenario.HandoffStep?) {
        var queue: [QueueItem] = []
        if let file = step.queue {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            if case .success(let reading) = WorkSourceAdapter.parse(text) { queue = reading.items }
        }
        let now = clock.now
        let accounts = Provider.allCases.compactMap { provider -> ResumeAccount? in
            let state: Scenario.ResumeStep.AccountState
            if let given = step.accounts {
                guard let named = given[provider.rawValue] else { return nil }
                state = named
            } else {
                state = .init()
            }
            var refusals: [WorkRefusal] = []
            if state.paused == true { refusals.append(.paused) }
            if let until = state.coolingUntil, until > now { refusals.append(.cooling(until: until)) }
            return ResumeAccount(provider: provider, eligibility: Eligibility(refusals))
        }
        let before = try await store.handoffCount(item: item)
        let decision = try await ResumePolicy(store: store, clock: clock, settings: step.settings ?? ResumeSettings())
            .decide(stopped, queue: queue, accounts: accounts)
        let worktree = URL(fileURLWithPath: stopped.worktree, isDirectory: true)
        let branch = WorktreeManager.branch(for: item)
        let record = ScenarioExport.ResumeStepRecord(
            step: label, clock: now, handoffsBefore: before, decision: decision,
            worktreeExists: FileManager.default.fileExists(atPath: worktree.path),
            branchExists: try await git.commit("refs/heads/\(branch)", in: worktree) != nil,
            snapshot: try await Snapshotter(git: git, clock: clock).latest(item, in: worktree),
            state: try await store.latestOutcome(item: item)?.step.rawValue)
        guard decision.kind == .resume, let account = decision.account else { return (record, nil) }
        guard let stream = step.streams[account.rawValue] else {
            throw ScenarioError.missingForRun("resume step's stream for \(account.rawValue)")
        }
        return (record, Scenario.HandoffStep(account: account, stream: stream))
    }
}
