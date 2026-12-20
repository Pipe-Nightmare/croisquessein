import CryptoKit
import Foundation
import Network
import Security

/// One length-prefixed request and reply per TLS connection. Limit allocation
/// before decoding. Neither endpoint accepts an unbounded stream or a second frame.
package enum Frame {
    package static func read(_ connection: NWConnection, limit: Int = 4096) async throws -> Data {
        let header = try await receive(4, on: connection)
        let size = header.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...limit).contains(size) else { throw RemoteFailure.refused }
        return try await receive(size, on: connection)
    }

    private static func receive(_ count: Int, on connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { bytes, _, end, error in
                if let bytes, bytes.count == count {
                    continuation.resume(returning: bytes)
                } else {
                    continuation.resume(throwing: end && error == nil ? RemoteFailure.refused : .unavailable)
                }
            }
        }
    }

    package static func send(_ data: Data, on connection: NWConnection) async throws {
        let header = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: header + data, completion: .contentProcessed { error in
                if error == nil { continuation.resume() }
                else { continuation.resume(throwing: RemoteFailure.unavailable) }
            })
        }
    }

    package static func start(_ connection: NWConnection) {
        let queue = DispatchQueue.global(qos: .userInitiated)
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 8) { [weak connection] in connection?.cancel() }
    }
}

package struct Hello: Codable, Sendable {
    package enum View: String, Codable, Sendable { case board, sessions, accounts }
    package let view: View?
    /// A remote action (S-104), in place of a view.
    package let action: RemoteActionRequest?
    /// True when the request carried an action that does not decode as a listed one. The
    /// credential still decides whether anything answers it.
    package let unreadableAction: Bool
    package init(version: Int, client: UUID, secret: Data, view: View? = nil, action: RemoteActionRequest? = nil) {
        self.view = view
        self.action = action
        unreadableAction = false
        self.version = version
        self.client = client
        self.secret = secret
    }
    package let version: Int
    package let client: UUID
    package let secret: Data

    private enum CodingKeys: String, CodingKey { case view, action, version, client, secret }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        view = try container.decodeIfPresent(View.self, forKey: .view)
        version = try container.decode(Int.self, forKey: .version)
        client = try container.decode(UUID.self, forKey: .client)
        secret = try container.decode(Data.self, forKey: .secret)
        // An unlisted or malformed action must not read as a bad credential: keep the hello.
        let read = try? container.decodeIfPresent(RemoteActionRequest.self, forKey: .action)
        // A dispatch carries nothing beside the credential and itself (S-125): no view, account or
        // command rides along in the hello either.
        if case .dispatch = read?.action,
           try StrictKeys.names(decoder) != ["action", "client", "secret", "version"] {
            action = nil
        } else {
            action = read
        }
        unreadableAction = container.contains(.action) && action == nil
    }
}

public struct StudioIdentity: Codable, Equatable, Sendable {
    public let version: Int
    public let name: String
    public init(version: Int, name: String) {
        self.version = version
        self.name = name
    }
}

public protocol StudioConnecting: Sendable {
    func connect(_ enrollment: Enrollment) async throws -> StudioIdentity
}

public struct StudioClient: StudioConnecting {
    /// 2 adds the Sessions view (S-102); 3 the Board's recent outcomes (S-101); 4 the Accounts view
    /// (S-103); 5 account pause and resume (S-104); 6 a clean stop of one session (S-105); 7 the
    /// dispatch of one Board item by its target (S-125); 8 the canary wait (B-22). The Studio also
    /// answers a peer on any version from `oldest`, in that version's words, so an installed client
    /// keeps working after the Studio updates. A peer on another version gets only the identity reply.
    public static let version = 8
    /// The oldest version the Studio still answers in full (B-22).
    public static let oldest = 7
    /// Whether the Studio answers a peer that announces `version` in full.
    public static func answers(_ version: Int) -> Bool { (oldest...Self.version).contains(version) }
    public init() {}

    public func connect(_ enrollment: Enrollment) async throws -> StudioIdentity {
        try await hello(enrollment, version: Self.version)
    }

    package func hello(_ enrollment: Enrollment, version: Int) async throws -> StudioIdentity {
        let request = Hello(version: version, client: enrollment.client, secret: enrollment.secret)
        let data = try await exchange(JSONEncoder().encode(request), enrollment: enrollment)
        guard let identity = try? JSONDecoder().decode(StudioIdentity.self, from: data),
              identity.version == version else { throw RemoteFailure.incompatible }
        return identity
    }

    package func exchange(_ data: Data, enrollment: Enrollment, limit: Int = 4096) async throws -> Data {
        let tls = NWProtocolTLS.Options()
        let check = CertificateCheck(pin: enrollment.pin)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            complete(check.verify(sec_trust_copy_ref(trust).takeRetainedValue()))
        }, .global())
        let connection = NWConnection(to: try enrollment.address.endpoint(), using: NWParameters(tls: tls))
        Frame.start(connection)
        defer { connection.cancel() }
        do {
            try await Frame.send(data, on: connection)
            return try await Frame.read(connection, limit: limit)
        } catch {
            if check.rejected { throw RemoteFailure.untrusted }
            throw error
        }
    }
}

/// The setup pin is the trust anchor for this private, self-signed endpoint.
private final class CertificateCheck: @unchecked Sendable {
    private let pin: Data
    private let lock = NSLock()
    private var mismatch = false
    var rejected: Bool { lock.withLock { mismatch } }
    init(pin: Data) { self.pin = pin }

    func verify(_ trust: SecTrust) -> Bool {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first,
              Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)) == pin else {
            lock.withLock { mismatch = true }
            return false
        }
        return true
    }
}
