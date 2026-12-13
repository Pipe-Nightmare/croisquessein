import Foundation
import Security
import CryptoKit
import CroisquesseinRemote

struct StudioCertificate: Codable {
    private let key: Data
    private let certificate: Data
    var pin: Data { Data(SHA256.hash(data: certificate)) }

    /// Issue the local certificate once. The private key passes through a pipe,
    /// never a file, command argument or environment variable.
    init(runner: any ProcessRunner) async throws {
        let signing = P256.Signing.PrivateKey()
        key = signing.x963Representation
        let request = ProcessRequest(
            executable: URL(fileURLWithPath: "/usr/bin/openssl"),
            arguments: ["req", "-new", "-x509", "-sha256", "-key", "/dev/stdin",
                        "-days", "3650", "-subj", "/CN=Croisquessein", "-outform", "PEM"],
            standardInput: Data(signing.pemRepresentation.utf8)
        )
        let result = try await runner.run(request)
        guard result.exit.succeeded, result.lines.first == "-----BEGIN CERTIFICATE-----",
              result.lines.last == "-----END CERTIFICATE-----",
              let der = Data(base64Encoded: result.lines.dropFirst().dropLast().joined())
        else { throw RemoteFailure.storage }
        certificate = der
    }

    func identity() throws -> sec_identity_t {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        guard let privateKey = SecKeyCreateWithData(key as CFData, attributes as CFDictionary, nil),
              let cert = SecCertificateCreateWithData(nil, certificate as CFData),
              let identity = SecIdentityCreate(nil, cert, privateKey),
              let result = sec_identity_create(identity) else { throw RemoteFailure.storage }
        return result
    }
}
