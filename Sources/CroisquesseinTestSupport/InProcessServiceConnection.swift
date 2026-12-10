import CroisquesseinKit
import Foundation

/// A connection to a `RunService` in the test's own process. Requests and answers are encoded
/// exactly as over XPC, so a message that round-trips here round-trips there.
public final class InProcessServiceConnection: ServiceConnection, @unchecked Sendable {
    private let service: RunService
    private let lock = NSLock()
    private var closed = false

    public init(service: RunService) {
        self.service = service
    }

    public var isInvalidated: Bool { lock.withLock { closed } }

    public func send(_ request: Data) async throws -> Data {
        if isInvalidated { throw ServiceConnectionError.invalidated }
        let answer = await service.handle(wire: request)
        if isInvalidated { throw ServiceConnectionError.interrupted }
        return answer
    }

    public func invalidate() {
        lock.withLock { closed = true }
    }

    /// A client of a new service in `folder`, for tests that need only one.
    public static func client(folder: URL, clock: any CroisquesseinClock = ManualClock()) -> ServiceClient {
        ServiceClient(connector: InProcessServiceConnector(service: RunService(folder: folder, clock: clock)))
    }
}

/// Hands out in-process connections to one service and keeps them, so a test can cut every
/// connection, as the agent's side going away would, while the service itself keeps running.
public final class InProcessServiceConnector: ServiceConnector, @unchecked Sendable {
    public let service: RunService
    private let lock = NSLock()
    private var made: [InProcessServiceConnection] = []

    public init(service: RunService) {
        self.service = service
    }

    /// Every connection made, oldest first.
    public var connections: [InProcessServiceConnection] { lock.withLock { made } }

    public func connect() async throws -> any ServiceConnection {
        let connection = InProcessServiceConnection(service: service)
        lock.withLock { made.append(connection) }
        return connection
    }

    /// Invalidates every connection made so far.
    public func invalidateAll() {
        connections.forEach { $0.invalidate() }
    }
}
