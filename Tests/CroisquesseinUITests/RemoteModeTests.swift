import CroisquesseinKit
import CroisquesseinRemote
import Foundation
import Testing
@testable import CroisquesseinUI

@Suite @MainActor struct RemoteModeTests {
    @Test func onlyLocalModeBuildsTheXPCClient() {
        var launches = 0
        func launch() -> XPCServiceConnector {
            launches += 1
            return XPCServiceConnector(machServiceName: "fixture")
        }
        #expect(MacMode.local(remote: true, launch: launch) == nil)
        #expect(launches == 0)
        #expect(MacMode.local(remote: false, launch: launch)?.machServiceName == "fixture")
        #expect(launches == 1)
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func localizedConnectionAndAccessibility(_ language: String) throws {
        let path = try #require(BoardStrings.resources.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        for key in RemoteText.allCases {
            let text = key.text(bundle)
            #expect(!text.isEmpty && !text.hasPrefix("remote."))
        }
    }

    @Test func capturesDistinguishConnectionFromRefusal() throws {
        let connected = try #require(Capture.render(view: "remote-connected", snapshot: .empty, appearance: .dark))
        let refused = try #require(Capture.render(view: "remote-refused", snapshot: .empty, appearance: .dark))
        #expect(connected.pixels != refused.pixels)
    }

    private struct Client: StudioConnecting {
        var failure: RemoteFailure?
        func connect(_ enrollment: Enrollment) throws -> StudioIdentity {
            if let failure { throw failure }
            return StudioIdentity(version: 1, name: "Studio")
        }
    }

    @Test func remembersOnlyAuthenticatedSetupAndClearsRejectedIdentity() async throws {
        let storage = MemoryStorage()
        let mode = RemoteMode(storage: storage, client: Client())
        await mode.connect(code: "")
        #expect(mode.status == .idle)
        let code = try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482),
                                  pin: Data(repeating: 1, count: 32), client: UUID(),
                                  secret: Data(repeating: 2, count: 32)).code()
        await mode.connect(code: code)
        #expect(mode.status == .connected && mode.host == "Studio" && mode.updated != nil)
        let saved = storage.read()
        #expect(saved != nil)
        await mode.connect(code: "invalid")
        #expect(mode.status == .refused && mode.host == nil && mode.updated == nil)
        #expect(saved == storage.read())
        for (error, text) in [(RemoteFailure.incompatible, RemoteText.incompatible), (.refused, .refused),
                              (.untrusted, .untrusted), (.invalidAddress, .invalidAddress),
                              (.unavailable, .unavailable), (.storage, .storage)] {
            let retry = RemoteMode(storage: storage, client: Client(failure: error))
            await retry.connect(code: "")
            #expect(retry.status == text && retry.host == nil && retry.updated == nil)
        }
    }
}
