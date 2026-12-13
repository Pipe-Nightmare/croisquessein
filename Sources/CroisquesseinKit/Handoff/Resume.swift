import Foundation

/// Continue in the original checkout only while its identity and contents are accounted for.
public struct Resume: Sendable {
    public let git: Git
    public let store: Store
    public let clock: any CroisquesseinClock
    /// The run the hand-off belongs to; the bundle goes in its item folder.
    public let runFolder: RunFolder

    public init(git: Git, store: Store, clock: any CroisquesseinClock, runFolder: RunFolder) {
        self.git = git
        self.store = store
        self.clock = clock
        self.runFolder = runFolder
    }

    /// A hand-off ready to launch: its bundle, the file the next CLI reads, and the request that
    /// names it.
    public struct Prepared: Equatable, Sendable {
        public var bundle: HandoffBundle
        public var bundleFile: URL
        public var request: SessionRequest
    }

    /// Restores the item's snapshot into `previous`'s worktree, writes the bundle for `account` to
    /// the run folder and records the hand-off, raising the item's count by one. An item with no
    /// snapshot keeps its worktree as its branch has it, and the bundle says so.
    public func prepare(_ previous: SessionRecord, brief: String, to account: Provider) async throws -> Prepared {
        try await prepare(previous, brief: brief, to: account, delta: nil)
    }

    func prepare(_ previous: SessionRecord, brief: String, to account: Provider, delta: String?) async throws -> Prepared {
        let number = try await store.handoffCount(item: previous.item) + 1
        guard number <= (try await store.resumeSettings().handoffs) else { throw BriefRefusal.changedScope }
        let worktree = URL(fileURLWithPath: previous.worktree, isDirectory: true)
        let snapshot = try await Snapshotter(git: git, clock: clock).latest(previous.item, in: worktree)
        guard let live = try await store.worktrees().first(where: {
            $0.item == previous.item && $0.path == previous.worktree && $0.removedAt == nil
        }), live.baseCommit == previous.baseCommit, snapshot == previous.snapshot else {
            throw BriefRefusal.changedCheckout
        }
        let checkout = URL(fileURLWithPath: live.repository)
        if live.base == LandingCheck.target { try await git.run(["fetch", "--quiet", "origin"], in: checkout) }
        let common = try await git.run(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: checkout)
        let state = try await git.run(
            ["rev-parse", "--show-toplevel", "--path-format=absolute", "--git-common-dir", "HEAD",
             live.base, "--abbrev-ref", "HEAD"], in: worktree)
        guard state.count == 5, common == [state[1]],
              URL(fileURLWithPath: state[0]).resolvingSymlinksInPath().path == worktree.resolvingSymlinksInPath().path,
              state[2] == (previous.checkpointHead ?? live.baseCommit), state[3] == live.baseCommit,
              state[4] == live.branch else { throw BriefRefusal.changedCheckout }
        let head = state[2]
        try await restore(snapshot ?? head, head: head, in: worktree)
        let tip = snapshot ?? head, base = live.baseCommit
        let diffstat = try await git.run(["diff", "--stat", "--no-color", base, tip], in: worktree)
            .joined(separator: "\n")
        let changed = try await git.run(["diff", "--name-status", "--no-color", base, tip], in: worktree)
            .filter { !$0.isEmpty }
        var bundle = HandoffBundle(
            item: previous.item, number: number, from: previous.account, to: account, exit: previous.exit, brief: brief,
            snapshot: snapshot, diffstat: diffstat, changedFiles: changed, tail: previous.tail,
            lastFailingOutput: previous.lastOutput?.isError == true ? previous.lastOutput : nil, traps: previous.traps,
            createdAt: clock.now)
        bundle.delta = delta
        if let output = previous.lastOutput, !output.isError {
            bundle.lastSuccessfulCommand = output.command
        }
        let file = try runFolder.write(bundle)
        try await store.recordHandoff(bundle, bundleFile: file)
        return Prepared(
            bundle: bundle, bundleFile: file,
            request: SessionRequest(item: previous.item, prompt: brief, worktree: worktree, handoff: file))
    }

    /// Prepares the hand-off to `adapter`'s account and launches it there, in the same worktree.
    public func resume(
        _ previous: SessionRecord, brief: String, on adapter: any AgentAdapter
    ) async throws -> (prepared: Prepared, session: AgentSession) {
        let prepared = try await prepare(previous, brief: brief, to: adapter.provider)
        return (prepared, try adapter.launch(prepared.request))
    }

    /// Usually the snapshot is already present. Only a clean checkout may be
    /// repopulated. Git's two-tree merge protects untracked files, including
    /// ignored ones, and leaves the worker's real index alone.
    private func restore(_ snapshot: String, head: String, in worktree: URL) async throws {
        let index = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-restore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: index) }
        let staging = Git(
            executable: git.executable, runner: git.runner,
            environment: git.environment.merging(["GIT_INDEX_FILE": index.path]) { $1 })
        try await staging.run(["read-tree", snapshot], in: worktree)
        let status = ["status", "--porcelain", "--untracked-files=all"]
        // Compare the files against the snapshot, ignoring its difference from HEAD.
        if try await staging.run(["diff", "--name-only"], in: worktree).isEmpty,
           try await staging.run(["ls-files", "--others", "--exclude-standard"], in: worktree).isEmpty { return }
        guard snapshot != head, try await git.run(status, in: worktree).isEmpty else {
            throw BriefRefusal.changedCheckout
        }
        try await staging.run(["read-tree", head], in: worktree)
        try await staging.run(["update-index", "--refresh"], in: worktree)
        try await staging.run(["read-tree", "-m", "-u", head, snapshot], in: worktree)
    }
}

// MARK: - Store

/// One hand-off as the store records it.
public struct HandoffRecord: Equatable, Sendable {
    public var item: String
    public var number: Int
    public var from: Provider
    public var to: Provider
    /// The previous session's exit class name, such as `limit reached`.
    public var exitClass: String
    public var snapshot: String?
    public var bundleFile: String
    public var createdAt: Date
}

extension Store {
    /// How many times `item` has been handed off.
    public func handoffCount(item: String) throws -> Int {
        guard case .integer(let count) = try open().query(
            "SELECT COUNT(*) FROM handoffs WHERE item = ?", [.text(item)]).first?.first else { return 0 }
        return Int(count)
    }

    /// Records a hand-off made with `bundle`, written to `bundleFile`.
    public func recordHandoff(_ bundle: HandoffBundle, bundleFile: URL) throws {
        try open().query(
            """
            INSERT INTO handoffs (item, number, from_provider, to_provider, exit_class, snapshot, bundle, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(bundle.item), .integer(Int64(bundle.number)), .text(bundle.from.rawValue),
                .text(bundle.to.rawValue), .text(bundle.exit.name), bundle.snapshot.map { .text($0) } ?? .null,
                .text(bundleFile.path), .integer(Int64(bundle.createdAt.timeIntervalSince1970.rounded(.down))),
            ])
    }

    /// `item`'s hand-offs, first first.
    public func handoffs(item: String) throws -> [HandoffRecord] {
        try open().query(
            """
            SELECT item, number, from_provider, to_provider, exit_class, snapshot, bundle, created_at
            FROM handoffs WHERE item = ? ORDER BY number
            """, [.text(item)]
        ).compactMap { row in
            guard row.count == 8, case .text(let item) = row[0], case .integer(let number) = row[1],
                  case .text(let from) = row[2], let fromProvider = Provider(rawValue: from),
                  case .text(let to) = row[3], let toProvider = Provider(rawValue: to),
                  case .text(let exitClass) = row[4], case .text(let bundle) = row[6],
                  case .integer(let seconds) = row[7] else { return nil }
            var snapshot: String?
            if case .text(let sha) = row[5] { snapshot = sha }
            return HandoffRecord(
                item: item, number: Int(number), from: fromProvider, to: toProvider, exitClass: exitClass,
                snapshot: snapshot, bundleFile: bundle, createdAt: Date(timeIntervalSince1970: TimeInterval(seconds)))
        }
    }
}
