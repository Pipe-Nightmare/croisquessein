import Foundation

/// One runner kind's queue as the remote CI command printed it: the label a workflow asks for,
/// the jobs running and queued on it, and when the oldest queued job was queued.
public struct RunnerQueue: Codable, Equatable, Sendable, Identifiable {
    /// The runner label a workflow's `runs-on` names, such as `macos-latest` or `xcode-27`.
    public var name: String
    public var running: Int
    public var queued: Int
    /// When the oldest queued job was queued. Nil exactly when nothing is queued.
    public var oldestQueuedAt: Date?

    public var id: String { name }

    public init(name: String, running: Int, queued: Int, oldestQueuedAt: Date? = nil) {
        self.name = name
        self.running = running
        self.queued = queued
        self.oldestQueuedAt = queued > 0 ? oldestQueuedAt : nil
    }

    private enum CodingKeys: String, CodingKey {
        case name, running, queued, oldestQueuedAt
    }

    /// A row with an empty name, a negative count, or jobs queued but no oldest time is refused.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: container, debugDescription: "is empty")
        }
        let running = try container.decode(Int.self, forKey: .running)
        guard running >= 0 else {
            throw DecodingError.dataCorruptedError(forKey: .running, in: container, debugDescription: "is negative")
        }
        let queued = try container.decode(Int.self, forKey: .queued)
        guard queued >= 0 else {
            throw DecodingError.dataCorruptedError(forKey: .queued, in: container, debugDescription: "is negative")
        }
        let oldest = try container.decodeIfPresent(String.self, forKey: .oldestQueuedAt).map {
            try ISO8601Text.date($0, key: CodingKeys.oldestQueuedAt, in: container)
        }
        if queued > 0, oldest == nil {
            throw DecodingError.keyNotFound(
                CodingKeys.oldestQueuedAt,
                DecodingError.Context(codingPath: container.codingPath, debugDescription: "jobs are queued"))
        }
        self.init(name: name, running: running, queued: queued, oldestQueuedAt: oldest)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(running, forKey: .running)
        try container.encode(queued, forKey: .queued)
        try container.encodeIfPresent(oldestQueuedAt.map(ISO8601Text.text), forKey: .oldestQueuedAt)
    }
}

/// What one read of the remote CI queue gave: every runner kind listed, in the command's order,
/// and the rows it could not use, with why.
public struct RemoteCIOutput: Equatable, Sendable {
    public var runnerKinds: [RunnerQueue]
    public var refused: [Refusal]

    public init(runnerKinds: [RunnerQueue], refused: [Refusal] = []) {
        self.runnerKinds = runnerKinds
        self.refused = refused
    }
}

/// Where the account's remote CI queue comes from. The command adapter below is the one
/// Croisquessein ships; a test or a later source can stand in for it.
public protocol RemoteCIAdapter: Sendable {
    /// Reads the queue once, or says why it gave nothing usable.
    func read() async -> Result<RemoteCIOutput, CommandFailure.Problem>
}

/// The remote CI command adapter: runs the user's command (`docs/ADAPTERS.md#remote-ci-queue`)
/// as the work-source commands run, with the same shell, environment and time limit, and reads
/// its JSON. Croisquessein holds no forge token: the command brings its own.
public struct RemoteCICommandAdapter: RemoteCIAdapter {
    /// The newest output format this build reads.
    public static let currentFormat = 1

    public let commandLine: String
    private let command: WorkSourceCommand

    public init(commandLine: String, runner: any ProcessRunner, clock: any CroisquesseinClock, home: URL) {
        self.commandLine = commandLine
        command = WorkSourceCommand(runner: runner, clock: clock, home: home)
    }

    public func read() async -> Result<RemoteCIOutput, CommandFailure.Problem> {
        await command.run(commandLine).flatMap(Self.parse)
    }

    /// Reads the command's output. A row that cannot be used is refused and the rest kept;
    /// output that is not a remote CI queue at all, or of a newer format, is unreadable.
    public static func parse(_ output: String) -> Result<RemoteCIOutput, CommandFailure.Problem> {
        struct Document: Decodable {
            let format: Int
            let runnerKinds: [RowSlot<RunnerQueue>]
        }
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: Data(output.utf8))
        } catch let DecodingError.dataCorrupted(context) where context.codingPath.isEmpty {
            return .failure(.unreadable("not JSON: " + RowSlot<RunnerQueue>.reason(.dataCorrupted(context), below: 0)))
        } catch let error as DecodingError {
            return .failure(.unreadable(RowSlot<RunnerQueue>.reason(error, below: 0)))
        } catch {
            return .failure(.unreadable(String(describing: error)))
        }
        guard document.format <= currentFormat else {
            return .failure(.unreadable("format \(document.format) is newer than the \(currentFormat) this build reads"))
        }
        let (kinds, refused) = RowSlot.split(document.runnerKinds)
        return .success(RemoteCIOutput(runnerKinds: kinds, refused: refused))
    }
}
