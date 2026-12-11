import Foundation

/// One lease the lease status command reported for a session's worktree: a build lease or a UI
/// gate, held or waited on (`docs/ADAPTERS.md#lease-status`).
public struct Lease: Codable, Equatable, Sendable {
    /// Whether the worktree holds the lease or is queued for it.
    public enum State: String, Codable, Sendable {
        case holding
        case waiting
    }

    /// What the lease guards, as the command names it: `build` or `ui-gate` in the reference
    /// setup. Read as given; Croisquessein treats every kind alike.
    public var kind: String
    public var state: State
    /// The label the worker gave the lease, usually its item; nil when the command names none.
    public var label: String?
    /// When the worktree took or started waiting on the lease; nil when the command does not say.
    public var since: Date?

    public init(kind: String, state: State, label: String? = nil, since: Date? = nil) {
        self.kind = kind
        self.state = state
        self.label = label
        self.since = since
    }
}

/// How a session stood with the build lease and UI gate, strongest last: no reading at all, no
/// lease, a lease waited on, a lease held.
public enum LeaseUse: String, Codable, Sendable, Comparable, CaseIterable {
    /// No lease status command is set, or no reading succeeded.
    case notRead = "not read"
    /// Readings succeeded and showed no lease held or waited on.
    case none
    case waitedOn = "waited on"
    case held

    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public static func < (lhs: LeaseUse, rhs: LeaseUse) -> Bool { lhs.rank < rhs.rank }
}

/// One read of the lease status command.
public enum LeaseStatus: Equatable, Sendable, CustomStringConvertible {
    /// No command is set, so nothing ran: the user has no lease to wait on.
    case notSet
    /// The command answered: every lease the worktree holds or waits on, none when it is idle.
    case read([Lease])
    /// The command could not start, failed, timed out or printed something unreadable.
    case failed(String)

    /// What this reading shows: held beats waited on, which beats none.
    public var use: LeaseUse {
        switch self {
        case .notSet, .failed: .notRead
        case .read(let leases):
            if leases.contains(where: { $0.state == .holding }) { .held }
            else if leases.contains(where: { $0.state == .waiting }) { .waitedOn }
            else { .none }
        }
    }

    /// Whether a lease is held or waited on, which no-progress never counts against a session.
    public var inUse: Bool { use == .held || use == .waitedOn }

    public var description: String {
        switch self {
        case .notSet: "not set"
        case .read: use.rawValue
        case .failed(let reason): "failed: \(reason)"
        }
    }
}

/// Reads whether a session's worktree holds or waits on a build lease or UI gate, read only: it
/// never takes, renews or releases one. Runaway detection's no-progress rule asks it before
/// stopping a quiet session (SPEC.md, Safety → Runaway detection).
public protocol LeaseStatusAdapter: Sendable {
    func status(worktree: URL) async -> LeaseStatus
}

/// The user's lease status command (`docs/ADAPTERS.md#lease-status`), a template whose
/// `{worktree}` becomes the session's worktree path, quoted for the shell. It runs as the
/// work-source commands do (`/bin/sh -c` in the home folder, `PATH` and `HOME` only, a 60-second
/// limit) and prints Croisquessein's own lease JSON. The reference setup's `build-lease-status.sh`
/// sits behind a small wrapper on the maintainer's machine; that wrapper is not this repository's.
public struct CommandLeaseStatusAdapter: LeaseStatusAdapter {
    /// The newest output format this build reads.
    public static let currentFormat = 1

    public let template: String
    private let command: WorkSourceCommand

    public init(template: String, runner: any ProcessRunner, clock: any CroisquesseinClock, home: URL) {
        self.template = template
        command = WorkSourceCommand(runner: runner, clock: clock, home: home)
    }

    /// The command line for `worktree`: the template with each `{worktree}` replaced by the path
    /// in single quotes.
    public func command(for worktree: URL) -> String {
        template.replacingOccurrences(
            of: CommandVerificationAdapter.worktreePlaceholder,
            with: CommandVerificationAdapter.quoted(worktree.path))
    }

    public func status(worktree: URL) async -> LeaseStatus {
        guard !template.trimmingCharacters(in: .whitespaces).isEmpty else { return .notSet }
        switch await command.run(command(for: worktree)).flatMap(Self.parse) {
        case .success(let leases): return .read(leases)
        case .failure(let problem): return .failed(Self.describe(problem))
        }
    }

    /// One line for the problem, standard error included, as the work source words it.
    static func describe(_ problem: CommandFailure.Problem) -> String {
        switch problem {
        case .couldNotStart(let reason): "could not start: \(reason)"
        case .exited(let status, let stderr): stderr.isEmpty ? "exited \(status)" : "exited \(status): \(stderr)"
        case .signalled(let signal): "ended by signal \(signal)"
        case .timedOut: "timed out"
        case .unreadable(let reason): "unreadable output: \(reason)"
        }
    }

    /// Reads the command's output: `{"format": 1, "leases": [...]}`. Any lease it cannot read, or a
    /// newer format, makes the whole reading unreadable, so no-progress never stops a session on a
    /// lease it misread.
    public static func parse(_ output: String) -> Result<[Lease], CommandFailure.Problem> {
        struct Document: Decodable {
            let format: Int
            let leases: [Lease]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document: Document
        do {
            document = try decoder.decode(Document.self, from: Data(output.utf8))
        } catch let DecodingError.dataCorrupted(context) where context.codingPath.isEmpty {
            return .failure(.unreadable("not JSON: \(context.debugDescription)"))
        } catch {
            return .failure(.unreadable(Self.reason(error)))
        }
        guard document.format <= currentFormat else {
            return .failure(.unreadable("format \(document.format) is newer than the \(currentFormat) this build reads"))
        }
        return .success(document.leases)
    }

    private static func reason(_ error: any Error) -> String {
        guard let error = error as? DecodingError else { return String(describing: error) }
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context):
            let at = path(context)
            return "\(at.isEmpty ? "" : at + ": ")missing \(key.stringValue)"
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            return "\(path(context)): \(context.debugDescription)"
        @unknown default:
            return String(describing: error)
        }
    }
}
