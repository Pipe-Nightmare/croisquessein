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
    public func check(worktree: URL, target: String = LandingCheck.target) async -> LandingCheckResult {
        do {
            try await git.run(["fetch", "--quiet", "origin"], in: worktree)
        } catch {
            return .couldNotCheck(String(describing: error))
        }
        let count: [String]
        do {
            count = try await git.run(["rev-list", "--count", "\(target)..HEAD"], in: worktree)
        } catch {
            return .couldNotCheck(String(describing: error))
        }
        guard let text = count.first?.trimmingCharacters(in: .whitespaces), let ahead = Int(text) else {
            return .couldNotCheck("git rev-list printed '\(count.joined(separator: " "))', not a count")
        }
        return ahead == 0 ? .confirmed : .notOnRemote(ahead: ahead)
    }
}

/// One entry of the repository's merge queue, as the merge queue command prints it
/// (`docs/ADAPTERS.md#outcomes`).
public struct MergeQueueEntry: Codable, Equatable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable {
        /// Still in the queue.
        case waiting
        /// The queue merged it.
        case landed
        /// The queue refused it; `blocker` and `log` say why.
        case rejected
    }

    /// The item's id.
    public var id: String
    /// The branch the queue holds for it, when the command names one.
    public var branch: String?
    public var state: State
    /// What stopped it, for a rejected entry.
    public var blocker: String?
    /// The queue's log for it: text, or where to read it.
    public var log: String?

    public init(id: String, branch: String? = nil, state: State, blocker: String? = nil, log: String? = nil) {
        self.id = id
        self.branch = branch
        self.state = state
        self.blocker = blocker
        self.log = log
    }

    private enum CodingKeys: String, CodingKey {
        case id, branch, state, blocker, log
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        guard !id.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "is empty")
        }
        branch = try container.decodeIfPresent(String.self, forKey: .branch)
        state = try container.decode(State.self, forKey: .state)
        blocker = try container.decodeIfPresent(String.self, forKey: .blocker)
        log = try container.decodeIfPresent(String.self, forKey: .log)
    }
}

/// The merge queue command's entries, and the refused rows with why.
public struct MergeQueueReading: Equatable, Sendable {
    public var entries: [MergeQueueEntry]
    public var refused: [Refusal]

    /// The entry for `item`, or nil when the queue does not list it.
    public func entry(_ item: String) -> MergeQueueEntry? {
        entries.first { $0.id == item }
    }
}

/// The merge queue adapter: runs Settings → Runs → Merge queue command the way the work-source
/// commands run (`/bin/sh -c`, `PATH` and `HOME` only, 60 seconds) and reads its JSON.
public struct MergeQueueAdapter: Sendable {
    private let command: WorkSourceCommand

    public init(command: WorkSourceCommand) {
        self.command = command
    }

    public func read(_ commandLine: String) async -> Result<MergeQueueReading, CommandFailure.Problem> {
        await command.run(commandLine).flatMap(Self.parse)
    }

    /// Reads the command's output. A bad row is refused, the rest kept; output that is not a
    /// merge queue at all is unreadable.
    public static func parse(_ output: String) -> Result<MergeQueueReading, CommandFailure.Problem> {
        struct Document: Decodable {
            let format: Int
            let entries: [RowSlot<MergeQueueEntry>]
        }
        return decodeDocument(Document.self, from: output, format: \.format).map { document in
            let (entries, refused) = RowSlot.split(document.entries)
            return MergeQueueReading(entries: entries, refused: refused)
        }
    }
}
