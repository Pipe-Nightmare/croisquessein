import Foundation

/// One pull request's status, normalized by the configured forge command.
public struct PullRequestStatus: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case open, merged, closed }
    public enum MergeState: String, Codable, Sendable { case clean, behind, blocked, dirty, unknown }

    public struct Check: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable {
            case queued, running, passed, failed, cancelled, skipped, unknown
        }

        public let name: String
        public let state: State
        public let queuedAt: Date?
        public let startedAt: Date?
        public let logURL: String?
        /// Omitted by older wrappers, which report only the checks required to land.
        public let required: Bool?

        public init(
            name: String, state: State, queuedAt: Date? = nil, startedAt: Date? = nil, logURL: String? = nil,
            required: Bool? = nil
        ) {
            self.name = name
            self.state = state
            self.queuedAt = queuedAt
            self.startedAt = startedAt
            self.logURL = logURL
            self.required = required
        }
    }

    public let state: State
    public let mergeCommit: String?
    public let autoMerge: Bool
    public let mergeState: MergeState
    public let checks: [Check]

    var firstRequiredRunnerWait: TimeInterval? {
        guard let first = checks.first(where: { $0.required != false }),
              let queued = first.queuedAt, let started = first.startedAt, started >= queued else {
            return nil
        }
        return started.timeIntervalSince(queued)
    }

    public init(state: State, mergeCommit: String? = nil, autoMerge: Bool, mergeState: MergeState, checks: [Check] = []) {
        self.state = state
        self.mergeCommit = mergeCommit
        self.autoMerge = autoMerge
        self.mergeState = mergeState
        self.checks = checks
    }
}

public protocol PullRequestAdapter: Sendable {
    func read(number: Int, worktree: URL) async -> Result<PullRequestStatus, CommandFailure.Problem>
}

public struct PullRequestCommandAdapter: PullRequestAdapter {
    public let commandLine: String
    private let command: WorkSourceCommand

    public init(commandLine: String, runner: any ProcessRunner, clock: any CroisquesseinClock, home: URL) {
        self.commandLine = commandLine
        command = WorkSourceCommand(runner: runner, clock: clock, home: home)
    }

    public func read(number: Int, worktree: URL) async -> Result<PullRequestStatus, CommandFailure.Problem> {
        guard number > 0 else { return .failure(.unreadable("pull request number must be positive")) }
        let line = commandLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return .failure(.couldNotStart("pull request status command is unset")) }
        // Quote only the dynamic working directory. The operator supplies the command prefix.
        let directory = "'" + worktree.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return await command.run("cd \(directory) && \(line) \(number)").flatMap(Self.parse)
    }

    static func parse(_ output: String) -> Result<PullRequestStatus, CommandFailure.Problem> {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let status = try decoder.decode(PullRequestStatus.self, from: Data(output.utf8))
            guard status.checks.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                return .failure(.unreadable("a check has no name"))
            }
            return .success(status)
        } catch let error as DecodingError {
            return .failure(.unreadable(RowSlot<RunnerQueue>.reason(error, below: 0)))
        } catch {
            return .failure(.unreadable(String(describing: error)))
        }
    }
}
