import Foundation

/// The Studio's account capacity as display fields only: each window's figure, its source
/// category and reset, the cooldown, the pause and the running worker count. Read failures, notes,
/// status-file paths, usage commands, rules, canaries and capacity evidence stay on the host.
public struct RemoteAccountsState: Codable, Equatable, Sendable {
    /// A window a provider limits an account's usage by.
    public enum Window: String, Codable, CaseIterable, Sendable {
        case fiveHour = "five-hour"
        case weekly
    }

    /// Where a figure came from, as a category: never the file or command that gave it.
    public enum Source: String, Codable, CaseIterable, Sendable {
        case reported, estimated, inferred
    }

    /// One window's figure, or no figure at all.
    public struct Figure: Codable, Equatable, Sendable {
        public let window: Window
        /// Percent used; nil when the Studio has no figure. Can pass 100.
        public let usedPercent: Double?
        /// Nil with no figure.
        public let source: Source?
        public let resetsAt: Date?

        package init(window: Window, usedPercent: Double?, source: Source?, resetsAt: Date?) {
            self.window = window
            self.usedPercent = usedPercent
            self.source = usedPercent == nil ? nil : source
            self.resetsAt = resetsAt
        }
    }

    /// An account cooling after a limit error, until `until`.
    public struct Cooling: Codable, Equatable, Sendable {
        public let window: Window
        public let until: Date

        package init(window: Window, until: Date) {
            self.window = window
            self.until = until
        }
    }

    public struct Account: Codable, Equatable, Sendable {
        public let provider: RemoteSessionsState.Account
        /// Every window, in `Window` order.
        public let windows: [Figure]
        public let cooling: Cooling?
        /// A paused account gets no new work; its running sessions carry on.
        public let paused: Bool
        /// Sessions running on the account.
        public let workers: Int

        package init(provider: RemoteSessionsState.Account, windows: [Figure], cooling: Cooling?, paused: Bool,
                     workers: Int) {
            self.provider = provider
            self.windows = Window.allCases.map { kind in
                windows.first { $0.window == kind } ?? Figure(window: kind, usedPercent: nil, source: nil, resetsAt: nil)
            }
            self.cooling = cooling
            self.paused = paused
            self.workers = max(0, workers)
        }
    }

    public let host: StudioIdentity
    /// In the Studio's account order.
    public let accounts: [Account]
    /// The Studio's clock when it read the state: every countdown runs from it, never the client's.
    public let now: Date?

    package init(host: StudioIdentity, accounts: [Account], now: Date?) {
        self.host = host
        self.accounts = accounts
        self.now = now
    }
}

public protocol StudioAccountsReading: Sendable {
    func accounts(_ enrollment: Enrollment) async throws -> RemoteAccountsState
}

extension StudioClient: StudioAccountsReading {
    public func accounts(_ enrollment: Enrollment) async throws -> RemoteAccountsState {
        let request = Hello(version: Self.version, client: enrollment.client, secret: enrollment.secret, view: .accounts)
        let data = try await exchange(JSONEncoder().encode(request), enrollment: enrollment, limit: 64 * 1024)
        guard let accounts = try? JSONDecoder().decode(RemoteAccountsState.self, from: data),
              accounts.host.version == Self.version else { throw RemoteFailure.incompatible }
        return accounts
    }
}
