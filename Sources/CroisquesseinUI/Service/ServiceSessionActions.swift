import CroisquesseinKit
import Foundation

/// Routes the Sessions view's Stop button to the background service.
struct ServiceSessionActions: SessionActions {
    let client: ServiceClient
    let completed: @Sendable (String?) async -> Void

    func stopCleanly(item: String, provider: Provider) async {
        do {
            try await client.send(.stopSession(item: item, provider: provider, requestID: UUID()))
            await completed(nil)
        } catch {
            await completed(String(describing: error))
        }
    }
}
