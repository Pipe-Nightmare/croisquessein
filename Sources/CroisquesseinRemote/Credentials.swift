import Foundation
import Security
import Network

public enum RemoteFailure: Error, Equatable, Sendable {
    case unavailable, untrusted, refused, incompatible, storage, invalidAddress
}

/// Literal addresses only. No wildcard binds or name resolution after validation.
public struct StudioAddress: Codable, Equatable, Sendable {
    public let ip: String
    public let port: UInt16

    public init(ip: String, port: UInt16) {
        self.ip = ip
        self.port = port
    }

    public func endpoint() throws -> NWEndpoint {
        guard let address = IPv4Address(ip), let port = NWEndpoint.Port(rawValue: port), port != .any
        else { throw RemoteFailure.invalidAddress }
        let bytes = address.rawValue
        switch (bytes[0], bytes[1]) {
        case (127, _), (10, _), (172, 16...31), (192, 168), (100, 64...127):
            return .hostPort(host: .ipv4(address), port: port)
        default: throw RemoteFailure.invalidAddress
        }
    }
}

public struct Enrollment: Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let address: StudioAddress
    public let pin: Data
    public let client: UUID
    public let secret: Data
    public var description: String { "Enrollment(<private>)" }
    public var debugDescription: String { description }

    public init(address: StudioAddress, pin: Data, client: UUID, secret: Data) {
        self.address = address
        self.pin = pin
        self.client = client
        self.secret = secret
    }

    public init(code: String) throws {
        guard let bytes = Data(base64Encoded: code),
              let value = try? JSONDecoder().decode(Self.self, from: bytes),
              value.secret.count == 32, value.pin.count == 32 else { throw RemoteFailure.refused }
        _ = try value.address.endpoint()
        self = value
    }

    public func code() throws -> String { try JSONEncoder().encode(self).base64EncodedString() }
}

public protocol CredentialStorage: Sendable {
    func read() throws -> Data?
    func write(_ value: Data) throws
}

/// Host and client have distinct items owned by their respective executables.
public struct KeychainStorage: CredentialStorage {
    private let account: String
    public init(account: String) { self.account = account }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.pipe-nightmare.croisquessein.remote",
         kSecAttrAccount as String: account]
    }

    public func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw RemoteFailure.storage }
        return data
    }

    public func write(_ value: Data) throws {
        let attributes = [kSecValueData as String: value]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw RemoteFailure.storage }
    }
}

public final class MemoryStorage: CredentialStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    public init() {}
    public func read() -> Data? { lock.withLock { data } }
    public func write(_ value: Data) { lock.withLock { data = value } }
}
