#if DEBUG && os(macOS)
import CroisquesseinRemote
import CryptoKit
import Foundation
import Security

/// A one-shot agent mode that proves a rebuilt, signed agent can read the item an earlier
/// build wrote, with no prompt (B-15). It writes or reads one
/// disposable enrollment through `KeychainStorage`, in a throwaway file keychain only, with
/// user interaction off, prints the keychain's status and the item's digest, and exits.
/// Compiled out of release builds.
public enum KeychainProbe {
    public static let modeKey = "CroisquesseinKeychainProbe"
    public static let keychainKey = "CroisquesseinProbeKeychain"
    /// Never the agent's own `studio` item, even in the throwaway keychain.
    static let account = "studio-b15-probe"

    /// Runs the probe when the arguments ask for it and returns its exit code; nil otherwise.
    public static func runIfRequested(_ arguments: [String: Any] = UserDefaults.standard
        .volatileDomain(forName: UserDefaults.argumentDomain)) -> Int32? {
        guard let mode = arguments[modeKey] as? String else { return nil }
        guard let path = arguments[keychainKey] as? String, path.hasPrefix("/"),
              !path.contains("login.keychain"), FileManager.default.fileExists(atPath: path) else {
            print("keychain-probe: -\(keychainKey) must name an existing throwaway keychain file")
            return 2
        }
        let storage = KeychainStorage(account: account, throwawayKeychain: path)
        SecKeychainSetUserInteractionAllowed(false)
        var interaction = DarwinBoolean(true)
        SecKeychainGetUserInteractionAllowed(&interaction)
        print("keychain-probe: interaction allowed \(interaction.boolValue)")
        switch mode {
        case "write":
            let enrollment = Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 9), pin: random(),
                                        client: UUID(), secret: random())
            do {
                let data = try JSONEncoder().encode(enrollment)
                try storage.write(data)
                print("keychain-probe: wrote \(data.count) bytes, sha256 \(digest(data))")
                return 0
            } catch {
                print("keychain-probe: write failed, status \(storage.copy().status)")
                return 1
            }
        case "read":
            let (status, data) = storage.copy()
            print("keychain-probe: read status \(status)"
                + (data.map { ", \($0.count) bytes, sha256 \(digest($0))" } ?? ""))
            return status == errSecSuccess && data != nil ? 0 : 1
        default:
            print("keychain-probe: mode must be write or read")
            return 2
        }
    }

    private static func random() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
