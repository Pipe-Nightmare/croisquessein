import CroisquesseinRemote
import Foundation
import CryptoKit
import Network

/// Administration is only dispatched by the same-user XPC listener.
public enum StudioAdmin: Codable, Sendable, Equatable {
    case status, enable(StudioAddress, String), disable, enroll, revoke(UUID)

    public func submit() async throws -> StudioStatus {
        let connection = XPCServiceConnection(machServiceName: ServiceIdentity.label())
        defer { connection.invalidate() }
        let response = try await connection.send(JSONEncoder().encode(self))
        return try JSONDecoder().decode(StudioStatus.self, from: response)
    }
}

public struct StudioStatus: Codable, Sendable {
    public let address: StudioAddress?
    public let name: String
    public let clients: [UUID]
    public let invitation: Enrollment?
    public let ready: Bool
}

public actor RemoteListener {
    private struct Configuration: Codable {
        var address: StudioAddress?
        var name = ""
        var certificate: StudioCertificate?
        var clients: [UUID: Data] = [:]
    }

    private let service: RunService
    private let storage: any CredentialStorage
    private let runner: any ProcessRunner
    private var issuing = false
    private var configuration: Configuration?
    private var listener: NWListener?
    private var ready = false
    private var closing: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]

    public init(service: RunService, fixture: Bool = false) {
        self.service = service
        runner = SystemProcessRunner()
        if fixture { storage = MemoryStorage() }
        else { storage = KeychainStorage(account: "studio") }
    }

    init(service: RunService, storage: any CredentialStorage, runner: any ProcessRunner = SystemProcessRunner()) {
        self.runner = runner
        self.service = service
        self.storage = storage
    }

    public func start() throws {
        guard configuration == nil else { return }
        let saved = try storage.read().map { try JSONDecoder().decode(Configuration.self, from: $0) } ?? Configuration()
        configuration = saved
        if saved.address != nil { try listen(saved) }
    }

    func administer(_ action: StudioAdmin) async throws -> StudioStatus {
        try start()
        guard !issuing else { throw RemoteFailure.unavailable }
        guard var config = configuration else { throw RemoteFailure.storage }
        var invitation: Enrollment?
        switch action {
        case .status: break
        case .disable:
            config.address = nil
            stop()
        case .enable(let address, let name):
            _ = try address.endpoint()
            guard !name.isEmpty, name.utf8.count <= 96 else { throw RemoteFailure.invalidAddress }
            config.address = address
            config.name = name
            if config.certificate == nil {
                issuing = true
                defer { issuing = false }
                config.certificate = try await StudioCertificate(runner: runner)
            }
        case .enroll:
            guard ready, let address = config.address, let pin = config.certificate?.pin
            else { throw RemoteFailure.unavailable }
            let client = UUID(), secret = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            config.clients[client] = Data(SHA256.hash(data: secret))
            invitation = Enrollment(address: address, pin: pin, client: client, secret: secret)
        case .revoke(let id):
            config.clients[id] = nil
        }
        if action != .status {
            try storage.write(JSONEncoder().encode(config))
            configuration = config
            if case .enable = action {
                stop()
                try listen(config)
            }
        }
        return StudioStatus(address: config.address, name: config.name,
                            clients: config.clients.keys.sorted { $0.uuidString < $1.uuidString },
                            invitation: invitation, ready: ready)
    }

    /// Wait for Network to release the endpoint before restarting on it.
    public func shutdown() async {
        guard let server = listener else { return }
        await withCheckedContinuation { continuation in
            closing[ObjectIdentifier(server)] = continuation
            stop()
        }
    }

    private func stop() {
        listener?.cancel()
        listener = nil
        ready = false
    }

    private func listen(_ config: Configuration) throws {
        guard let certificate = config.certificate, let address = config.address else { throw RemoteFailure.storage }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, try certificate.identity())
        let parameters = NWParameters(tls: tls)
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = try address.endpoint()
        let server = try NWListener(using: parameters)
        listener = server
        let id = ObjectIdentifier(server)
        server.stateUpdateHandler = { [weak self] state in
            Task { await self?.update(id, state: state) }
        }
        server.newConnectionHandler = { [weak self, weak server] connection in
            guard let server else { connection.cancel(); return }
            Task { await self?.answer(connection, on: server) }
        }
        server.start(queue: DispatchQueue(label: "Croisquessein.remote"))
    }

    private func update(_ id: ObjectIdentifier, state: NWListener.State) {
        if state == .cancelled { closing.removeValue(forKey: id)?.resume() }
        if let listener, id == ObjectIdentifier(listener) { ready = state == .ready }
    }

    private func answer(_ connection: NWConnection, on server: NWListener) async {
        Frame.start(connection)
        defer { connection.cancel() }
        do {
            let bytes = try await Frame.read(connection)
            guard listener === server, let config = configuration,
                  let hello = try? JSONDecoder().decode(Hello.self, from: bytes),
                  config.clients[hello.client] == Data(SHA256.hash(data: hello.secret)) else {
                // Close TLS cleanly without disclosing identity or version.
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                                completion: .idempotent)
                return
            }
            // A peer on an older version the Studio still answers is answered in that version's
            // words (B-22): its identity, and no reason it cannot read.
            let peer = hello.version, answered = StudioClient.answers(peer)
            let identity = StudioIdentity(version: answered ? peer : StudioClient.version, name: config.name)
            if answered, hello.action != nil || hello.unreadableAction {
                // Typed actions only (S-104); one that does not read changes nothing.
                // A dispatch (S-125) also answers with the chosen account and execution, or its reason.
                var outcome: RemoteDispatchOutcome?
                let result: RemoteActionReceipt.Result
                if let action = hello.action, case .dispatch = action.action {
                    (result, outcome) = await service.remoteDispatch(action, client: hello.client)
                } else if let action = hello.action {
                    result = await service.remoteAction(action, client: hello.client)
                } else {
                    result = .unlisted
                }
                let receipt = RemoteActionReceipt(
                    host: identity, request: hello.action?.id, result: result, dispatch: outcome?.readable(by: peer))
                try await Frame.send(JSONEncoder().encode(receipt), on: connection)
            } else if answered, let view = hello.view {
                let snapshot = await service.snapshot()
                let reply = switch view {
                case .board: try JSONEncoder().encode(RemoteBoardState(
                    snapshot: snapshot, host: identity, followed: await service.followedExecutions()))
                case .sessions: try JSONEncoder().encode(RemoteSessionsState(
                    snapshot: snapshot, host: identity, stops: await service.remoteStops(client: hello.client),
                    dispatches: await service.remoteDispatches(client: hello.client).map { $0.readable(by: peer) }))
                case .accounts: try JSONEncoder().encode(RemoteAccountsState(snapshot: snapshot, host: identity))
                }
                // A revocation or listener replacement can race the service read.
                guard listener === server, configuration?.clients[hello.client] == config.clients[hello.client]
                else { return }
                try await Frame.send(reply, on: connection)
            } else {
                try await Frame.send(JSONEncoder().encode(identity), on: connection)
            }
        } catch {
            // No request, credential or transport error belongs in diagnostics.
        }
    }
}
