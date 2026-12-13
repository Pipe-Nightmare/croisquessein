import CroisquesseinKit
import Foundation

/// Routes Inbox actions and gate/digest answers to the background agent (S-88).
struct ServiceInboxActions: Sendable {
    struct Refusal: Error, CustomStringConvertible {
        let reason: String
        var description: String { reason }
    }

    let client: ServiceClient
    let refresh: @Sendable () async -> Void

    var handler: InboxActionHandler {
        { action, entryID in
            do {
                let status = try await client.inboxAction(action, entryID: entryID, requestID: UUID())
                await refresh()
                return status
            } catch ServiceConnectionError.refused(let reason) {
                await refresh()
                throw Refusal(reason: reason)
            } catch {
                await refresh()
                throw error
            }
        }
    }

    func answerCheckpoint(run: String, number: Int, answer: RunCheckpoint.Answer) async -> String? {
        let failure: String?
        do {
            try await client.answerCheckpoint(run: run, number: number, answer: answer, requestID: UUID())
            failure = nil
        } catch ServiceConnectionError.refused(let reason) {
            failure = reason
        } catch {
            failure = String(describing: error)
        }
        await refresh()
        return failure
    }
}
