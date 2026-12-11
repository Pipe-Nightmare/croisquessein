import Foundation

/// One running process as `ps` lists it: its id, its parent's, its process group and its command
/// line.
public struct ProcessEntry: Equatable, Sendable {
    public var pid: Int32
    public var parent: Int32
    public var group: Int32
    /// The command line as `ps` prints it: the arguments joined by spaces.
    public var command: String

    public init(pid: Int32, parent: Int32, group: Int32, command: String) {
        self.pid = pid
        self.parent = parent
        self.group = group
        self.command = command
    }

    /// The names the process may be known by: its first argument's last path component, and the
    /// second's too, since a script runs as `bash /path/to/claude` and a Node CLI as
    /// `node /path/to/claude`.
    public var names: [String] {
        command.split(separator: " ", omittingEmptySubsequences: true).prefix(2).map {
            String($0.split(separator: "/").last ?? $0)
        }
    }

    /// Whether the process is one of the agent CLIs named in `executables`, such as `claude` or
    /// `codex`.
    public func isAgent(_ executables: Set<String>) -> Bool {
        names.contains { executables.contains($0) }
    }
}

/// Reads the processes that descend from a session's process group (S-24), read only: it never
/// signals anything. A descendant is any process in the group, or any process whose parent is a
/// descendant, so a child that moved to a group of its own is still counted.
public struct ProcessTree: Sendable {
    public let runner: any ProcessRunner
    /// The `ps` it runs. Always `/bin/ps`, never one found on a search path.
    public let executable: URL

    public init(runner: any ProcessRunner = SystemProcessRunner(), executable: URL = URL(fileURLWithPath: "/bin/ps")) {
        self.runner = runner
        self.executable = executable
    }

    /// Every process on the machine, or the reason `ps` could not list them.
    public func processes() async -> Result<[ProcessEntry], ProcessTreeError> {
        let request = ProcessRequest(
            executable: executable, arguments: ["-axww", "-o", "pid=,ppid=,pgid=,args="],
            environment: ["PATH": "/usr/bin:/bin", "LC_ALL": "C"])
        do {
            let result = try await runner.run(request)
            guard result.exit.succeeded else {
                return .failure(.failed(result.exit.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            return .success(Self.parse(result.lines))
        } catch {
            return .failure(.couldNotStart(String(describing: error)))
        }
    }

    /// The descendants of `group`, its leader left out: the processes the session started.
    public func descendants(ofGroup group: Int32) async -> Result<[ProcessEntry], ProcessTreeError> {
        await processes().map { Self.descendants(ofGroup: group, in: $0) }
    }

    /// Reads `ps -o pid=,ppid=,pgid=,args=` lines. A line it cannot read is skipped.
    public static func parse(_ lines: [String]) -> [ProcessEntry] {
        lines.compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count >= 3, let pid = Int32(fields[0]), let parent = Int32(fields[1]),
                  let group = Int32(fields[2])
            else { return nil }
            let command = fields.count == 4 ? fields[3].trimmingCharacters(in: .whitespaces) : ""
            return ProcessEntry(pid: pid, parent: parent, group: group, command: command)
        }
    }

    /// The processes in `group`, and every process descending from one of them, leaving out the
    /// group's leader (the process whose id is the group's).
    public static func descendants(ofGroup group: Int32, in entries: [ProcessEntry]) -> [ProcessEntry] {
        var members = Set(entries.filter { $0.group == group }.map(\.pid))
        var grew = true
        while grew {
            grew = false
            for entry in entries where !members.contains(entry.pid) && members.contains(entry.parent) {
                members.insert(entry.pid)
                grew = true
            }
        }
        return entries.filter { members.contains($0.pid) && $0.pid != group }
    }
}

/// Why the process list could not be read.
public enum ProcessTreeError: Error, Equatable, Sendable, CustomStringConvertible {
    case couldNotStart(String)
    case failed(String)

    public var description: String {
        switch self {
        case .couldNotStart(let reason): "could not start ps: \(reason)"
        case .failed(let stderr): stderr.isEmpty ? "ps failed" : "ps failed: \(stderr)"
        }
    }
}
