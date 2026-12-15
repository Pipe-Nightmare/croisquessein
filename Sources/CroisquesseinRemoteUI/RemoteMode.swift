import CroisquesseinRemote
import Foundation
import Observation

package enum RemoteText: String, CaseIterable {
    case details, dependents
    case fresh, stale, empty, sourceFailed, sourceStale, changeHost, view
    case title, host, name, address, port, enable, disable, enroll, revoke, code, copy, copied, close
    case remoteNext, localNext, remote, local, connect, update, status, idle, connecting, connected
    case refused, incompatible, unavailable, untrusted, storage, invalidAddress, enabled, disabled, pending, reload
    package func text(_ bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: "remote." + rawValue, value: nil, table: "Remote")
    }
}

@MainActor @Observable
package final class RemoteMode {
    private let storage: any CredentialStorage
    private let client: any StudioConnecting
    package private(set) var status: RemoteText
    package private(set) var host: String?
    package private(set) var updated: Date?
    private let now: () -> Date
    private let pause: () async throws -> Void
    private let reader: any StudioBoardReading
    private var enrollment: Enrollment?
    package private(set) var board: RemoteBoardState?
    /// Read beside the Board when the reader also reads sessions, as `StudioClient` does.
    package private(set) var sessions: RemoteSessionsState?
    /// Read beside the Board when the reader also reads accounts, as `StudioClient` does.
    package private(set) var accounts: RemoteAccountsState?
    package var pollID: UUID? { enrollment?.client }
    private var generation = 0
    /// Each account's last pause or resume from this client while its outcome is open (S-104).
    package private(set) var accountActions: [RemoteSessionsState.Account: AccountAction] = [:]
    /// Each session's last stop from this client, by execution identity (S-105).
    package private(set) var sessionStops: [String: SessionStop] = [:]

    /// Actions need a fresh authenticated read: link loss keeps the view but not its controls.
    package var canAct: Bool { status == .connected && accounts != nil && reader is any StudioActing }

    /// The same for a session's stop: a fresh authenticated Sessions read (S-105).
    package var canStop: Bool { status == .connected && sessions != nil && reader is any StudioActing }

    package init(storage: any CredentialStorage = KeychainStorage(account: "mac"),
                 client: any StudioConnecting = StudioClient(), status: RemoteText = .idle,
                 host: String? = nil, updated: Date? = nil,
                 reader: any StudioBoardReading = StudioClient(), now: @escaping () -> Date = Date.init,
                 pause: @escaping () async throws -> Void = { try await Task.sleep(for: .seconds(2)) }) {
        self.reader = reader
        self.now = now
        self.pause = pause
        self.storage = storage
        self.client = client
        self.status = status
        self.host = host
        self.updated = updated
    }

    package func disconnect() {
        generation += 1
        enrollment = nil
        board = nil
        sessions = nil
        accounts = nil
        accountActions = [:]
        sessionStops = [:]
        host = nil
        updated = nil
        status = .idle
    }

    package func watch(onRead: () -> Void = {}) async {
        while !Task.isCancelled, enrollment != nil {
            await refresh()
            onRead()
            do { try await pause() } catch { return }
        }
    }

    package func refresh() async {
        guard let enrollment else { return }
        generation += 1
        let request = generation
        do {
            let value = try await reader.board(enrollment)
            let active = try await (reader as? any StudioSessionsReading)?.sessions(enrollment)
            let capacity = try await (reader as? any StudioAccountsReading)?.accounts(enrollment)
            guard generation == request, !Task.isCancelled else { return }
            board = value
            sessions = active
            accounts = capacity
            settle(capacity)
            settle(active)
            host = value.host.name
            updated = now()
            status = .connected
        } catch {
            guard generation == request, !Task.isCancelled else { return }
            if error as? RemoteFailure == .unavailable {
                status = board == nil ? .unavailable : .stale
            } else {
                disconnect()
                failed(error)
            }
        }
    }

    package func connect(code: String) async {
        disconnect()
        let request = generation
        status = .connecting
        do {
            let enrollment: Enrollment
            if code.isEmpty {
                guard let saved = try storage.read() else { status = .idle; return }
                enrollment = try JSONDecoder().decode(Enrollment.self, from: saved)
            } else {
                enrollment = try Enrollment(code: code)
            }
            let identity = try await client.connect(enrollment)
            guard generation == request else { return }
            if !code.isEmpty { try storage.write(JSONEncoder().encode(enrollment)) }
            host = identity.name
            self.enrollment = enrollment
            updated = now()
            status = .connected
        } catch {
            guard generation == request else { return }
            failed(error)
        }
    }

    /// Asks the Studio, once, to pause or resume new work on `account`. The outcome stays open
    /// until the Studio answers or, after a lost reply, a fresh read shows the requested state:
    /// nothing is sent again on its own.
    package func setPaused(_ account: RemoteSessionsState.Account, paused: Bool) async {
        guard canAct, let enrollment, let actor = reader as? any StudioActing,
              accountActions[account]?.outcome != .pending else { return }
        let request = RemoteActionRequest(action: .setPaused(account: account, paused: paused))
        accountActions[account] = AccountAction(paused: paused, request: request.id, outcome: .pending)
        let outcome: AccountAction.Outcome?
        do {
            let receipt = try await actor.perform(request, enrollment)
            outcome = switch receipt.result {
            case .applied: nil
            case .pending: .unknown
            case .unlisted, .conflict, .unavailable, .refused, .failed: .refused
            }
        } catch {
            guard current(request.id, account, enrollment) else { return }
            if error as? RemoteFailure == .unavailable {
                // The reply was lost: the Studio may or may not have applied it.
                accountActions[account]?.outcome = .unknown
                status = .stale
                await refresh()
            } else {
                disconnect()
                failed(error)
            }
            return
        }
        guard current(request.id, account, enrollment) else { return }
        if let outcome {
            accountActions[account]?.outcome = outcome
            await refresh()
        } else {
            // Applied: the control stays busy until the read that shows it.
            await refresh()
            if current(request.id, account, enrollment) { accountActions[account] = nil }
        }
    }

    /// What `card`'s pause control offers now.
    package func control(for card: AccountCapacity) -> AccountControl {
        AccountControl(enabled: canAct, outcome: accountActions[card.provider]?.outcome) { [weak self] paused in
            Task { await self?.setPaused(card.provider, paused: paused) }
        }
    }

    /// Asks the Studio, once, to stop `row`'s execution cleanly (S-105). Like a pause, the outcome
    /// stays open until the Studio answers or, after a lost reply, a fresh read carries the host's
    /// record of this request. A row that has gone confirms nothing, and nothing is sent again.
    package func stop(_ row: SessionRowModel) async {
        guard canStop, let enrollment, let actor = reader as? any StudioActing, row.canStop,
              sessionStops[row.id]?.outcome.allowsAnother ?? true else { return }
        let request = RemoteActionRequest(action: .stop(execution: row.id))
        // Settled stops of sessions no longer listed have been seen; keep the list short.
        let listed = Set(sessions?.rows.map(\.execution) ?? [])
        sessionStops = sessionStops.filter { listed.contains($0.key) || !$0.value.outcome.isSettled }
        sessionStops[row.id] = SessionStop(execution: row.id, item: row.item, account: row.provider,
                                           request: request.id, outcome: .pending)
        do {
            let receipt = try await actor.perform(request, enrollment)
            guard current(request.id, execution: row.id, enrollment) else { return }
            sessionStops[row.id]?.outcome = SessionStop.Outcome(receipt.result) ?? .unknown
        } catch {
            guard current(request.id, execution: row.id, enrollment) else { return }
            guard error as? RemoteFailure == .unavailable else {
                disconnect()
                failed(error)
                return
            }
            // The reply was lost: the Studio may or may not have stopped it.
            sessionStops[row.id]?.outcome = .unknown
            status = .stale
        }
        await refresh()
    }

    /// What `row`'s Stop cleanly offers on a remote client now.
    package func stopControl(for row: SessionRowModel) -> SessionStopControl {
        SessionStopControl(enabled: canStop, stoppable: row.canStop, outcome: sessionStops[row.id]?.outcome) { [weak self] in
            Task { await self?.stop(row) }
        }
    }

    /// This client's stops whose sessions a read no longer lists, newest request last: their
    /// outcome still has to be said somewhere.
    package var stopNotices: [SessionStop] {
        let listed = Set(sessions?.rows.map(\.execution) ?? [])
        return sessionStops.values.filter { !listed.contains($0.execution) }.sorted { $0.sent < $1.sent }
    }

    /// The open stop is still this one, for the same host.
    private func current(_ request: UUID, execution: String, _ enrollment: Enrollment) -> Bool {
        self.enrollment?.client == enrollment.client && sessionStops[execution]?.request == request
    }

    /// A fresh read confirms an unknown stop once it carries the host's result for that request.
    private func settle(_ active: RemoteSessionsState?) {
        guard let active else { return }
        for (execution, stop) in sessionStops where stop.outcome == .unknown {
            if let result = active.stops.first(where: { $0.request == stop.request })?.result,
               let outcome = SessionStop.Outcome(result) {
                sessionStops[execution]?.outcome = outcome
            }
        }
    }

    /// The open action is still this one, for the same host.
    private func current(_ request: UUID, _ account: RemoteSessionsState.Account, _ enrollment: Enrollment) -> Bool {
        self.enrollment?.client == enrollment.client && accountActions[account]?.request == request
    }

    /// A fresh read confirms an unknown outcome once the account shows the state asked for.
    private func settle(_ capacity: RemoteAccountsState?) {
        for (account, action) in accountActions where action.outcome == .unknown {
            if capacity?.accounts.first(where: { $0.provider == account })?.paused == action.paused {
                accountActions[account] = nil
            }
        }
    }

    private func failed(_ error: Error) {
        switch error as? RemoteFailure {
        case .refused: status = .refused
        case .incompatible: status = .incompatible
        case .untrusted: status = .untrusted
        case .storage: status = .storage
        case .invalidAddress: status = .invalidAddress
        default: status = .unavailable
        }
    }
}

/// One pause or resume this client sent, while its outcome is open.
package struct AccountAction: Equatable, Sendable {
    package enum Outcome: Equatable, Sendable {
        /// Sent; no answer yet.
        case pending
        /// The Studio refused it: nothing changed.
        case refused
        /// The reply was lost, or the Studio had no result: shown until a read confirms it.
        case unknown
    }

    /// The pause state asked for.
    package let paused: Bool
    package let request: UUID
    package var outcome: Outcome
}

/// One stop this client sent for one execution (S-105), and what became of it.
package struct SessionStop: Equatable, Sendable {
    package enum Outcome: Equatable, Sendable {
        /// Sent; no answer yet.
        case pending
        /// The reply was lost, or the stop is still under way: shown until a read carries the result.
        case unknown
        /// The Studio turned it down: nothing changed.
        case refused
        /// The Studio ran its clean stop and it did not finish cleanly.
        case failed
        /// Stopped cleanly on the Studio, its lease released.
        case stopped

        /// The Studio's recorded result as an outcome; nil while it has none.
        init?(_ result: RemoteActionReceipt.Result) {
            switch result {
            case .applied: self = .stopped
            case .pending: return nil
            case .unlisted, .conflict, .unavailable, .refused: self = .refused
            case .failed: self = .failed
            }
        }

        /// The host has said what happened.
        package var isSettled: Bool { self == .refused || self == .failed || self == .stopped }

        /// Another stop may be asked for: never while one may still be in flight or has landed.
        package var allowsAnother: Bool { self == .refused || self == .failed }
    }

    package let execution: String
    package let item: String
    package let account: RemoteSessionsState.Account
    package let request: UUID
    package var outcome: Outcome
    /// Orders notices by when they were sent.
    package let sent = ContinuousClock.now
}
