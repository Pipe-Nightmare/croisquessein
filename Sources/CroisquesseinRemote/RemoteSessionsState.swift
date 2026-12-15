import Foundation

/// The Studio's active sessions as display fields and counters only. Output, prompts, commands,
/// diffs and worktree paths stay on the host, and so does opening a worktree in Finder.
public struct RemoteSessionsState: Codable, Equatable, Sendable {
    /// The account a session runs on, by its provider's wire name.
    public enum Account: String, Codable, CaseIterable, Sendable {
        case claudeCode = "claude-code"
        case codex

        /// The product's own name. Not translated: it is the same in every locale.
        public var displayName: String {
            switch self {
            case .claudeCode: "Claude Code"
            case .codex: "Codex"
            }
        }
    }

    public enum Status: String, Codable, CaseIterable, Sendable {
        case running, stopped, parked, finished
    }

    /// How a session stands with a build lease or UI gate.
    public struct Lease: Codable, Equatable, Sendable {
        public enum State: String, Codable, CaseIterable, Sendable {
            case none, holding, waiting
        }

        public let state: State
        /// What the lease guards (`build`, `ui-gate`). Nil when unnamed.
        public let kind: String?

        public init(state: State, kind: String? = nil) {
            self.state = state
            self.kind = kind
        }

        public static let none = Lease(state: .none)
    }

    /// The counts of `git diff --shortstat`, never the diff.
    public struct Diffstat: Codable, Equatable, Sendable {
        public let files, insertions, deletions: Int

        public init(files: Int, insertions: Int = 0, deletions: Int = 0) {
            self.files = files
            self.insertions = insertions
            self.deletions = deletions
        }
    }

    public struct Row: Codable, Equatable, Sendable {
        /// Opaque and stable for one execution; a later execution of the same item has another.
        public let execution: String
        public let item: String
        /// The account it runs on: the new one once a hand-off has arrived.
        public let provider: Account
        public let status: Status
        /// Seconds from the start to the end, or to the host's "now" while running.
        public let elapsed: TimeInterval?
        public let tokens: Int?
        public let diffstat: Diffstat?
        public let lease: Lease
        /// The account the item is travelling to while a hand-off is under way.
        public let handoffTo: Account?

        package init(execution: String, item: String, provider: Account, status: Status, elapsed: TimeInterval?,
                     tokens: Int?, diffstat: Diffstat?, lease: Lease, handoffTo: Account? = nil) {
            self.execution = execution
            self.item = item
            self.provider = provider
            self.status = status
            self.elapsed = elapsed
            self.tokens = tokens
            self.diffstat = diffstat
            self.lease = lease
            self.handoffTo = handoffTo
        }
    }

    /// One stop this client asked for and what the Studio recorded for it (S-105). A read carries
    /// the reader's own recent stops, so an outcome whose reply was lost is confirmed by the host's
    /// record rather than guessed from a row that has gone.
    public struct StopReceipt: Codable, Hashable, Sendable {
        public let request: UUID
        public let execution: String
        /// Nil while the stop is still under way.
        public let result: RemoteActionReceipt.Result?

        package init(request: UUID, execution: String, result: RemoteActionReceipt.Result?) {
            self.request = request
            self.execution = execution
            self.result = result
        }
    }

    public let host: StudioIdentity
    /// Newest first, as the engine lists them.
    public let rows: [Row]
    public let now: Date?
    /// The reading client's own recent stops, newest first; never another client's.
    public let stops: [StopReceipt]

    package init(host: StudioIdentity, rows: [Row], now: Date?, stops: [StopReceipt] = []) {
        self.host = host
        self.rows = rows
        self.now = now
        self.stops = stops
    }
}

public protocol StudioSessionsReading: Sendable {
    func sessions(_ enrollment: Enrollment) async throws -> RemoteSessionsState
}

extension StudioClient: StudioSessionsReading {
    public func sessions(_ enrollment: Enrollment) async throws -> RemoteSessionsState {
        let request = Hello(version: Self.version, client: enrollment.client, secret: enrollment.secret, view: .sessions)
        let data = try await exchange(JSONEncoder().encode(request), enrollment: enrollment, limit: 1024 * 1024)
        guard let sessions = try? JSONDecoder().decode(RemoteSessionsState.self, from: data),
              sessions.host.version == Self.version else { throw RemoteFailure.incompatible }
        return sessions
    }
}
