import Darwin
import Foundation

/// A repository's Lockkeeper identity and the folder holding its read-only status file.
public struct QueueStatusLocation: Equatable, Sendable {
    public var key: String
    public var home: URL

    public init(key: String, home: URL) {
        self.key = key
        self.home = home
    }
}

/// The part of a Lockkeeper observation that describes one branch's journey.
public struct QueueJourney: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case submitted, queued, held, batched, gating, landing, landed, rejected, conflict, withdrawn, unknown
        case needsIntervention = "needs-intervention"
    }

    public var state: State
    public var position: Int?
    public var behind: String?
    public var batch: String?
    public var tier: String?
    public var stage: String?
    public var elapsedSeconds: Double?
}

public enum QueueStatusIssue: String, Error, CaseIterable, Codable, Sendable, CustomStringConvertible {
    case missing, unreadable, oversized, undecodable, schema, wrongKey, future, expired

    public var description: String {
        switch self {
        case .missing: "Lockkeeper status file is missing"
        case .unreadable: "Lockkeeper status file is unreadable or not a regular file"
        case .oversized: "Lockkeeper status file exceeds 1 MiB"
        case .undecodable: "Lockkeeper status file cannot be decoded"
        case .schema: "Lockkeeper status file uses another schema"
        case .wrongKey: "Lockkeeper identity mismatch"
        case .future: "Lockkeeper status file was observed ahead of the clock"
        case .expired: "Lockkeeper status file has expired"
        }
    }
}

struct QueueObservation: Decodable, Sendable {
    typealias ReadError = QueueStatusIssue
    static let filename = "queue-observation-v2.json"
    static let maximumBytes = 1_048_576

    struct Item: Decodable, Sendable {
        var branch: String
        var state: QueueJourney.State
        var detail: String
        var statusCode: Int
        var position: Int?

        var confirmsLanding: Bool { state == .landed && statusCode == 0 }
    }

    struct Source: Decodable, Sendable {
        var key: String
    }

    struct Batch: Decodable, Sendable {
        struct Gate: Decodable, Sendable {
            var stage: String
            var elapsedSeconds: Double
        }

        var id: String
        var tier: String
        var members: [String]
        var gate: Gate?
    }

    struct Held: Decodable, Sendable {
        var branch: String
        var behind: String
    }

    struct Red: Decodable, Sendable {
        var failingTests: [String]
        var rejected: String
        var log: String
    }

    private struct Envelope: Decodable {
        var schema: String
    }

    private var source: Source
    private var observedAt: Double
    private var expiresAt: Double
    var items: [Item]
    private var batch: Batch?
    private var held: [Held]
    private var lastRed: Red?

    /// Read a single bounded snapshot. Opening with no-follow and nonblocking also rejects a
    /// symlink or FIFO that replaces the file just before the open.
    static func read(_ location: QueueStatusLocation, at date: Date) throws(ReadError) -> Self {
        let file = location.home.appendingPathComponent(filename)
        let descriptor = file.withUnsafeFileSystemRepresentation {
            guard let path = $0 else { return Int32(-1) }
            return Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        }
        guard descriptor >= 0 else { throw errno == ENOENT ? .missing : .unreadable }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw .unreadable }
        var data = Data()
        do {
            while data.count <= maximumBytes,
                  let chunk = try handle.read(upToCount: maximumBytes + 1 - data.count), !chunk.isEmpty {
                data.append(chunk)
            }
        } catch {
            throw .unreadable
        }
        guard data.count <= maximumBytes else { throw .oversized }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let envelope = try? decoder.decode(Envelope.self, from: data) else { throw .undecodable }
        guard envelope.schema == "lockkeeper-observation/v2" else { throw .schema }
        guard let observation = try? decoder.decode(Self.self, from: data),
              Set(observation.items.map(\.branch)).count == observation.items.count else { throw .undecodable }
        guard observation.source.key == location.key else { throw .wrongKey }
        guard observation.observedAt <= date.timeIntervalSince1970 else { throw .future }
        guard date.timeIntervalSince1970 < observation.expiresAt else { throw .expired }
        return observation
    }

    func journey(for item: Item) -> QueueJourney {
        let batch = batch.flatMap { $0.members.contains(item.branch) ? $0 : nil }
        return QueueJourney(
            state: item.state, position: item.position, behind: held.first { $0.branch == item.branch }?.behind,
            batch: batch?.id, tier: batch?.tier, stage: batch?.gate?.stage, elapsedSeconds: batch?.gate?.elapsedSeconds)
    }

    func rejection(for branch: String) -> Red? {
        lastRed.flatMap { $0.rejected == branch ? $0 : nil }
    }
}
