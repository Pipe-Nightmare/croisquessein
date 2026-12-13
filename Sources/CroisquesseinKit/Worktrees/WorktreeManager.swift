import Foundation

/// Settings → Worktrees: where each item's worktree goes (SPEC.md, Execution → Worktrees).
public struct WorktreeSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under, as JSON.
    public static let settingKey = "worktrees.settings"

    /// The root folder as the user wrote it; `~/` means their home. Empty means the default,
    /// `Worktrees` inside Croisquessein's Application Support folder, never a maintainer path.
    public var root: String

    /// Minutes between a running item's snapshots (S-20). SPEC's default is 3.
    public var snapshotMinutes: Int

    /// Days without a session after which an item's worktree counts as abandoned, is snapshotted
    /// and removed (S-20; D-26 sets the default).
    public var abandonDays: Int

    public static let defaultSnapshotMinutes = 3
    public static let defaultAbandonDays = 7

    public init(
        root: String = "", snapshotMinutes: Int = WorktreeSettings.defaultSnapshotMinutes,
        abandonDays: Int = WorktreeSettings.defaultAbandonDays
    ) {
        self.root = root
        self.snapshotMinutes = snapshotMinutes
        self.abandonDays = abandonDays
    }

    /// Settings stored before a field existed read it as its default.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        root = try values.decodeIfPresent(String.self, forKey: .root) ?? ""
        snapshotMinutes = try values.decodeIfPresent(Int.self, forKey: .snapshotMinutes) ?? Self.defaultSnapshotMinutes
        abandonDays = try values.decodeIfPresent(Int.self, forKey: .abandonDays) ?? Self.defaultAbandonDays
    }

    /// The watcher's interval, at least a minute.
    public var snapshotInterval: Duration { .seconds(max(1, snapshotMinutes) * 60) }

    /// How long a worktree may go without a session before it is abandoned, at least a day.
    public var abandonAfter: Duration { .seconds(max(1, abandonDays) * 86_400) }

    /// The root as a folder: `root` with `~` resolved against `home`, or `Worktrees` in `support`
    /// (Croisquessein's Application Support folder) when it is empty.
    public func rootFolder(support: URL, home: URL) -> URL {
        let text = root.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return support.appendingPathComponent("Worktrees", isDirectory: true) }
        if text == "~" { return home }
        if text.hasPrefix("~/") { return home.appendingPathComponent(String(text.dropFirst(2)), isDirectory: true) }
        return URL(fileURLWithPath: text, isDirectory: true)
    }
}

/// Where an item's branch starts.
public enum WorktreeBase: Codable, Equatable, Sendable {
    /// The remote's `master`, fetched first.
    case originMaster
    /// A `built` dependency's branch, at its tip, such as `croisquessein/S-15`.
    case branch(String)

    /// The ref as git reads it.
    public var ref: String {
        switch self {
        case .originMaster: "origin/master"
        case .branch(let name): name
        }
    }
}

/// One item's worktree as the store records it.
public struct WorktreeRecord: Codable, Equatable, Sendable {
    public var item: String
    /// The repository's main checkout.
    public var repository: String
    public var path: String
    public var branch: String
    /// The ref the branch started from, such as `origin/master`.
    public var base: String
    /// The commit the branch started at.
    public var baseCommit: String
    public var createdAt: Date
    /// When the worktree was removed; nil while it exists.
    public var removedAt: Date?
}

/// What asking to remove a landed item's worktree did.
public enum WorktreeRemoval: Equatable, Sendable {
    /// The worktree is gone; its branch remains.
    case removed
    /// The item is not confirmed landed, so its worktree stays.
    case notLanded
    /// The item has had a session within the abandon time, so its worktree stays.
    case notAbandoned
    /// The worktree has changes, named here, so it stays.
    case dirty(files: [String])
    /// Croisquessein has no live worktree for the item.
    case unknown
}

public enum WorktreeError: Error, Equatable, CustomStringConvertible {
    /// An item id must be letters, digits, `.`, `_` or `-`, since it names a branch and a folder.
    case badItem(String)
    /// The base ref names no commit, even after a fetch.
    case noBase(String)

    public var description: String {
        switch self {
        case .badItem(let item): "'\(item)' cannot name a branch or folder"
        case .noBase(let ref): "\(ref) names no commit"
        }
    }
}

/// One worktree and branch per item (SPEC.md, Execution → Worktrees). The branch is
/// `croisquessein/<item>` and the folder `<root>/<repo>-<item>`. A worktree survives account
/// changes and is removed only once its item is confirmed landed and it is clean; its branch is
/// always kept. An abandoned worktree is snapshotted first (S-20), then removed even when dirty.
public struct WorktreeManager: Sendable {
    public let git: Git
    public let store: Store
    public let root: URL
    public let clock: any CroisquesseinClock

    public init(git: Git, store: Store, root: URL, clock: any CroisquesseinClock) {
        self.git = git
        self.store = store
        self.root = root
        self.clock = clock
    }

    public static func branch(for item: String) -> String { "croisquessein/\(item)" }

    /// The item's worktree in `repository`: the recorded one when it still exists, otherwise a new
    /// one on `croisquessein/<item>`, made after fetching `origin` so the base is the remote's
    /// current state, never a stale local one. A branch kept from an earlier worktree is reused.
    public func worktree(
        for item: String, in repository: URL, base: WorktreeBase = .originMaster
    ) async throws -> WorktreeRecord {
        guard item.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else {
            throw WorktreeError.badItem(item)
        }
        if let existing = try await store.liveWorktree(item: item, repository: repository.path),
           FileManager.default.fileExists(atPath: existing.path) {
            return existing
        }
        try await git.run(["fetch", "--quiet", "origin"], in: repository)
        guard let commit = try await git.commit(base.ref, in: repository) else { throw WorktreeError.noBase(base.ref) }
        let branch = Self.branch(for: item)
        let folder = root.appendingPathComponent("\(repository.lastPathComponent)-\(item)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let record: WorktreeRecord
        if let kept = try await git.commit("refs/heads/\(branch)", in: repository) {
            try await git.run(["worktree", "add", "--quiet", folder.path, branch], in: repository)
            record = WorktreeRecord(
                item: item, repository: repository.path, path: folder.path, branch: branch, base: branch,
                baseCommit: kept, createdAt: clock.now)
        } else {
            try await git.run(["worktree", "add", "--quiet", "-b", branch, folder.path, commit], in: repository)
            record = WorktreeRecord(
                item: item, repository: repository.path, path: folder.path, branch: branch, base: base.ref,
                baseCommit: commit, createdAt: clock.now)
        }
        try await store.saveWorktree(record)
        return record
    }

    /// Removes the item's worktree when `landed` (confirmed on the remote by S-41) and the
    /// worktree is clean, untracked files included. Its branch is kept.
    public func removeIfLanded(_ item: String, in repository: URL, landed: Bool) async throws -> WorktreeRemoval {
        guard let record = try await store.liveWorktree(item: item, repository: repository.path) else { return .unknown }
        guard landed else { return .notLanded }
        let folder = URL(fileURLWithPath: record.path, isDirectory: true)
        let changes = try await git.run(["status", "--porcelain=v1", "--untracked-files=all"], in: folder)
        let files = changes.compactMap { line in line.count > 3 ? String(line.dropFirst(3)) : nil }
        guard files.isEmpty else { return .dirty(files: files) }
        try await git.run(["worktree", "remove", folder.path], in: repository)
        try await store.markWorktreeRemoved(item: item, repository: repository.path, at: clock.now)
        return .removed
    }

    /// Removes the item's worktree once it is abandoned: no session for `after` since
    /// `lastSession` (nil: since the worktree was made). A final snapshot goes to
    /// `refs/croisquessein/snapshots/<item>` first, so the worktree is removed even when dirty and nothing
    /// git does not ignore is lost. Its branch and snapshot ref are kept.
    public func removeIfAbandoned(
        _ item: String, in repository: URL, lastSession: Date?, after: Duration, snapshotter: Snapshotter
    ) async throws -> WorktreeRemoval {
        guard let record = try await store.liveWorktree(item: item, repository: repository.path) else { return .unknown }
        let since = max(lastSession ?? record.createdAt, record.createdAt)
        guard clock.now.timeIntervalSince(since) >= after.timeInterval else { return .notAbandoned }
        let folder = URL(fileURLWithPath: record.path, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            _ = try await snapshotter.snapshot(item, worktree: folder, reason: .abandoned)
            try await git.run(["worktree", "remove", "--force", folder.path], in: repository)
        } else {
            // Git can clear this registration without touching any other missing worktree.
            try await git.run(["worktree", "remove", folder.path], in: repository)
        }
        try await store.markWorktreeRemoved(item: item, repository: repository.path, at: clock.now)
        return .removed
    }
}

// MARK: - Store

extension Store {
    /// Settings → Worktrees, or the defaults until the user sets it.
    public func worktreeSettings() throws -> WorktreeSettings {
        guard let text = try setting(WorktreeSettings.settingKey) else { return WorktreeSettings() }
        return try JSONDecoder().decode(WorktreeSettings.self, from: Data(text.utf8))
    }

    public func setWorktreeSettings(_ settings: WorktreeSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: WorktreeSettings.settingKey)
    }

    /// The item's recorded worktree in `repository` that has not been removed.
    public func liveWorktree(item: String, repository: String) throws -> WorktreeRecord? {
        try open().query(
            """
            SELECT item, repository, path, branch, base, base_commit, created_at, removed_at FROM worktrees
            WHERE item = ? AND repository = ? AND removed_at IS NULL
            """,
            [.text(item), .text(repository)]
        ).first.flatMap(Self.worktree)
    }

    /// Every recorded worktree, removed ones included, oldest first.
    public func worktrees() throws -> [WorktreeRecord] {
        try open().query(
            "SELECT item, repository, path, branch, base, base_commit, created_at, removed_at FROM worktrees ORDER BY created_at, item"
        ).compactMap(Self.worktree)
    }

    /// Records `record` as the item's worktree, replacing a removed one.
    func saveWorktree(_ record: WorktreeRecord) throws {
        try open().query(
            """
            INSERT INTO worktrees (item, repository, path, branch, base, base_commit, created_at, removed_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, NULL)
            ON CONFLICT (repository, item) DO UPDATE SET path = excluded.path, branch = excluded.branch,
                base = excluded.base, base_commit = excluded.base_commit, created_at = excluded.created_at,
                removed_at = NULL
            """,
            [
                .text(record.item), .text(record.repository), .text(record.path), .text(record.branch),
                .text(record.base), .text(record.baseCommit), .integer(Int64(record.createdAt.timeIntervalSince1970)),
            ])
    }

    func markWorktreeRemoved(item: String, repository: String, at date: Date) throws {
        try open().query(
            "UPDATE worktrees SET removed_at = ? WHERE item = ? AND repository = ?",
            [.integer(Int64(date.timeIntervalSince1970)), .text(item), .text(repository)])
    }

    private static func worktree(_ row: [SQLValue]) -> WorktreeRecord? {
        guard row.count == 8, case .text(let item) = row[0], case .text(let repository) = row[1],
              case .text(let path) = row[2], case .text(let branch) = row[3], case .text(let base) = row[4],
              case .text(let commit) = row[5], case .integer(let created) = row[6]
        else { return nil }
        var removed: Date?
        if case .integer(let seconds) = row[7] { removed = Date(timeIntervalSince1970: TimeInterval(seconds)) }
        return WorktreeRecord(
            item: item, repository: repository, path: path, branch: branch, base: base, baseCommit: commit,
            createdAt: Date(timeIntervalSince1970: TimeInterval(created)), removedAt: removed)
    }
}
