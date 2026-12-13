import CroisquesseinKit
import Foundation

/// Routes Metrics actions (Mark landed) to the background agent (S-91).
struct ServiceMetricsActions: MetricsActions {
    struct Refusal: Error, CustomStringConvertible {
        let reason: String
        var description: String { reason }
    }

    let client: ServiceClient
    let refresh: @Sendable () async -> Void

    @discardableResult
    func markLanded(_ fingerprint: String) async throws -> Bool {
        do {
            let marked = try await client.markImprovementLanded(fingerprint: fingerprint, requestID: UUID())
            await refresh()
            return marked
        } catch ServiceConnectionError.refused(let reason) {
            await refresh()
            throw Refusal(reason: reason)
        } catch {
            await refresh()
            throw error
        }
    }
}
