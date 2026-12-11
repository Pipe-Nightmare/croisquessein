import Foundation

/// Moves a stopped item to another account in the same worktree (SPEC.md, Execution → Hand-off
/// bundle). First the item's snapshot is checked out: the snapshot's files go into the worktree,
/// and files it does not have are removed, while the branch, its index and the agent's commits
/// stay as they are. Then the bundle is built from the previous session's record (S-21), written to
/// the run folder, counted, and handed to the next adapter's `launch`. When and on which account an
/// item resumes is S-50's.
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
        let worktree = URL(fileURLWithPath: previous.worktree, isDirectory: true)
        let snapshot = try await Snapshotter(git: git, clock: clock).latest(previous.item, in: worktree)
        if let snapshot { try await restore(snapshot, in: worktree) }
        let head = try await git.commit("HEAD", in: worktree)
        var diffstat = ""
        var changed: [String] = []
        if let tip = snapshot ?? head, let base = previous.baseCommit ?? head {
            diffstat = try await git.run(["diff", "--stat", "--no-color", base, tip], in: worktree)
                .joined(separator: "\n")
            changed = try await git.run(["diff", "--name-status", "--no-color", base, tip], in: worktree)
                .filter { !$0.isEmpty }
        }
        let number = try await store.handoffCount(item: previous.item) + 1
        let bundle = HandoffBundle(
            item: previous.item, number: number, from: previous.account, to: account, exit: previous.exit, brief: brief,
            snapshot: snapshot, diffstat: diffstat, changedFiles: changed, tail: previous.tail,
            lastFailingOutput: previous.lastOutput?.isError == true ? previous.lastOutput : nil, traps: previous.traps,
            createdAt: clock.now)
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

    /// Makes the worktree's files those of `snapshot`. Its tree is read into a temporary index and
    /// checked out from there, so `HEAD`, the branch and the real index are never written; then every
    /// file git does not ignore that the snapshot lacks is removed, with any folder left empty.
    func restore(_ snapshot: String, in worktree: URL) async throws {
        let present = try await paths(["ls-files", "-z", "--cached", "--others", "--exclude-standard"], in: worktree)
        let wanted = Set(try await paths(["ls-tree", "-r", "-z", "--name-only", snapshot], in: worktree))
        let index = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-restore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: index) }
        let staging = Git(
            executable: git.executable, runner: git.runner,
            environment: git.environment.merging(["GIT_INDEX_FILE": index.path]) { $1 })
        try await staging.run(["read-tree", snapshot], in: worktree)
        try await staging.run(["checkout-index", "--all", "--force"], in: worktree)
        let root = worktree.standardizedFileURL
        let manager = FileManager.default
        for path in Set(present).subtracting(wanted).sorted() {
            var file = root.appendingPathComponent(path).standardizedFileURL
            guard file.path.hasPrefix(root.path + "/"), manager.fileExists(atPath: file.path) else { continue }
            try manager.removeItem(at: file)
            // Remove each folder the removal left empty, up to the worktree's root.
            file = file.deletingLastPathComponent()
            while file.path.hasPrefix(root.path + "/"),
                  (try? manager.contentsOfDirectory(atPath: file.path))?.isEmpty == true {
                try manager.removeItem(at: file)
                file = file.deletingLastPathComponent()
            }
        }
    }

    /// The NUL-separated paths a `-z` git command prints.
    private func paths(_ arguments: [String], in folder: URL) async throws -> [String] {
        try await git.run(arguments, in: folder).joined(separator: "\n")
            .split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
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
