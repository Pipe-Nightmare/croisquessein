import CroisquesseinRemote
import Foundation

extension AccountLog {
    /// "Codex paused from remote client 1A2B3C4D (request 5E6F7A8B): applied" (S-104), or a
    /// session's stop by its execution identity (S-105). The client and request are IDs, never a
    /// credential. A dispatch names its opaque target (S-125).
    public static func remote(_ action: RemoteAction, client: UUID, request: UUID,
                              result: RemoteActionReceipt.Result) -> String {
        switch action {
        case .setPaused(let account, let paused):
            let name = Provider(rawValue: account.rawValue)?.displayName ?? account.rawValue
            return "\(name) \(paused ? "paused" : "resumed") from remote client \(client.uuidString.prefix(8))"
                + " (request \(request.uuidString.prefix(8))): \(result.rawValue)"
        case .stop(let execution):
            // S-105: "Session 3f9a01c2 stopped from remote client …: applied".
            return "Session \(execution.prefix(16)) stopped from remote client \(client.uuidString.prefix(8))"
                + " (request \(request.uuidString.prefix(8))): \(result.rawValue)"
        case .dispatch(let target):
            // S-125: "Board item 5e6f7a8b dispatched from remote client …: applied", by its target.
            return "Board item \(target.prefix(8)) dispatched from remote client \(client.uuidString.prefix(8))"
                + " (request \(request.uuidString.prefix(8))): \(result.rawValue)"
        }
    }
}
