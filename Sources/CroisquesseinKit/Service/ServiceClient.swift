import Foundation

/// One open connection to the run service. It carries encoded requests and answers; once it
/// fails it stays failed, and the client makes a new one.
public protocol ServiceConnection: Sendable {
    /// Sends one encoded `ServiceRequest` and returns the encoded `ServiceResponse`. Throws
    /// `ServiceConnectionError` when the connection is gone.
    func send(_ request: Data) async throws -> Data
    /// Closes the connection. Every later `send` throws `.invalidated`.
    func invalidate()
}

/// Makes connections to the run service, starting it first if need be.
public protocol ServiceConnector: Sendable {
    func connect() async throws -> any ServiceConnection
}

public enum ServiceConnectionError: Error, Equatable, CustomStringConvertible {
    /// The connection was closed, by either side, or never reached the service.
    case invalidated
    /// The service went away while a request was in flight.
    case interrupted
    /// The answer could not be read.
    case unreadableResponse(String)
    /// The service could not be started.
    case launchFailed(String)
    /// The service read the request and refused it.
    case refused(String)

    public var description: String {
        switch self {
        case .invalidated: "the connection to the background service was closed"
        case .interrupted: "the background service went away"
        case .unreadableResponse(let reason): "the background service's answer could not be read: \(reason)"
        case .launchFailed(let reason): "the background service could not be started: \(reason)"
        case .refused(let reason): "the background service refused the request: \(reason)"
        }
    }

    /// Whether a new connection may succeed where this one failed.
    var reconnects: Bool {
        switch self {
        case .invalidated, .interrupted: true
        case .unreadableResponse, .launchFailed, .refused: false
        }
    }
}

/// The app's side of the run service: it sends requests over one connection and, when that
/// connection is lost, makes a new one and sends again, so it reads the same engine's state
/// rather than starting a second engine. Work requests keep the same identifier through a retry.
public actor ServiceClient {
    private let connector: any ServiceConnector
    private var connection: (any ServiceConnection)?
    /// How many connections this client has made.
    public private(set) var connections = 0

    public init(connector: any ServiceConnector) {
        self.connector = connector
    }

    /// Sends `request` and returns the state. A render is sent once because it rotates the canary.
    @discardableResult
    public func send(_ request: ServiceRequest) async throws -> ServiceState {
        switch try await exchange(request) {
        case .state(let state): return state
        case .snapshot, .work, .inboxAction, .markImprovementLanded, .notifications, .replay:
            throw ServiceConnectionError.unreadableResponse("expected a service state")
        case .refused(let reason): throw ServiceConnectionError.refused(reason)
        }
    }

    public func state() async throws -> ServiceState {
        try await send(.state)
    }

    /// What the window shows (S-77).
    public func snapshot() async throws -> CroisquesseinSnapshot {
        switch try await exchange(.snapshot) {
        case .snapshot(let snapshot): return snapshot
        case .state, .work, .inboxAction, .markImprovementLanded, .notifications, .replay:
            throw ServiceConnectionError.unreadableResponse("expected a snapshot")
        case .refused(let reason): throw ServiceConnectionError.refused(reason)
        }
    }

    /// Sends one board action. The ID is made once per user gesture and survives reconnect.
    public func work(_ action: WorkAction, requestID: UUID = UUID()) async throws -> WorkAnswer {
        switch try await exchange(.work(action, requestID: requestID)) {
        case .work(let answer): return answer
        case .refused(let reason): throw ServiceConnectionError.refused(reason)
        case .state, .snapshot, .inboxAction, .markImprovementLanded, .notifications, .replay:
            throw ServiceConnectionError.unreadableResponse("expected a work answer")
        }
    }

    /// Answers an attended run's open gate or digest (S-88).
    @discardableResult
    public func answerCheckpoint(
        run: String, number: Int, answer: RunCheckpoint.Answer, requestID: UUID = UUID()
    ) async throws -> ServiceState {
        try await send(.answerCheckpoint(run: run, number: number, answer: answer, requestID: requestID))
    }

    /// Sends one inbox action (S-88). The ID is made once per user gesture and survives reconnect.
    @discardableResult
    public func inboxAction(
        _ action: InboxAction, entryID: String, requestID: UUID = UUID()
    ) async throws -> InboxActionStatus? {
        switch try await exchange(.inboxAction(action, entryID: entryID, requestID: requestID)) {
        case .inboxAction(let answer): return answer.status
        case .refused(let reason): throw ServiceConnectionError.refused(reason)
        case .state, .snapshot, .work, .markImprovementLanded, .notifications, .replay:
            throw ServiceConnectionError.unreadableResponse("expected an inbox action answer")
        }
    }

    /// Marks an accepted improvement as landed by hand (S-91). The ID survives reconnect.
    @discardableResult
    public func markImprovementLanded(
        fingerprint: String, requestID: UUID = UUID()
    ) async throws -> Bool {
        switch try await exchange(.markImprovementLanded(fingerprint: fingerprint, requestID: requestID)) {
        case .markImprovementLanded(let marked): return marked
        case .refused(let reason): throw ServiceConnectionError.refused(reason)
        case .state, .snapshot, .work, .inboxAction, .notifications, .replay:
            throw ServiceConnectionError.unreadableResponse("expected a mark-landed answer")
        }
    }

    /// `run`'s decisions judged again under `settings` (S-151). Reads only, so it is sent again on
    /// reconnect; a refusal, such as the store not being open, is thrown.
    public func replay(run: String, settings: ReplaySettings = ReplaySettings()) async throws -> ReplayReport {
        switch try await exchange(.replay(run: run, settings: settings)) {
        case .replay(let report): return report
        case .refused(let reason): throw ServiceConnectionError.refused(reason)
        case .state, .snapshot, .work, .inboxAction, .markImprovementLanded, .notifications:
            throw ServiceConnectionError.unreadableResponse("expected a replay")
        }
    }

    /// Reads pending, due and posted notifications from the background agent (S-90).
    public func notifications() async throws -> NotificationsState {
        switch try await exchange(.notifications) {
        case .notifications(let state): return state
        case .refused(let reason): throw ServiceConnectionError.refused(reason)
        case .state, .snapshot, .work, .inboxAction, .markImprovementLanded, .replay:
            throw ServiceConnectionError.unreadableResponse("expected a notifications state")
        }
    }

    /// Marks notifications as posted once the app's notifier has delivered them (S-90).
    @discardableResult
    public func markNotificationsPosted(_ ids: [String]) async throws -> NotificationsState {
        switch try await exchange(.markNotificationsPosted(ids)) {
        case .notifications(let state): return state
        case .refused(let reason): throw ServiceConnectionError.refused(reason)
        case .state, .snapshot, .work, .inboxAction, .markImprovementLanded, .replay:
            throw ServiceConnectionError.unreadableResponse("expected a notifications state")
        }
    }

    /// Sends `request`. When the connection is lost, retry once if it is safe to send it twice.
    private func exchange(_ request: ServiceRequest) async throws -> ServiceResponse {
        let data = try ServiceWire.encode(request)
        do {
            return try await send(data, over: try await currentConnection())
        } catch let error as ServiceConnectionError where error.reconnects {
            drop()
            guard request != .renderConfig else { throw error }
            return try await send(data, over: try await currentConnection())
        }
    }

    /// Closes the current connection; the next request makes a new one.
    public func disconnect() {
        drop()
    }

    private func currentConnection() async throws -> any ServiceConnection {
        if let connection { return connection }
        let made = try await connector.connect()
        connection = made
        connections += 1
        return made
    }

    private func drop() {
        connection?.invalidate()
        connection = nil
    }

    private func send(_ data: Data, over connection: any ServiceConnection) async throws -> ServiceResponse {
        let answer = try await connection.send(data)
        do {
            return try ServiceWire.decode(ServiceResponse.self, from: answer)
        } catch {
            // An empty answer is what a connection that died mid-reply leaves.
            if answer.isEmpty { throw ServiceConnectionError.interrupted }
            throw ServiceConnectionError.unreadableResponse(String(describing: error))
        }
    }
}
