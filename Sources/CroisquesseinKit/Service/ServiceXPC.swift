import Darwin
import Foundation
import os

/// A connection to the run service over XPC: to the agent's Mach service in the app, or to an
/// anonymous listener's endpoint in a test.
public final class XPCServiceConnection: ServiceConnection, @unchecked Sendable {
    private let connection: NSXPCConnection
    private let lock = NSLock()
    private var closed = false

    public init(_ connection: NSXPCConnection) {
        self.connection = connection
        connection.remoteObjectInterface = NSXPCInterface(with: ServiceXPCProtocol.self)
        connection.invalidationHandler = { [weak self] in self?.markClosed() }
        connection.resume()
    }

    public convenience init(machServiceName: String) {
        self.init(NSXPCConnection(machServiceName: machServiceName, options: []))
    }

    public func send(_ request: Data) async throws -> Data {
        if lock.withLock({ closed }) { throw ServiceConnectionError.invalidated }
        return try await withCheckedThrowingContinuation { continuation in
            let reply = ReplyOnce(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                reply.fail(Self.connectionError(error))
            }
            guard let service = proxy as? ServiceXPCProtocol else {
                reply.fail(.invalidated)
                return
            }
            service.handle(request) { reply.answer($0) }
        }
    }

    public func invalidate() {
        markClosed()
        connection.invalidate()
    }

    private func markClosed() {
        lock.withLock { closed = true }
    }

    /// An interrupted connection lost the agent mid-request; any other error means it is gone.
    static func connectionError(_ error: any Error) -> ServiceConnectionError {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSXPCConnectionInterrupted { return .interrupted }
        return .invalidated
    }
}

/// Resumes a continuation once, with whichever of the reply and the error handler comes first.
private final class ReplyOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, any Error>?

    init(_ continuation: CheckedContinuation<Data, any Error>) {
        self.continuation = continuation
    }

    func answer(_ data: Data) {
        take()?.resume(returning: data)
    }

    func fail(_ error: ServiceConnectionError) {
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<Data, any Error>? {
        lock.withLock {
            defer { continuation = nil }
            return continuation
        }
    }
}

/// Connects to the agent's Mach service, first asking `launcher` to load the agent if it is not
/// loaded yet.
public struct XPCServiceConnector: ServiceConnector {
    public let machServiceName: String
    public let launcher: AgentLauncher?

    public init(machServiceName: String, launcher: AgentLauncher? = nil) {
        self.machServiceName = machServiceName
        self.launcher = launcher
    }

    public func connect() async throws -> any ServiceConnection {
        try await launcher?.ensureLoaded()
        return XPCServiceConnection(machServiceName: machServiceName)
    }
}

/// Connects to a listener's endpoint, for an agent-less check of the XPC transport.
public struct XPCEndpointConnector: ServiceConnector, @unchecked Sendable {
    private let endpoint: NSXPCListenerEndpoint

    public init(endpoint: NSXPCListenerEndpoint) {
        self.endpoint = endpoint
    }

    public func connect() async throws -> any ServiceConnection {
        XPCServiceConnection(NSXPCConnection(listenerEndpoint: endpoint))
    }
}

/// The agent's side: accepts connections from the same user and hands each request to the one
/// `RunService`, so every client reaches the same engine.
public final class ServiceXPCListener: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    /// `log show --predicate 'subsystem == "com.pipe-nightmare.croisquessein"'` lists each client.
    static let log = Logger(subsystem: "com.pipe-nightmare.croisquessein", category: "service")
    private let listener: NSXPCListener
    private let exported: ExportedService

    public init(listener: NSXPCListener, service: RunService, remote: RemoteListener? = nil) {
        self.listener = listener
        exported = ExportedService(service: service, remote: remote)
        super.init()
        listener.delegate = self
    }

    /// Listens on the Mach service launchd holds for the agent's label.
    public convenience init(machServiceName: String, service: RunService, remote: RemoteListener? = nil) {
        self.init(listener: NSXPCListener(machServiceName: machServiceName), service: service, remote: remote)
    }

    /// Listens on an anonymous endpoint, reachable only from this process.
    public static func anonymous(service: RunService) -> ServiceXPCListener {
        ServiceXPCListener(listener: NSXPCListener.anonymous(), service: service)
    }

    public var endpoint: NSXPCListenerEndpoint { listener.endpoint }

    public func resume() {
        listener.resume()
    }

    public func invalidate() {
        listener.invalidate()
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // The Mach service lives in the user's own launchd domain; refuse anyone else regardless.
        guard connection.effectiveUserIdentifier == getuid() else {
            Self.log.error("refused a client of user \(connection.effectiveUserIdentifier, privacy: .public)")
            return false
        }
        Self.log.notice("accepted a client, process \(connection.processIdentifier, privacy: .public)")
        connection.exportedInterface = NSXPCInterface(with: ServiceXPCProtocol.self)
        connection.exportedObject = exported
        connection.resume()
        return true
    }
}

private final class ExportedService: NSObject, ServiceXPCProtocol, @unchecked Sendable {
    let service: RunService

    let remote: RemoteListener?

    init(service: RunService, remote: RemoteListener?) {
        self.remote = remote
        self.service = service
    }

    func handle(_ request: Data, reply: @escaping @Sendable (Data) -> Void) {
        let service = service
        if let remote, let admin = try? JSONDecoder().decode(StudioAdmin.self, from: request) {
            Task {
                let result = try? await remote.administer(admin)
                reply((try? JSONEncoder().encode(result)) ?? Data())
            }
        } else {
            Task { reply(await service.handle(wire: request)) }
        }
    }
}
