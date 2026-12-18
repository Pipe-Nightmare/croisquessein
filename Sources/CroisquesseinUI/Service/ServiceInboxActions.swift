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

    /// Answers on their way to the service (S-144), by client and request. The window makes a new
    /// value of this type for each read, and Inbox and Decisions each draw the same request, so the
    /// claim is shared: a second tap anywhere while an answer is sending sends nothing.
    static let sending = SendingAnswers()

    var handler: InboxActionHandler {
        { action, entryID in
            guard let claim = Self.claim(action, entryID: entryID, client: client) else {
                return try await send(action, entryID: entryID)
            }
            guard await Self.sending.claim(claim) else {
                // A filing already on its way reads as filing; anything else as sending (S-146).
                if case .acceptCandidate = action { return .filing }
                return .answering
            }
            do {
                let status = try await send(action, entryID: entryID)
                await Self.sending.release(claim)
                return status
            } catch {
                await Self.sending.release(claim)
                throw error
            }
        }
    }

    private func send(_ action: InboxAction, entryID: String) async throws -> InboxActionStatus? {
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

    /// The key an action that must reach the service once claims while it is sent: a ruling, an
    /// improvement's filing (S-146) and a built result's acceptance or return (S-146). Nil for any
    /// other action.
    static func claim(_ action: InboxAction, entryID: String, client: ServiceClient) -> String? {
        switch action {
        case .answer, .acceptCandidate, .acceptResult, .returnResult:
            return "\(ObjectIdentifier(client))|\(entryID)"
        case .requeue, .retier, .drop, .dropCandidate, .discuss, .stopDiscussion:
            return nil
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

/// The rulings, filings and dispositions this process is sending (S-144, S-146). The service's own claim still refuses a second
/// submission from anywhere else; this keeps a double tap from reaching it at all.
actor SendingAnswers {
    private var claimed: Set<String> = []

    /// Takes `key`, or returns false when a ruling for it is already being sent.
    func claim(_ key: String) -> Bool { claimed.insert(key).inserted }

    func release(_ key: String) { claimed.remove(key) }
}
