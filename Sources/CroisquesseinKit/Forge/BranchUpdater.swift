import Foundation

/// Brings a pull request up to date through the configured forge command.
public protocol BranchUpdater: Sendable {
    func update(number: Int, worktree: URL) async -> Result<Void, CommandFailure.Problem>
}

public struct BranchUpdateCommandAdapter: BranchUpdater {
    private let commandLine: String
    private let command: WorkSourceCommand

    public init(commandLine: String, runner: any ProcessRunner, clock: any CroisquesseinClock, home: URL) {
        self.commandLine = commandLine.trimmingCharacters(in: .whitespacesAndNewlines)
        command = WorkSourceCommand(runner: runner, clock: clock, home: home)
    }

    public func update(number: Int, worktree: URL) async -> Result<Void, CommandFailure.Problem> {
        guard number > 0 else { return .failure(.unreadable("pull request number must be positive")) }
        guard !commandLine.isEmpty else { return .failure(.couldNotStart("pull request update command is unset")) }
        let directory = "'" + worktree.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return await command.run("cd \(directory) && \(commandLine) \(number)").map { _ in () }
    }
}
