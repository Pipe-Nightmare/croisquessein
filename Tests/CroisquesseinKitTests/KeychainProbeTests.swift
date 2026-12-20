#if DEBUG && os(macOS)
import Foundation
import Testing
@testable import CroisquesseinKit

/// B-15: the probe runs only when asked, and only against an existing throwaway keychain file.
/// These cases stop before any keychain call.
struct KeychainProbeTests {
    @Test func anAgentStartedWithoutTheProbeArgumentRunsNormally() {
        #expect(KeychainProbe.runIfRequested([:]) == nil)
        #expect(KeychainProbe.runIfRequested(["CroisquesseinServiceLabel": "fixture"]) == nil)
    }

    @Test func theProbeRefusesTheLoginKeychainAndAMissingFile() throws {
        let login = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Keychains/login.keychain-db").path
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let named = folder.appendingPathComponent("login.keychain-db")
        try Data().write(to: named)
        for path in [login, named.path, folder.appendingPathComponent("missing.keychain-db").path,
                     "relative.keychain-db"] {
            let arguments = [KeychainProbe.modeKey: "read", KeychainProbe.keychainKey: path]
            #expect(KeychainProbe.runIfRequested(arguments) == 2, "\(path)")
        }
        #expect(KeychainProbe.runIfRequested([KeychainProbe.modeKey: "read"]) == 2)
    }
}
#endif
