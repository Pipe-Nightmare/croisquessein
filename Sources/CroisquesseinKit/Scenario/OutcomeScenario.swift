import Foundation

extension Scenario {
    /// An `outcomes` step (S-41): each fixture receipt acted on in its own item's worktree in the
    /// scenario's scratch repository, then the merge queue followed once. Paths are relative to
    /// the scenario file.
    public struct OutcomesStep: Codable, Equatable, Sendable {
        /// One worker's result: its item, the receipt it left and whether its commit reached the
        /// origin's `master`.
        public struct Receipt: Codable, Equatable, Sendable {
            public var item: String
            public var receipt: String
            /// Whether the worker pushed its commit to the origin's `master`. Default false.
            public var pushed: Bool?
            /// The paths, from the repository's root, the worker's one commit changes (S-73's held
            /// results). Absent: `<item>.md`. Empty: the worker commits nothing.
            public var files: [String]?

            public init(item: String, receipt: String, pushed: Bool? = nil, files: [String]? = nil) {
                self.item = item
                self.receipt = receipt
                self.pushed = pushed
                self.files = files
            }
        }

        public var receipts: [Receipt]
        /// A queue fixture (the work-source format) naming the items' waits: who depends on whom.
        public var queue: String?
        /// A merge queue fixture, printed by the fake `queue` in the scenario's `bin`.
        public var mergeQueue: String?
        /// Settings → Runs' outcome patterns. Absent: the defaults.
        public var settings: OutcomeSettings?

        public init(receipts: [Receipt], queue: String? = nil, mergeQueue: String? = nil, settings: OutcomeSettings? = nil) {
            self.receipts = receipts
            self.queue = queue
            self.mergeQueue = mergeQueue
            self.settings = settings
        }
    }
}

extension ScenarioExport {
    /// One step Croisquessein took on an outcome (S-41), in the order taken.
    public struct OutcomeStepRecord: Codable, Equatable, Sendable {
        public var item: String
        /// The fixture receipt's file name; nil for a step taken for another reason (a dependent
        /// parked, the merge queue followed).
        public var receipt: String?
        /// The outcome's name, or `unknown outcome`.
        public var outcome: String
        /// The step taken, such as `closed` or `failed landing`.
        public var next: String
        public var reason: String
    }
}

/// Runs an `outcomes` step against the scenario's scratch repository.
enum OutcomeScenario {
    static func run(
        _ step: Scenario.OutcomesStep, bin: String?, folder: URL, repository: ScratchRepository, clock: ScenarioClock,
        runner: any ProcessRunner, home: URL
    ) async throws -> (records: [ScenarioExport.OutcomeStepRecord], repairs: [RepairItem]) {
        var settings = step.settings ?? OutcomeSettings()
        if let mergeQueue = step.mergeQueue {
            guard let bin else { throw ScenarioError.missingForRun("bin") }
            settings.mergeQueueCommand = [
                folder.appendingPathComponent(bin).appendingPathComponent("queue"), folder.appendingPathComponent(mergeQueue),
            ]
            .map { "'" + $0.standardizedFileURL.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
            .joined(separator: " ")
        }
        var queue: [QueueItem] = []
        if let file = step.queue {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            if case .success(let reading) = WorkSourceAdapter.parse(text) { queue = reading.items }
        }
        let store = repository.manager.store
        let outcomes = Outcomes(
            store: store, git: repository.git, clock: clock, settings: settings, runner: runner, home: home)
        var records: [ScenarioExport.OutcomeStepRecord] = []
        func add(_ actions: [OutcomeAction], receipt: String?) {
            for action in actions {
                records.append(.init(
                    item: action.item, receipt: action.item == actions.first?.item ? receipt : nil,
                    outcome: action.outcomeName, next: action.step.rawValue, reason: action.reason))
            }
        }
        for worker in step.receipts {
            let base = try await queue.first { $0.id == worker.item }.asyncMap(outcomes.stackBase(for:)) ?? .originMaster
            let record = try await repository.manager.worktree(for: worker.item, in: repository.clone, base: base)
            let worktree = URL(fileURLWithPath: record.path, isDirectory: true)
            let files = worker.files ?? ["\(worker.item).md"]
            for path in files {
                let file = worktree.appendingPathComponent(path)
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("Work for \(worker.item).\n".utf8).write(to: file)
            }
            if !files.isEmpty {
                try await repository.git.run(["add", "--"] + files, in: worktree)
                try await repository.git.run(
                    ["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", "Do \(worker.item)"], in: worktree)
            }
            if worker.pushed == true {
                try await repository.git.run(["push", "--quiet", "origin", "HEAD:master"], in: worktree)
            }
            let file = folder.appendingPathComponent(worker.receipt)
            let session = SessionRecord(
                item: worker.item, account: .claudeCode, startedAt: clock.now, endedAt: clock.now, exit: .completed,
                receipt: try String(contentsOf: file, encoding: .utf8), worktree: worktree.path,
                baseCommit: record.baseCommit)
            add(try await outcomes.act(on: session, queue: queue), receipt: file.lastPathComponent)
        }
        for action in try await outcomes.followQueue() {
            add([action], receipt: nil)
        }
        return (records, try await store.repairItems())
    }
}

extension Optional {
    /// The value `transform` gives the wrapped value, or nil.
    fileprivate func asyncMap<Result>(_ transform: (Wrapped) async throws -> Result?) async rethrows -> Result? {
        guard let self else { return nil }
        return try await transform(self)
    }
}
