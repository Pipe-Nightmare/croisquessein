import Darwin
import Foundation

/// How a session's verification stop went (SPEC.md, Safety → Clean stop).
public enum VerificationStopResult: Equatable, Sendable, CustomStringConvertible {
    /// The command ran and exited 0.
    case stopped
    /// No verification-stop command is set, so nothing ran.
    case notSet
    /// The command could not start, exited non-zero, was signalled or ran past its time limit.
    case failed(String)

    public var description: String {
        switch self {
        case .stopped: "stopped"
        case .notSet: "not set"
        case .failed(let reason): "failed: \(reason)"
        }
    }
}

extension VerificationStopResult: Codable {
    /// Encodes as `{"result": "stopped"}`, `{"result": "not set"}` or
    /// `{"result": "failed", "reason": …}`.
    private enum CodingKeys: String, CodingKey {
        case result, reason
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .stopped: try container.encode("stopped", forKey: .result)
        case .notSet: try container.encode("not set", forKey: .result)
        case .failed(let reason):
            try container.encode("failed", forKey: .result)
            try container.encode(reason, forKey: .reason)
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let result = try container.decode(String.self, forKey: .result)
        switch result {
        case "stopped": self = .stopped
        case "not set": self = .notSet
        case "failed": self = .failed(try container.decode(String.self, forKey: .reason))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .result, in: container, debugDescription: "unknown verification stop result '\(result)'")
        }
    }
}

/// Stops the verification a session started in its worktree, releasing what it holds (a build
/// lease, a booted simulator). `CleanStop` calls it once per stop.
public protocol VerificationAdapter: Sendable {
    func stopVerification(worktree: URL) async -> VerificationStopResult
}

/// The user's verification-stop command, a template set in Settings → Runs, such as the reference
/// setup's `verify-app.sh --stop --repo {worktree}`. `{worktree}` becomes the session's worktree
/// path, quoted for the shell, and the command runs as `/bin/sh -c <command>` in the home folder.
public struct CommandVerificationAdapter: VerificationAdapter {
    /// The placeholder the template names the worktree with.
    public static let worktreePlaceholder = "{worktree}"
    /// How long the command may run before its process group is killed.
    public static let timeLimit: Duration = .seconds(60)

    public let template: String
    public let runner: any ProcessRunner
    public let clock: any CroisquesseinClock
    public let home: URL
    /// The command's whole environment. By default `PATH` (the user's usual tool folders, then the
    /// system's) and `HOME`, nothing else, so no token in the app's environment reaches it.
    public let environment: [String: String]

    public init(
        template: String, runner: any ProcessRunner, clock: any CroisquesseinClock,
        home: URL = FileManager.default.homeDirectoryForCurrentUser, environment: [String: String]? = nil
    ) {
        self.template = template
        self.runner = runner
        self.clock = clock
        self.home = home
        self.environment = environment ?? [
            "PATH": "\(home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": home.path,
        ]
    }

    /// The command line for `worktree`: the template with each `{worktree}` replaced by the path
    /// in single quotes.
    public func command(for worktree: URL) -> String {
        template.replacingOccurrences(of: Self.worktreePlaceholder, with: Self.quoted(worktree.path))
    }

    public func stopVerification(worktree: URL) async -> VerificationStopResult {
        guard !template.trimmingCharacters(in: .whitespaces).isEmpty else { return .notSet }
        let request = ProcessRequest(
            executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", command(for: worktree)],
            environment: environment, workingDirectory: home)
        let process: RunningProcess
        do { process = try runner.start(request) } catch {
            return .failed("could not start: \(error)")
        }
        let clock = clock
        let exit: ProcessExit? = await withTaskGroup(of: ProcessExit?.self) { group in
            group.addTask {
                for await _ in process.lines {}
                return await process.exit()
            }
            group.addTask {
                do { try await clock.sleep(for: Self.timeLimit) } catch { return nil }
                return nil
            }
            let first = await group.next() ?? nil
            if first == nil { process.signal(SIGKILL) }
            group.cancelAll()
            return first
        }
        guard let exit else { return .failed("still running after \(Int(Self.timeLimit.timeInterval)) seconds; killed") }
        switch exit.reason {
        case .exited(0): return .stopped
        case .exited(let status):
            let detail = exit.stderr.split(separator: "\n").first.map { ": \($0)" } ?? ""
            return .failed("exit status \(status)\(detail)")
        case .signalled(let signal): return .failed("ended by signal \(signal)")
        }
    }

    /// `text` in single quotes, each single quote in it written as `'\''`.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
