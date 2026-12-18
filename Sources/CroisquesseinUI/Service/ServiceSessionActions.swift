import CroisquesseinKit
import Foundation

/// Routes the Sessions view's Stop cleanly to the background service.
struct ServiceSessionActions: SessionActions {
    let client: ServiceClient
    let completed: @Sendable (String?) async -> Void

    func stopCleanly(item: String, provider: Provider) async {
        await send(.stopSession(item: item, provider: provider, requestID: UUID()))
    }

    /// The Sessions row's own execution (S-149): the service stops that session or refuses, and
    /// never stops a replacement of the same item.
    func stopCleanly(execution: String, item: String, provider: Provider) async {
        await send(.stopExecution(execution, requestID: UUID()))
    }

    private func send(_ request: ServiceRequest) async {
        do {
            try await client.send(request)
            await completed(nil)
        } catch {
            await completed(String(describing: error))
        }
    }
}
