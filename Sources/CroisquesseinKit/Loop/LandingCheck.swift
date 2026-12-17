import Foundation

/// What a landing check found (SPEC.md, Outcomes: *landed* is confirmed on the remote).
public enum LandingCheckResult: Equatable, Sendable, CustomStringConvertible {
    /// `git rev-list --count origin/master..HEAD` printed 0 after a fetch: every commit on the
    /// worktree's `HEAD` is on the remote.
    case confirmed
    /// `HEAD` holds this many commits the remote does not.
    case notOnRemote(ahead: Int)
    /// The fetch or the count could not run, with why. Neither a landing nor a failed one.
    case couldNotCheck(String)

    public var description: String {
        switch self {
        case .confirmed: "origin/master..HEAD counts 0 after a fetch"
        case .notOnRemote(let ahead):
            "origin/master..HEAD counts \(ahead) after a fetch: \(ahead == 1 ? "a commit is" : "\(ahead) commits are") not on the remote"
        case .couldNotCheck(let reason): "could not check the remote: \(reason)"
        }
    }
}

/// Confirms a worker's "landed" on the remote, mechanically: fetch, then count the commits on the
/// worktree's `HEAD` that `origin/master` lacks. Git runs through `Git`, so tests use `TempRepo`'s
/// bare origin. Croisquessein pushes nothing here.
public struct LandingCheck: Sendable {
    /// The branch a landing reaches.
    public static let target = "origin/master"

    public let git: Git

    public init(git: Git) {
        self.git = git
    }

    /// `git fetch --quiet origin`, then `git rev-list --count <target>..HEAD`, in `worktree`.
    public func check(worktree: URL, target: String = LandingCheck.target, commit: String = "HEAD") async -> LandingCheckResult {
        do {
            try await git.run(["fetch", "--quiet", "origin"], in: worktree)
        } catch {
            return .couldNotCheck(String(describing: error))
        }
        let count: [String]
        do {
            count = try await git.run(["rev-list", "--count", "\(target)..\(commit)"], in: worktree)
        } catch {
            return .couldNotCheck(String(describing: error))
        }
        guard let text = count.first?.trimmingCharacters(in: .whitespaces), let ahead = Int(text) else {
            return .couldNotCheck("git rev-list printed '\(count.joined(separator: " "))', not a count")
        }
        return ahead == 0 ? .confirmed : .notOnRemote(ahead: ahead)
    }
}

extension LandingCheckResult {
    /// The branch's distance from the remote: commits `HEAD` holds that the target lacks, 0 once
    /// confirmed, nil when the check could not count them (S-138).
    public var ahead: Int? {
        switch self {
        case .confirmed: 0
        case .notOnRemote(let ahead): ahead
        case .couldNotCheck: nil
        }
    }

    /// Only a count of 0 matches a landing. A failed fetch, or a remote that moved on without the
    /// branch (an unrelated merge), never does (S-138).
    public var matches: Bool { self == .confirmed }
}
