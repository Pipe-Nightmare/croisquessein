import Foundation

extension Scenario {
    /// An `outcomes` step (S-41): each fixture receipt acted on in its own item's worktree in the
    /// scenario's scratch repository, then the Lockkeeper status files followed once. Paths are relative to
    /// the scenario file.
    public struct OutcomesStep: Codable, Equatable, Sendable {
        /// One worker's result: its item, the receipt it left and whether its commit reached the
        /// origin's `master`.
        public struct Receipt: Codable, Equatable, Sendable {
            public var item: String
            public var receipt: String
            /// The work source's repository name, when not supplied by the queue fixture.
            public var repository: String?
            /// Whether the worker pushed its commit to the origin's `master`. Default false.
            public var pushed: Bool?
            /// The paths, from the repository's root, the worker's one commit changes (S-73's held
            /// results). Absent: `<item>.md`. Empty: the worker commits nothing.
            public var files: [String]?
            /// A fixture forge sequence for the pull request named in this receipt.
            public var pullRequest: PullRequestFixture?

            public init(
                item: String, receipt: String, repository: String? = nil, pushed: Bool? = nil, files: [String]? = nil
            ) {
                self.item = item
                self.receipt = receipt
                self.repository = repository
                self.pushed = pushed
                self.files = files
            }
        }

        public struct PullRequestFixture: Codable, Equatable, Sendable {
            public var states: [String]
            public var squash: Bool?
            public var advanceAfterUpdate: Bool?
            public var refuseUpdate: Bool?
        }

        public struct StatusFolder: Codable, Equatable, Sendable {
            public var key: String
            public var home: String
        }

        public var receipts: [Receipt]
        /// A queue fixture (the work-source format) naming the items' waits: who depends on whom.
        public var queue: String?
        /// The fixture status folders by the work source's repository name.
        public var statusFolders: [String: StatusFolder]?
        /// Settings → Runs' outcome patterns. Absent: the defaults.
        public var settings: OutcomeSettings?
        /// A fixture script, relative to the scenario file. It never reads live forge state.
        public var pullRequestCommand: String?
        /// A fixture branch update script, relative to the scenario file.
        public var pullRequestUpdateCommand: String?

        public init(
            receipts: [Receipt], queue: String? = nil, statusFolders: [String: StatusFolder]? = nil,
            settings: OutcomeSettings? = nil
        ) {
            self.receipts = receipts
            self.queue = queue
            self.statusFolders = statusFolders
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
        public var journey: QueueJourney?
        public var pullRequestNumber: Int?
        public var pullRequestStatus: PullRequestStatus?
        public var runnerWaitSeconds: TimeInterval?
        public var pullRequestUpdateCalls: [Int]?
    }
}

/// Runs an `outcomes` step against the scenario's scratch repository.
enum OutcomeScenario {
    static func run(
        _ step: Scenario.OutcomesStep, folder: URL, repository: ScratchRepository, clock: ScenarioClock
    ) async throws -> (records: [ScenarioExport.OutcomeStepRecord], repairs: [RepairItem]) {
        let locations = (step.statusFolders ?? [:]).mapValues {
            QueueStatusLocation(key: $0.key, home: folder.appendingPathComponent($0.home, isDirectory: true))
        }
        var queue: [QueueItem] = []
        if let file = step.queue {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            if case .success(let reading) = WorkSourceAdapter.parse(text) { queue = reading.items }
        }
        let store = repository.manager.store
        let settings = step.settings ?? OutcomeSettings()
        let outcomes = Outcomes(
            store: store, git: repository.git, clock: clock, settings: settings,
            queueLocations: locations)
        var records: [ScenarioExport.OutcomeStepRecord] = []
        func add(_ actions: [OutcomeAction], receipt: String?) throws {
            for action in actions {
                var calls: [Int]?
                if step.pullRequestUpdateCommand != nil, let follow = action.pullRequest {
                    let file = URL(fileURLWithPath: follow.worktree)
                        .appendingPathComponent(".pr-status/\(follow.number)/update-calls")
                    if FileManager.default.fileExists(atPath: file.path) {
                        calls = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").compactMap { Int($0) }
                    } else {
                        calls = []
                    }
                }
                records.append(.init(
                    item: action.item, receipt: action.item == actions.first?.item ? receipt : nil,
                    outcome: action.outcomeName, next: action.step.rawValue, reason: action.reason, journey: action.journey,
                    pullRequestNumber: action.pullRequest?.number, pullRequestStatus: action.pullRequest?.status,
                    runnerWaitSeconds: action.runnerWaitSeconds, pullRequestUpdateCalls: calls))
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
            let receipt = try String(contentsOf: file, encoding: .utf8)
            if let fixture = worker.pullRequest {
                guard let number = PullRequestFollow.number(in: settings.read(receipt).detail) else {
                    throw ScenarioError.unreadable(path: file.path, reason: "the receipt needs a pull request number")
                }
                try await stage(fixture, number: number, branch: record.branch, worktree: worktree,
                                folder: folder, repository: repository)
            }
            let session = SessionRecord(
                item: worker.item, account: .claudeCode, startedAt: clock.now, endedAt: clock.now, exit: .completed,
                receipt: receipt, worktree: worktree.path,
                baseCommit: record.baseCommit)
            try add(try await outcomes.act(on: session, queue: queue, repository: worker.repository),
                receipt: file.lastPathComponent)
        }
        for action in try await outcomes.followQueue() {
            try add([action], receipt: nil)
        }
        if let command = step.pullRequestCommand {
            let adapter = PullRequestCommandAdapter(
                commandLine: quotedFixture(command, in: folder), runner: SystemProcessRunner(), clock: clock,
                home: repository.clone)
            let updater = step.pullRequestUpdateCommand.map {
                BranchUpdateCommandAdapter(
                    commandLine: quotedFixture($0, in: folder), runner: SystemProcessRunner(), clock: clock,
                    home: repository.clone)
            }
            let follower = PullRequestFollower(
                store: store, git: repository.git, clock: clock, adapter: adapter, updater: updater,
                updateLimit: settings.pullRequestUpdateLimit)
            for action in try await follower.pollDue() { try add([action], receipt: nil) }
        }
        return (records, try await store.repairItems())
    }

    private static func quotedFixture(_ name: String, in folder: URL) -> String {
        let path = folder.appendingPathComponent(name).standardizedFileURL.path
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func stage(
        _ fixture: Scenario.OutcomesStep.PullRequestFixture, number: Int, branch: String, worktree: URL,
        folder: URL, repository: ScratchRepository
    ) async throws {
        var mergeCommit = ""
        if fixture.squash == true {
            try await repository.git.run(["merge", "--quiet", "--squash", branch], in: repository.clone)
            try await repository.git.run(
                ["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", "Squash pull request #\(number)"],
                in: repository.clone)
            try await repository.git.run(["push", "--quiet", "origin", "HEAD:master"], in: repository.clone)
            mergeCommit = try await repository.git.commit("HEAD", in: repository.clone) ?? ""
        }
        let responses = worktree.appendingPathComponent(".pr-status/\(number)", isDirectory: true)
        try FileManager.default.createDirectory(at: responses, withIntermediateDirectories: true)
        if fixture.advanceAfterUpdate == true {
            try Data("2\n".utf8).write(to: responses.appendingPathComponent("next-after-update"))
        }
        if fixture.refuseUpdate == true {
            try Data("#refuse\n".utf8).write(to: responses.appendingPathComponent("update"))
        }
        for (index, name) in fixture.states.enumerated() {
            let source = folder.appendingPathComponent(name)
            let json = try String(contentsOf: source, encoding: .utf8)
                .replacingOccurrences(of: "__MERGE_COMMIT__", with: mergeCommit)
            try Data(json.utf8).write(to: responses.appendingPathComponent("\(index + 1).json"))
        }
    }
}

extension Optional {
    /// The value `transform` gives the wrapped value, or nil.
    fileprivate func asyncMap<Result>(_ transform: (Wrapped) async throws -> Result?) async rethrows -> Result? {
        guard let self else { return nil }
        return try await transform(self)
    }
}
