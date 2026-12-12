import CroisquesseinKit
@testable import CroisquesseinUI
import Foundation
import Testing

@Suite struct ServiceConfigActionsTests {
    @Test func theConfigButtonsSendTheirServiceRequestsAndRefresh() async {
        let transport = Transport()
        let client = ServiceClient(connector: transport)
        let actions = ServiceConfigActions(client: client) { await transport.refresh() }
        await ConfigAction.rerender.perform(with: actions)
        await ConfigAction.rerunCanaries.perform(with: actions)
        #expect(await transport.requests == [.renderConfig, .runCanaries])
        #expect(await transport.refreshes == 2)
    }

    @Test func anInterruptedRenderIsNeverReplayedByTheClient() async {
        let transport = Transport(interrupt: true)
        let client = ServiceClient(connector: transport)
        await #expect(throws: ServiceConnectionError.interrupted) {
            try await client.send(.renderConfig)
        }
        #expect(await transport.requests == [.renderConfig])
    }

    @MainActor @Test func theWindowOnlyOffersActionsWhileItsServiceAnswers() async {
        let transport = Transport()
        let model = MainWindowModel(client: ServiceClient(connector: transport))
        #expect(model.configActions == nil)
        await model.reload()
        #expect(model.configActions != nil)
        await transport.failSnapshots()
        await model.reload()
        #expect(model.configActions == nil)
    }

    private actor Transport: ServiceConnector, ServiceConnection {
        let interrupt: Bool
        var requests: [ServiceRequest] = []
        var refreshes = 0
        var snapshotAvailable = true
        init(interrupt: Bool = false) {
            self.interrupt = interrupt
        }
        func connect() async throws -> any ServiceConnection { self }
        func send(_ data: Data) async throws -> Data {
            requests.append(try ServiceWire.decode(ServiceRequest.self, from: data))
            if interrupt { throw ServiceConnectionError.interrupted }
            if requests.last == .snapshot, snapshotAvailable {
                return try ServiceWire.encode(ServiceResponse.snapshot(.empty))
            }
            return try ServiceWire.encode(ServiceResponse.refused("fixture"))
        }
        nonisolated func invalidate() {}
        func refresh() { refreshes += 1 }
        func failSnapshots() { snapshotAvailable = false }
    }
}
