import CroisquesseinKit
import Foundation

/// A throwaway git setup in a temporary folder: a bare `origin` whose `master` holds one commit,
/// and a clone of it, the repository a test works in. Git runs with a home of its own, so the
/// user's git config (signing, hooks, aliases) never reaches a test. Removed when dropped. Built
/// for worktrees (S-19); S-14 adds writing and committing a whole config source.
public final class TempRepo: @unchecked Sendable {
    public let folder: URL
    public let origin: URL
    /// The clone: the repository's main checkout.
    public let clone: URL
    /// The folder worktrees go in.
    public let worktreeRoot: URL
    public let git: Git

    /// Git's environment here: a private home, no system config, and a fixed author.
    public static func environment(home: URL) -> [String: String] {
        [
            "PATH": "/usr/bin:/bin", "HOME": home.path, "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Croisquessein Test", "GIT_AUTHOR_EMAIL": "test@croisquessein.invalid",
            "GIT_COMMITTER_NAME": "Croisquessein Test", "GIT_COMMITTER_EMAIL": "test@croisquessein.invalid",
        ]
    }

    private init(folder: URL, runner: any ProcessRunner) {
        self.folder = folder
        origin = folder.appendingPathComponent("origin.git", isDirectory: true)
        clone = folder.appendingPathComponent("repository", isDirectory: true)
        worktreeRoot = folder.appendingPathComponent("worktrees", isDirectory: true)
        git = Git(runner: runner, environment: Self.environment(home: folder.appendingPathComponent("home", isDirectory: true)))
    }

    /// Makes the bare origin with one commit on `master`, and clones it.
    public static func make(runner: any ProcessRunner = SystemProcessRunner()) async throws -> TempRepo {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-repo-\(UUID().uuidString)", isDirectory: true)
        let repo = TempRepo(folder: folder, runner: runner)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("home", isDirectory: true), withIntermediateDirectories: true)
        try await repo.git.run(["init", "--quiet", "--bare", "--initial-branch=master", repo.origin.path], in: folder)
        try await repo.git.run(["clone", "--quiet", repo.origin.path, repo.clone.path], in: folder)
        try await repo.commit("README.md", "# Fixture\n", message: "Start", in: repo.clone)
        try await repo.git.run(["push", "--quiet", "origin", "HEAD:master"], in: repo.clone)
        return repo
    }

    /// Writes `contents` to `file` in `checkout` and commits it.
    @discardableResult
    public func commit(_ file: String, _ contents: String, message: String, in checkout: URL) async throws -> String {
        try Data(contents.utf8).write(to: checkout.appendingPathComponent(file))
        try await git.run(["add", file], in: checkout)
        try await git.run(["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", message], in: checkout)
        return try await head(of: checkout)
    }

    /// Writes `contents` to `file` in `checkout`, making its folders, and commits nothing.
    public func write(_ file: String, _ contents: String, in checkout: URL) throws {
        let url = checkout.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
    }

    /// Copies every file in `fixture` into `checkout` and commits them all: a config source
    /// under git, for the render tests (S-14). Returns the new `HEAD`.
    @discardableResult
    public func commitFolder(_ fixture: URL, message: String, in checkout: URL) async throws -> String {
        let manager = FileManager.default
        for name in try manager.contentsOfDirectory(atPath: fixture.path) {
            let destination = checkout.appendingPathComponent(name)
            if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
            try manager.copyItem(at: fixture.appendingPathComponent(name), to: destination)
        }
        try await git.run(["add", "--all"], in: checkout)
        try await git.run(["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", message], in: checkout)
        return try await head(of: checkout)
    }

    public func head(of checkout: URL) async throws -> String {
        try await git.run(["rev-parse", "HEAD"], in: checkout).first ?? ""
    }

    /// Moves the remote on without the clone knowing: commits in a second clone and pushes it.
    /// Returns the remote's new tip.
    public func advanceRemote(_ file: String = "CHANGES.md", _ contents: String = "moved\n") async throws -> String {
        let other = folder.appendingPathComponent("other-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try await git.run(["clone", "--quiet", origin.path, other.path], in: folder)
        let tip = try await commit(file, contents, message: "Move the remote", in: other)
        try await git.run(["push", "--quiet", "origin", "HEAD:master"], in: other)
        return tip
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }
}
