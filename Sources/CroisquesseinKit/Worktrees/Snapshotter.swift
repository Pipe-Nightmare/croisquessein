import Foundation

/// Why a snapshot was taken.
public enum SnapshotReason: String, Codable, Equatable, Sendable {
    /// The watcher's interval came round.
    case interval
    /// The item's CLI exited, cleanly stopped (S-18) or not.
    case exit
    /// The worktree was abandoned and is about to be removed.
    case abandoned
}

/// What one snapshot attempt did.
public enum SnapshotResult: Equatable, Sendable {
    /// A commit was added to the item's snapshot ref. `parent` is the previous snapshot, or the
    /// worktree's `HEAD` for the item's first one.
    case taken(commit: String, parent: String?)
    /// The worktree's content matches the last snapshot (or, before the first, its `HEAD`), so
    /// nothing was added.
    case unchanged
}

/// Checkpoints an item's worktree without the agent knowing (SPEC.md, Execution → Snapshots). Every
/// interval, and whenever the CLI exits, the worktree's content (everything git does not ignore,
/// untracked files included) is committed to the hidden ref `refs/croisquessein/snapshots/<item>` through a
/// temporary index, so the branch, its real index and the agent's own commits are untouched. The
/// ref lives in the main repository, so it outlives the worktree, and a branch push never sends it.
public struct Snapshotter: Sendable {
    public let git: Git
    public let clock: any CroisquesseinClock

    /// The tree of an empty directory, which git knows without storing it.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    public init(git: Git, clock: any CroisquesseinClock) {
        self.git = git
        self.clock = clock
    }

    /// `refs/croisquessein/snapshots/<item>`. Not `refs/croisquessein/<item>`: git reads a short name
    /// `x` as `refs/x` before `refs/heads/x`, so that ref would make the item's branch name,
    /// `croisquessein/<item>`, ambiguous, and `git push origin croisquessein/<item>` would fail (D-26).
    public static func ref(for item: String) -> String { "refs/croisquessein/snapshots/\(item)" }

    /// The item's latest snapshot commit, or nil before its first.
    public func latest(_ item: String, in folder: URL) async throws -> String? {
        try await git.commit(Self.ref(for: item), in: folder)
    }

    /// Commits the worktree's content to the item's snapshot ref, parented on the previous
    /// snapshot, unless it is unchanged. The real index is copied to a temporary file first, so
    /// git can skip files whose stat data has not moved; only that copy is written to.
    public func snapshot(_ item: String, worktree: URL, reason: SnapshotReason) async throws -> SnapshotResult {
        guard item.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else {
            throw WorktreeError.badItem(item)
        }
        let ref = Self.ref(for: item)
        let previous = try await git.commit(ref, in: worktree)
        let head = try await git.commit("HEAD", in: worktree)
        let index = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: index) }
        let staging = Git(
            executable: git.executable, runner: git.runner,
            environment: git.environment.merging(["GIT_INDEX_FILE": index.path]) { $1 })
        let realIndex = try await git.run(["rev-parse", "--path-format=absolute", "--git-path", "index"], in: worktree)
            .first.map { URL(fileURLWithPath: $0) }
        if let realIndex, FileManager.default.fileExists(atPath: realIndex.path) {
            try FileManager.default.copyItem(at: realIndex, to: index)
        } else if let head {
            try await staging.run(["read-tree", head], in: worktree)
        }
        try await staging.run(["add", "--all"], in: worktree)
        guard let tree = try await staging.run(["write-tree"], in: worktree).first else {
            throw GitError.failed(command: "git write-tree", ending: "no output", stderr: "")
        }
        let parent = previous ?? head
        var before = Self.emptyTree
        if let parent, let parentTree = try await git.run(["rev-parse", "\(parent)^{tree}"], in: worktree).first {
            before = parentTree
        }
        guard tree != before else { return .unchanged }
        let stamp = "@\(Int(clock.now.timeIntervalSince1970)) +0000"
        let committer = Git(
            executable: git.executable, runner: git.runner,
            environment: git.environment.merging([
                "GIT_AUTHOR_NAME": "Croisquessein", "GIT_AUTHOR_EMAIL": "snapshots@croisquessein.invalid",
                "GIT_COMMITTER_NAME": "Croisquessein", "GIT_COMMITTER_EMAIL": "snapshots@croisquessein.invalid",
                "GIT_AUTHOR_DATE": stamp, "GIT_COMMITTER_DATE": stamp,
            ]) { $1 })
        let message = "Snapshot of \(item) (\(reason.rawValue))"
        var arguments = ["commit-tree", "--no-gpg-sign", tree, "-m", message]
        if let parent { arguments += ["-p", parent] }
        guard let commit = try await committer.run(arguments, in: worktree).first else {
            throw GitError.failed(command: "git commit-tree", ending: "no output", stderr: "")
        }
        // Moves the ref only if no other snapshot moved it first; an empty old value means "must not exist".
        try await git.run(["update-ref", "-m", message, ref, commit, previous ?? ""], in: worktree)
        return .taken(commit: commit, parent: parent)
    }

    /// Takes a snapshot every `interval` until the task is cancelled, handing each attempt's result,
    /// or its error, to `report`. A failed snapshot does not end the watch.
    public func watch(
        _ item: String, worktree: URL, every interval: Duration,
        report: @escaping @Sendable (Result<SnapshotResult, any Error>) -> Void = { _ in }
    ) async {
        while !Task.isCancelled {
            do { try await clock.sleep(for: interval) } catch { return }
            if Task.isCancelled { return }
            do {
                report(.success(try await snapshot(item, worktree: worktree, reason: .interval)))
            } catch {
                report(.failure(error))
            }
        }
    }

    /// `session`, snapshotted while it runs: every `interval`, and once more when it exits, before
    /// its `.exit` event is passed on, so a reader that sees the exit sees the snapshot. A clean
    /// stop (S-18) ends in the same exit, so it is covered too.
    public func snapshotting(
        _ session: AgentSession, worktree: URL, every interval: Duration,
        report: @escaping @Sendable (SnapshotReason, Result<SnapshotResult, any Error>) -> Void = { _, _ in }
    ) -> AgentSession {
        let (events, continuation) = AsyncStream.makeStream(of: SessionEvent.self)
        let item = session.item
        Task {
            let watcher = Task { await watch(item, worktree: worktree, every: interval) { report(.interval, $0) } }
            var exit: SessionEvent?
            for await event in session.events {
                if case .exit = event {
                    exit = event
                    break
                }
                continuation.yield(event)
            }
            watcher.cancel()
            await watcher.value
            do {
                report(.exit, .success(try await snapshot(item, worktree: worktree, reason: .exit)))
            } catch {
                report(.exit, .failure(error))
            }
            if let exit { continuation.yield(exit) }
            continuation.finish()
        }
        return AgentSession(
            item: item, processGroup: session.processGroup, events: events, worktree: session.worktree,
            transcript: session.transcript, usage: session.usage, signal: { session.signal($0) }, exit: { await session.exited() })
    }
}
