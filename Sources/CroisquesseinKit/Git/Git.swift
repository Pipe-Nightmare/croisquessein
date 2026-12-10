import Foundation

/// `git`, run through a `ProcessRunner` like every other command (docs/ADAPTERS.md, Processes and
/// time), so tests can hand it a `FakeProcessRunner` or run the real one in a temporary folder.
public struct Git: Sendable {
    /// `/usr/bin/git`, which ships with macOS's developer tools.
    public static let standardExecutable = URL(fileURLWithPath: "/usr/bin/git")

    public let executable: URL
    public let runner: any ProcessRunner
    /// The child's whole environment. Fetching needs the user's `HOME`, for their git config and
    /// credential helper; nothing else of Croisquessein's own is passed.
    public let environment: [String: String]

    public init(
        executable: URL = Git.standardExecutable, runner: any ProcessRunner = SystemProcessRunner(),
        environment: [String: String]
    ) {
        self.executable = executable
        self.runner = runner
        self.environment = environment
    }

    /// The environment for the user's own repositories: a system `PATH` and `home`.
    public static func environment(home: URL) -> [String: String] {
        ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": home.path]
    }

    /// Runs `git <arguments>` in `folder` and returns its standard output, one line per element.
    /// A non-zero exit or a signal throws `GitError.failed` with git's standard error.
    @discardableResult
    public func run(_ arguments: [String], in folder: URL) async throws -> [String] {
        let result = try await runner.run(ProcessRequest(
            executable: executable, arguments: arguments, environment: environment, workingDirectory: folder))
        guard result.exit.succeeded else {
            let ending: String
            switch result.exit.reason {
            case .exited(let status): ending = "exit status \(status)"
            case .signalled(let signal): ending = "signal \(signal)"
            }
            throw GitError.failed(
                command: (["git"] + arguments).joined(separator: " "), ending: ending, stderr: result.exit.stderr)
        }
        return result.lines
    }

    /// The commit `ref` names, or nil when it names none.
    public func commit(_ ref: String, in folder: URL) async throws -> String? {
        do {
            return try await run(["rev-parse", "--verify", "--quiet", "\(ref)^{commit}"], in: folder).first
        } catch GitError.failed {
            return nil
        }
    }
}

public enum GitError: Error, Equatable, CustomStringConvertible {
    case failed(command: String, ending: String, stderr: String)

    public var description: String {
        switch self {
        case .failed(let command, let ending, let stderr):
            let detail = stderr.split(separator: "\n").first.map { ": \($0)" } ?? ""
            return "\(command) failed with \(ending)\(detail)"
        }
    }
}
