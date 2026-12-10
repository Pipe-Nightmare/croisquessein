import Darwin
import Foundation

extension Provider {
    /// The provider's CLI as it is named on disk.
    public var executableName: String {
        switch self {
        case .claudeCode: "claude"
        case .codex: "codex"
        }
    }
}

/// The folders Croisquessein looks in for each CLI, in order. A user setting: an app opened from
/// Finder gets a minimal `PATH`, not the shell's, so Croisquessein never relies on `PATH`.
public struct CLISearchPath: Equatable, Codable, Sendable {
    /// Folders as the user wrote them; `~/` means the user's home.
    public var folders: [String]

    public init(folders: [String]) {
        self.folders = folders
    }

    /// Where the CLIs usually live: their own installers' `~/.local/bin`, then Homebrew's
    /// folder on Apple silicon and on Intel. Never one person's own path.
    public static let standard = CLISearchPath(folders: ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"])

    /// The `settings` key the path is stored under, as a JSON array of folders. No row means
    /// `standard`; an empty array means look nowhere.
    public static let settingKey = "cli.searchPath"

    /// The path as typed in Settings: folders separated by colons, as in `PATH`.
    public init(text: String) {
        folders = text.split(separator: ":")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public var text: String { folders.joined(separator: ":") }

    /// Stored as a bare array of folders, so the row reads plainly in `sqlite3`.
    public init(from decoder: any Decoder) throws {
        self.init(folders: try decoder.singleValueContainer().decode([String].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(folders)
    }

    /// Each folder as a URL, with `~` resolved against `home`.
    public func urls(home: URL) -> [URL] {
        folders.map { folder in
            if folder == "~" { return home }
            if folder.hasPrefix("~/") { return home.appendingPathComponent(String(folder.dropFirst(2)), isDirectory: true) }
            return URL(fileURLWithPath: folder, isDirectory: true)
        }
    }
}

/// Why a file with the CLI's name was passed over.
public enum CLIRejection: Equatable, Codable, Sendable {
    /// The file exists but cannot be run.
    case notExecutable(path: String)
    /// Something other than a file (a folder, say) has the CLI's name.
    case notAFile(path: String)
}

/// Why a CLI was found but its version could not be read.
public enum CLIVersionProblem: Equatable, Codable, Sendable {
    case couldNotStart(String)
    /// `--version` exited with this status; `detail` is the first line it wrote to standard error.
    case exited(Int32, detail: String)
    case signalled(Int32)
    case printedNothing
    /// `--version` was still running after the locator's time limit, and was killed.
    case timedOut
}

/// Whether one CLI was found, as the menu shows it ("Fail visible").
public enum CLIStatus: Equatable, Codable, Sendable {
    /// Not looked for yet.
    case checking
    case found(path: String, version: String)
    /// Found at `path`, but `--version` did not give a version.
    case versionUnreadable(path: String, problem: CLIVersionProblem)
    /// Not in any folder of the search path. `rejected` lists files with the right name that
    /// could not be used, with the reason.
    case notFound(rejected: [CLIRejection])
}

/// One provider's CLI and its status.
public struct CLIEntry: Equatable, Codable, Sendable {
    public var provider: Provider
    public var status: CLIStatus

    public init(provider: Provider, status: CLIStatus) {
        self.provider = provider
        self.status = status
    }

    /// Every provider, not yet looked for.
    public static let checking = Provider.allCases.map { CLIEntry(provider: $0, status: .checking) }
}

/// Finds each provider's CLI in the search path and asks it for `--version` through a
/// `ProcessRunner`. The first folder holding an executable file with the CLI's name wins.
public struct CLILocator: Sendable {
    /// Folders added after the search path in the child's `PATH`, so a script's `#!/usr/bin/env`
    /// line can find its interpreter. Never searched for the CLIs themselves.
    public static let systemPath = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    /// How long `--version` may run before it is killed.
    public static let versionTimeLimit: Duration = .seconds(10)

    private let runner: any ProcessRunner
    private let clock: any CroisquesseinClock
    private let home: URL

    public init(
        runner: any ProcessRunner = SystemProcessRunner(), clock: any CroisquesseinClock = SystemClock(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.runner = runner
        self.clock = clock
        self.home = home
    }

    /// Every provider's CLI, in `Provider.allCases` order.
    public func locateAll(in searchPath: CLISearchPath) async -> [CLIEntry] {
        var entries: [CLIEntry] = []
        for provider in Provider.allCases {
            entries.append(CLIEntry(provider: provider, status: await locate(provider, in: searchPath)))
        }
        return entries
    }

    public func locate(_ provider: Provider, in searchPath: CLISearchPath) async -> CLIStatus {
        let folders = searchPath.urls(home: home)
        var rejected: [CLIRejection] = []
        for folder in folders {
            let candidate = folder.appendingPathComponent(provider.executableName, isDirectory: false)
            switch Self.inspect(candidate) {
            case .missing:
                continue
            case .rejected(let reason):
                rejected.append(reason)
            case .executable:
                return await version(of: candidate, path: folders)
            }
        }
        return .notFound(rejected: rejected)
    }

    private enum Inspection {
        case missing, executable, rejected(CLIRejection)
    }

    /// Follows links, so a `claude` that links into an installer's own folder counts.
    private static func inspect(_ url: URL) -> Inspection {
        var info = stat()
        guard stat(url.path, &info) == 0 else {
            // A dangling link has a name but no target: report it like any unusable file.
            var link = stat()
            return lstat(url.path, &link) == 0 ? .rejected(.notAFile(path: url.path)) : .missing
        }
        guard info.st_mode & S_IFMT == S_IFREG else { return .rejected(.notAFile(path: url.path)) }
        guard access(url.path, X_OK) == 0 else { return .rejected(.notExecutable(path: url.path)) }
        return .executable
    }

    private func version(of executable: URL, path folders: [URL]) async -> CLIStatus {
        let path = executable.path
        var environment = ["PATH": (folders.map(\.path) + Self.systemPath).joined(separator: ":")]
        environment["HOME"] = home.path
        let request = ProcessRequest(executable: executable, arguments: ["--version"], environment: environment)
        let process: RunningProcess
        do { process = try runner.start(request) } catch {
            return .versionUnreadable(path: path, problem: .couldNotStart(String(describing: error)))
        }
        let clock = clock
        let outcome = await withTaskGroup(of: ProcessResult?.self) { group in
            group.addTask {
                var lines: [String] = []
                for await line in process.lines { lines.append(line) }
                return ProcessResult(lines: lines, exit: await process.exit())
            }
            group.addTask {
                do { try await clock.sleep(for: Self.versionTimeLimit) } catch { return nil }
                return nil
            }
            var finished: ProcessResult?
            for await result in group {
                if let result {
                    finished = result
                    group.cancelAll()
                    break
                }
                // The time limit came first: kill the child's whole group and stop waiting.
                process.signal(SIGKILL)
                group.cancelAll()
                break
            }
            return finished
        }
        guard let outcome else { return .versionUnreadable(path: path, problem: .timedOut) }
        switch outcome.exit.reason {
        case .signalled(let signal):
            return .versionUnreadable(path: path, problem: .signalled(signal))
        case .exited(let status) where status != 0:
            let detail = outcome.exit.stderr.split(separator: "\n").first.map(String.init) ?? ""
            return .versionUnreadable(path: path, problem: .exited(status, detail: detail))
        case .exited:
            guard let version = Self.version(from: outcome.lines) else {
                return .versionUnreadable(path: path, problem: .printedNothing)
            }
            return .found(path: path, version: version)
        }
    }

    /// The version in the first non-empty line: `2.1.0 (Claude Code)` gives `2.1.0`,
    /// `codex-cli 0.46.0` gives `0.46.0`. A line with no version number is kept whole.
    static func version(from lines: [String]) -> String? {
        guard let line = lines.lazy.map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty })
        else { return nil }
        if let match = line.range(of: #"[0-9]+(\.[0-9]+)+([-+][0-9A-Za-z.-]+)?"#, options: .regularExpression) {
            return String(line[match])
        }
        return line
    }
}
