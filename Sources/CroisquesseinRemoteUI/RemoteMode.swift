import CroisquesseinRemote
import Foundation
import Observation
import os

package enum RemoteText: String, CaseIterable {
    case details, dependents
    case fresh, stale, empty, sourceFailed, sourceStale, changeHost, view
    case title, host, name, address, port, enable, disable, enroll, revoke, code, copy, copied, close
    case remoteNext, localNext, remote, local, connect, update, status, idle, connecting, connected
    case refused, incompatible, unavailable, untrusted, storage, invalidAddress, enabled, disabled, pending, reload
    // S-126: Dispatch from a remote Board, its outcomes and the Studio's safe reasons.
    case dispatch
    case dispatchItem = "dispatch.item", dispatchTitle = "dispatch.title", dispatchNone = "dispatch.none"
    case dispatchOffline = "dispatch.offline", dispatchPending = "dispatch.pending"
    case dispatchUnknown = "dispatch.unknown", dispatchStarted = "dispatch.started"
    case dispatchStartedUnlisted = "dispatch.startedUnlisted", dispatchRefused = "dispatch.refused"
    case showSession = "dispatch.showSession"
    case reasonQueueUnavailable = "dispatch.reason.queueUnavailable"
    case reasonTargetChanged = "dispatch.reason.targetChanged", reasonIneligible = "dispatch.reason.ineligible"
    case reasonParked = "dispatch.reason.parked", reasonAlreadyStarted = "dispatch.reason.alreadyStarted"
    case reasonUnknownLanding = "dispatch.reason.unknownLanding"
    case reasonProtectedTarget = "dispatch.reason.protectedTarget", reasonNoAccount = "dispatch.reason.noAccount"
    case reasonRemoteCISaturated = "dispatch.reason.remoteCISaturated", reasonCanaryDue = "dispatch.reason.canaryDue"
    case reasonNotConfigured = "dispatch.reason.notConfigured", reasonInterrupted = "dispatch.reason.interrupted"
    // S-127: a dispatched execution followed through landing.
    case followTitle = "follow.title", followEntry = "follow.entry", followStopped = "follow.stopped"
    case followUnavailable = "follow.unavailable", followUnknown = "follow.unknown"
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
    /// Each Board item's last Dispatch from this client, by item ID (S-126).
    package private(set) var boardDispatches: [String: BoardDispatch] = [:]
    /// Each Board item's last tap that sent nothing, and why (S-197), until the item is next sent
    /// or the host's data is cleared: a tap always shows something for the row it was meant for.
    package private(set) var declinedTaps: [String: DeclinedTap] = [:]
    /// The row each Dispatch button showed when it was pressed (S-197). Its release sends that row,
    /// so a read that lands between press and release cannot swap in another target unseen.
    @ObservationIgnored private var pressed: [String: RemoteBoardState.Row] = [:]
    /// The destination asked for (S-157). What shows is `shown`: this one while the host permits it.
    package var destination = RemoteDestination.projects
    /// The Board card selected on this host (S-157), cleared with the host's data.
    package var selectedItem: String?
    /// The host change open over the active connection (S-164); nil when none is. While it is open
    /// the active host keeps its enrollment, reads, review and open requests.
    package private(set) var hostChange: HostChange?
    /// The code being checked, held in memory only so Retry can check it again; never logged.
    private var candidate: String?
    /// Each check of a replacement takes the next number, and cancelling takes one too, so a late
    /// reply to an earlier check is ignored.
    private var changeRequest = 0

    /// The destinations this host's latest authenticated reads permit, in the sidebar's order
    /// (S-157). Before any read, or once a host's data is cleared, only Settings remains.
    package var destinations: [RemoteDestination] {
        RemoteDestination.permitted(board: board, sessions: sessions, accounts: accounts)
    }

    /// The destination drawn: the one asked for while permitted, otherwise the first that is.
    package var shown: RemoteDestination { destination.shown(in: destinations) }

    /// What the connection says, each failure, the never-connected client and a fresh empty Board
    /// apart (S-157).
    package var state: ClientState { ClientState(status: status, board: board) }

    /// Actions need a fresh authenticated read: link loss keeps the view but not its controls.
    package var canAct: Bool { status == .connected && accounts != nil && reader is any StudioActing }

    /// The same for a session's stop: a fresh authenticated Sessions read (S-105).
    package var canStop: Bool { status == .connected && sessions != nil && reader is any StudioActing }

    /// The same for Dispatch (S-126), and the Studio's own queue read must be current: a source
    /// never read, or whose last read failed, offers no start.
    package var canDispatch: Bool {
        guard status == .connected, sessions != nil, reader is any StudioActing, let board else { return false }
        return board.readAt != nil && board.failedAt == nil
    }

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
        boardDispatches = [:]
        declinedTaps = [:]
        pressed = [:]
        // S-157: another host's selection and destination never carry over.
        selectedItem = nil
        destination = .projects
        host = nil
        updated = nil
        status = .idle
    }

    /// The refresh policy for a scene (S-157): nothing is read while it is in the background, and
    /// on its return the first read is immediate, then every pause. The last success stays shown.
    package func scene(active: Bool) async {
        guard active, enrollment != nil else { return }
        await watch()
    }

    /// Reads this enrollment's host until the scene leaves, the data is cleared or another host
    /// replaces it (S-164): a replaced host's loop ends, and the scene starts one for the new host.
    package func watch(onRead: () -> Void = {}) async {
        let watched = enrollment?.client
        while !Task.isCancelled, let current = enrollment?.client, current == watched {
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
            settleDispatches(active)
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
        // S-158: reconnecting this client to its host keeps each Dispatch still open, as unknown, so
        // a lost reply is settled from the host's record and no later attempt is sent in its place,
        // and keeps the review that was open. A new code, another host or a failure keeps nothing.
        let previous = enrollment?.client
        let reviewing = selectedItem
        let open = boardDispatches.filter { !$0.value.outcome.isSettled }.mapValues { record in
            var record = record
            record.outcome = .unknown
            return record
        }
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
            if code.isEmpty, enrollment.client == previous {
                boardDispatches = open
                selectedItem = reviewing
            }
            updated = now()
            status = .connected
        } catch {
            guard generation == request else { return }
            failed(error)
        }
    }

    /// This client holds an enrollment, whether or not its latest read succeeded.
    package var paired: Bool { enrollment != nil }

    /// Requests this client sent whose outcome the active host has not settled (S-164). They stay
    /// with that host: a replacement never receives or replays them.
    package var openRequests: Int {
        accountActions.count + sessionStops.values.filter { !$0.outcome.isSettled }.count
            + boardDispatches.values.filter { !$0.outcome.isSettled }.count
    }

    /// Opens the host chooser over the active connection (S-164). Nothing else changes: the host
    /// keeps refreshing, and its review, selection and open requests stay where they are.
    package func beginHostChange() {
        if hostChange == nil { hostChange = .choosing }
    }

    /// Closes the chooser with the active host untouched (S-164): Cancel, Escape, Back and Return.
    /// A check still under way is ignored when it answers.
    package func cancelHostChange() {
        changeRequest += 1
        candidate = nil
        hostChange = nil
    }

    /// Checks `code` as a replacement host while the active one keeps its place (S-164). Only a code
    /// that parses, a host that authenticates and an enrollment the store saves replace it: then the
    /// old host's data, review and open requests are cleared before anything of the new host shows,
    /// and its watch ends so the scene starts one for the new host. Any failure keeps the active host
    /// and the stored identity, and leaves the chooser open with Retry and Return.
    package func changeHost(code: String) async {
        changeRequest += 1
        let request = changeRequest
        candidate = code
        hostChange = .checking
        let replacement: Enrollment
        do {
            replacement = try Enrollment(code: code.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            hostChange = .failed(error as? RemoteFailure == .invalidAddress ? .invalidAddress : .malformed)
            return
        }
        do {
            let identity = try await client.connect(replacement)
            guard request == changeRequest else { return }
            try storage.write(JSONEncoder().encode(replacement))
            disconnect()
            enrollment = replacement
            host = identity.name
            updated = now()
            status = .connected
            candidate = nil
            hostChange = nil
        } catch {
            guard request == changeRequest else { return }
            hostChange = .failed(HostChange.Failure(error))
        }
    }

    /// Checks the last code again after a failure (S-164).
    package func retryHostChange() async {
        guard let candidate else { return }
        await changeHost(code: candidate)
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

    /// Asks the Studio, once, to start `row`'s item (S-126), naming only the target the fresh Board
    /// gave it. The Studio chooses the account. A lost reply stays unknown until a read carries the
    /// host's record of this request; nothing is sent again on its own, and a later attempt on the
    /// same item (another target) starts with no outcome of its own.
    package func dispatch(_ row: RemoteBoardState.Row) async {
        if let reason = dispatchDeclined(row) {
            Self.log.notice("dispatch \(row.id, privacy: .public) not sent: \(reason.rawValue, privacy: .public)")
            // S-197: say so beside the row, unless an open or started outcome already speaks for it.
            if let notice = DeclinedTap.Notice(reason) {
                declinedTaps[row.id] = DeclinedTap(item: row.id, title: row.title, notice: notice)
            }
            return
        }
        guard let enrollment, let actor = reader as? any StudioActing, let target = row.target,
              let request = RemoteActionRequest.dispatch(row) else { return }
        // Settled Dispatches of items no longer on the Board have been seen; keep the list short.
        let onBoard = Set(board?.rows.map(\.id) ?? [])
        boardDispatches = boardDispatches.filter { onBoard.contains($0.key) || !$0.value.outcome.isSettled }
        declinedTaps = declinedTaps.filter { onBoard.contains($0.key) && $0.key != row.id }
        boardDispatches[row.id] = BoardDispatch(item: row.id, title: row.title, target: target,
                                                request: request.id, outcome: .pending)
        Self.log.notice("dispatch \(row.id, privacy: .public) sent as \(request.id.uuidString, privacy: .public)")
        do {
            let receipt = try await actor.perform(request, enrollment)
            Self.log.notice("""
                dispatch \(row.id, privacy: .public) answered \(receipt.result.rawValue, privacy: .public) \
                \(receipt.dispatch?.reason?.rawValue ?? "-", privacy: .public)
                """)
            guard current(request.id, item: row.id, enrollment) else { return }
            boardDispatches[row.id]?.outcome = BoardDispatch.Outcome(receipt.result, receipt.dispatch) ?? .unknown
        } catch {
            Self.log.notice("dispatch \(row.id, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            guard current(request.id, item: row.id, enrollment) else { return }
            guard error as? RemoteFailure == .unavailable else {
                disconnect()
                failed(error)
                return
            }
            // The reply was lost: the Studio may or may not have started it.
            boardDispatches[row.id]?.outcome = .unknown
            status = .stale
        }
        await refresh()
    }

    /// Why a Dispatch of `row` would send nothing now (B-20), or nil when it would send. The client
    /// logs it, so a tap that changes nothing on screen still says on the device why.
    package enum DispatchDeclined: String, Sendable {
        case notConnected, noSessionsRead, readOnly, noBoard, sourceUnread, sourceFailed
        case notOnBoard, rowChanged, notEligible, openOutcome, noTarget
    }

    package func dispatchDeclined(_ row: RemoteBoardState.Row) -> DispatchDeclined? {
        guard status == .connected, enrollment != nil else { return .notConnected }
        guard sessions != nil else { return .noSessionsRead }
        guard reader is any StudioActing else { return .readOnly }
        guard let board else { return .noBoard }
        guard board.readAt != nil else { return .sourceUnread }
        guard board.failedAt == nil else { return .sourceFailed }
        guard let fresh = board.rows.first(where: { $0.id == row.id }) else { return .notOnBoard }
        guard fresh == row else { return .rowChanged }
        guard row.status == .eligible else { return .notEligible }
        guard dispatchShown(for: row)?.allowsAnother ?? true, boardDispatches[row.id]?.outcome.isSettled ?? true
        else { return .openOutcome }
        guard row.target != nil else { return .noTarget }
        return nil
    }

    private static let log = Logger(subsystem: "com.pipe-nightmare.croisquessein", category: "remote-dispatch")

    /// The outcome `row`'s control shows: its own attempt's, or one still open for the item.
    private func dispatchShown(for row: RemoteBoardState.Row) -> BoardDispatch.Outcome? {
        boardDispatches[row.id].flatMap { $0.covers(row) ? $0.outcome : nil }
    }

    /// What `row`'s Dispatch offers on a remote client now.
    package func dispatchControl(for row: RemoteBoardState.Row) -> DispatchControl {
        let outcome = dispatchShown(for: row)
        return DispatchControl(enabled: canDispatch, dispatchable: row.status == .eligible && row.target != nil,
                               outcome: outcome, sessionListed: listed(outcome), follow: follow(outcome),
                               declined: declinedTaps[row.id]?.notice,
                               press: { [weak self] down in self?.press(row, down: down) }) { [weak self] in
            guard let self else { return }
            // S-197: the row the button showed at its press, when it had one; else the one it drew.
            let shown = released(row.id) ?? row
            Self.log.notice("dispatch \(row.id, privacy: .public) tapped")
            Task { await self.dispatch(shown) }
        }
    }

    /// A Dispatch button went down or up (S-197). Down keeps the row it showed; up forgets it once the
    /// release's own action has run, so a press dragged away is never sent later by the keyboard.
    package func press(_ row: RemoteBoardState.Row, down: Bool) {
        if down {
            pressed[row.id] = row
        } else {
            Task { @MainActor [weak self] in self?.pressed[row.id] = nil }
        }
    }

    /// The row `item`'s button showed at its press, taken once by the release that sends it (S-197).
    package func released(_ item: String) -> RemoteBoardState.Row? {
        pressed.removeValue(forKey: item)
    }

    /// Where a start this client sent stands once its session has left the Sessions read (S-127):
    /// the Studio's state for that very execution, or unknown when the Board no longer follows it.
    /// Nil before a start, or while its session is listed and linked.
    private func follow(_ outcome: BoardDispatch.Outcome?) -> RemoteBoardState.Execution.State? {
        guard case .started(_, let execution?) = outcome, !listed(outcome) else { return nil }
        return board?.executions.first { $0.execution == execution }?.state ?? .unknown
    }

    /// Every execution the Studio follows for a remote client, newest dispatch first (S-127), but
    /// those this client's own Dispatch entries already follow: the same list on every client.
    package var followNotices: [RemoteBoardState.Execution] {
        let own = Set(dispatchEntries.compactMap { entry -> String? in
            guard case .started(_, let execution?) = entry.control.outcome else { return nil }
            return execution
        })
        return (board?.executions.prefix(RemoteBoardState.followLimit) ?? []).filter { !own.contains($0.execution) }
    }

    /// Every eligible card in the Board's order, each with its Dispatch, then this client's
    /// Dispatches whose items the Board no longer lists, newest first: their outcome still has to
    /// be said somewhere, and a row that has gone says nothing about whether it started.
    package var dispatchEntries: [DispatchEntry] {
        let rows = board?.rows ?? []
        let shown = rows.filter {
            ($0.status == .eligible && $0.target != nil) || dispatchShown(for: $0) != nil || declinedTaps[$0.id] != nil
        }
            .map { DispatchEntry(id: $0.id, title: $0.title, control: dispatchControl(for: $0)) }
        let onBoard = Set(rows.map(\.id))
        // S-197: a tap on an item that has since left the Board says so here, beside any record of it.
        let goneItems = Set(boardDispatches.keys).union(declinedTaps.keys).subtracting(onBoard)
        let gone = goneItems.compactMap { item -> (sent: ContinuousClock.Instant, entry: DispatchEntry)? in
            let record = boardDispatches[item], tap = declinedTaps[item]
            guard let sent = tap?.sent ?? record?.sent, let title = tap?.title ?? record?.title else { return nil }
            let outcome = record?.outcome
            return (sent, DispatchEntry(id: item, title: title, control: DispatchControl(
                enabled: canDispatch, dispatchable: false, outcome: outcome, sessionListed: listed(outcome),
                follow: follow(outcome), declined: tap?.notice) {}))
        }
        return shown + gone.sorted { $0.sent > $1.sent }.map(\.entry)
    }

    /// The entries that carry an outcome or a tap that sent nothing: what the iPad lists beside its cards.
    package var dispatchNotices: [DispatchEntry] {
        dispatchEntries.filter { $0.control.outcome != nil || $0.control.declined != nil }
    }

    /// A start whose session the latest Sessions read lists.
    private func listed(_ outcome: BoardDispatch.Outcome?) -> Bool {
        guard case .started(_, let execution?) = outcome else { return false }
        return sessions?.rows.contains { $0.execution == execution } ?? false
    }

    /// The open Dispatch is still this one, for the same host.
    private func current(_ request: UUID, item: String, _ enrollment: Enrollment) -> Bool {
        self.enrollment?.client == enrollment.client && boardDispatches[item]?.request == request
    }

    /// A fresh read confirms an unknown Dispatch once it carries the host's result for that request.
    private func settleDispatches(_ active: RemoteSessionsState?) {
        guard let active else { return }
        for (item, record) in boardDispatches where record.outcome == .unknown {
            if let receipt = active.dispatches.first(where: { $0.request == record.request }),
               let result = receipt.result, let outcome = BoardDispatch.Outcome(result, receipt.dispatch) {
                boardDispatches[item]?.outcome = outcome
            }
        }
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

/// One Dispatch tap that sent nothing (S-197): the item it was meant for and why, so the person sees
/// a reason instead of a button that did nothing. Never a request: the Studio heard nothing.
package struct DeclinedTap: Equatable, Sendable {
    /// What the client says about a tap it did not send, in `Resources/PolishClients.xcstrings`.
    package enum Notice: String, CaseIterable, Sendable {
        /// No fresh authenticated read of a source that read cleanly.
        case offline
        /// The item has left the Studio's queue.
        case gone
        /// The item changed on the Studio after it was shown, its target with it.
        case changed
        /// The item can no longer start.
        case ineligible
        /// The Studio offers no start for the item, as for one with no template (B-24).
        case noTarget

        /// Nil for a tap an open or started Dispatch already explains.
        package init?(_ reason: RemoteMode.DispatchDeclined) {
            switch reason {
            case .notConnected, .noSessionsRead, .readOnly, .noBoard, .sourceUnread, .sourceFailed: self = .offline
            case .notOnBoard: self = .gone
            case .rowChanged: self = .changed
            case .notEligible: self = .ineligible
            case .noTarget: self = .noTarget
            case .openOutcome: return nil
            }
        }

        /// "Nothing was sent: …", the reason, then what to do.
        package func text(_ bundle: Bundle? = nil) -> String {
            PolishClientsText.text("polish.clients.notSent." + rawValue, bundle: bundle)
        }
    }

    package let item: String
    package let title: String
    package let notice: Notice
    /// Orders notices by when the tap came.
    package let sent = ContinuousClock.now
}

/// A host change open over the active connection (S-164).
package enum HostChange: Equatable, Sendable {
    /// The chooser is open and nothing has been checked.
    case choosing
    /// A replacement's code is being checked with its host.
    case checking
    /// The replacement was not taken: the active host and stored identity are unchanged.
    case failed(Failure)

    /// Why a replacement was not taken.
    package enum Failure: String, CaseIterable, Sendable {
        case malformed, refused, offline, untrusted, incompatible, invalidAddress, unsavable

        init(_ error: Error) {
            switch error as? RemoteFailure {
            case .refused: self = .refused
            case .untrusted: self = .untrusted
            case .incompatible: self = .incompatible
            case .invalidAddress: self = .invalidAddress
            case .storage: self = .unsavable
            case .unavailable, nil: self = .offline
            }
        }

        /// The reason, then what to do about it.
        package func text(_ bundle: Bundle? = nil) -> String {
            PolishClientsText.text("polish.clients.failed." + rawValue, bundle: bundle)
        }
    }

    package var failure: Failure? {
        if case .failed(let failure) = self { failure } else { nil }
    }
}

/// The host chooser's words and the clients' two ways to connect (S-164), in
/// `Resources/PolishClients.xcstrings` of this package.
package enum PolishClientsText {
    package static let table = "PolishClients"
    package static let keys = ["polish.clients.title", "polish.clients.current", "polish.clients.unpaired",
                               "polish.clients.code", "polish.clients.check", "polish.clients.cancel",
                               "polish.clients.checking", "polish.clients.retry", "polish.clients.retry.label",
                               "polish.clients.return", "polish.clients.kept", "polish.clients.open",
                               "polish.clients.reconnectSaved", "polish.clients.connectCode", "polish.clients.pairCode"]
        + HostChange.Failure.allCases.map { "polish.clients.failed." + $0.rawValue }
        + DeclinedTap.Notice.allCases.map { "polish.clients.notSent." + $0.rawValue }

    package static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "Connected to Studio. It keeps refreshing until a new host is checked and saved."
    package static func current(_ host: String?, bundle: Bundle? = nil) -> String {
        guard let host else { return text("polish.clients.unpaired", bundle: bundle) }
        return String(format: text("polish.clients.current", bundle: bundle), host)
    }

    /// "Return to Studio": Back out of the chooser to the host still connected.
    package static func back(_ host: String?, bundle: Bundle? = nil) -> String {
        guard let host else { return text("polish.clients.cancel", bundle: bundle) }
        return String(format: text("polish.clients.return", bundle: bundle), host)
    }

    /// "Nothing changed. Studio is still your host."
    package static func kept(_ host: String, bundle: Bundle? = nil) -> String {
        String(format: text("polish.clients.kept", bundle: bundle), host)
    }

    /// The requests still open on the active host, which a switch leaves behind, with each locale's
    /// zero, one and plural forms.
    package static func open(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("polish.clients.open", bundle: bundle), locale: locale, count)
    }
}

/// A destination a remote client can show (S-157): the Studio's queue, its sessions and its
/// accounts, under what the host permits, and this client's own connection settings. Overview,
/// Inbox, Decisions, Activity, Metrics and Configuration stay on the Studio.
package enum RemoteDestination: String, CaseIterable, Hashable, Identifiable, Sendable {
    case projects, sessions, accounts, settings

    package var id: String { rawValue }

    /// The workspace destinations a local window offers, of which a client keeps only these four.
    package static let workspaceCount = 10

    /// The sidebar's label, in the table both clients share.
    package func title(_ bundle: Bundle? = nil) -> String { ClientText.text("client.destination." + rawValue, bundle: bundle) }

    package var symbol: String {
        switch self {
        case .projects: StudioPane.board.symbol
        case .sessions: StudioPane.sessions.symbol
        case .accounts: StudioPane.accounts.symbol
        case .settings: "gearshape"
        }
    }

    /// The Studio view this destination reads; nil for Settings, which reads nothing from the host.
    package var pane: StudioPane? {
        switch self {
        case .projects: .board
        case .sessions: .sessions
        case .accounts: .accounts
        case .settings: nil
        }
    }

    /// Projects once the host has answered a Board read, Sessions and Accounts once it has answered
    /// theirs, and Settings always: a client never offers a view its host has not sent it.
    package static func permitted(board: RemoteBoardState?, sessions: RemoteSessionsState?,
                                  accounts: RemoteAccountsState?) -> [RemoteDestination] {
        guard board != nil else { return [.settings] }
        return [.projects] + (sessions == nil ? [] : [.sessions]) + (accounts == nil ? [] : [.accounts]) + [.settings]
    }

    /// This destination when `permitted` holds it, otherwise the first that does.
    package func shown(in permitted: [RemoteDestination]) -> RemoteDestination {
        permitted.contains(self) ? self : permitted.first ?? .settings
    }
}

/// What a remote client's connection says (S-157). Never connected, a fresh empty Board and an
/// incompatible host each read differently; a refusal or a changed identity has cleared the data.
package enum ClientState: String, CaseIterable, Sendable {
    case never, connecting, fresh, empty, stale, unavailable, refused, untrusted, incompatible, storage, invalid

    package init(status: RemoteText, board: RemoteBoardState?) {
        switch status {
        case .idle: self = .never
        case .connecting: self = .connecting
        case .connected:
            let empty = board.map { $0.rows.isEmpty && $0.readAt != nil && $0.failedAt == nil } ?? false
            self = empty ? .empty : .fresh
        case .stale: self = .stale
        case .refused: self = .refused
        case .untrusted: self = .untrusted
        case .incompatible: self = .incompatible
        case .storage: self = .storage
        case .invalidAddress: self = .invalid
        default: self = .unavailable
        }
    }

    package func text(_ bundle: Bundle? = nil) -> String { ClientText.text("client.state." + rawValue, bundle: bundle) }

    /// A symbol beside the words, never colour alone.
    package var symbol: String {
        switch self {
        case .never: "desktopcomputer"
        case .connecting: "antenna.radiowaves.left.and.right"
        case .fresh, .empty: "checkmark.shield.fill"
        case .stale, .unavailable: "wifi.slash"
        case .refused, .untrusted, .incompatible, .storage, .invalid: "exclamationmark.shield.fill"
        }
    }

    /// The host's reads may be shown: fresh, empty, or the last success kept while offline.
    package var showsData: Bool { self == .fresh || self == .empty || self == .stale }

    /// Reconnecting with the saved enrollment is worth offering.
    package var offersReconnect: Bool { self == .stale || self == .unavailable || self == .never }
}

/// Strings both remote clients share for their sidebar, scope and connection settings (S-157),
/// in `Resources/Workspace.xcstrings` of this package.
package enum ClientText {
    package static let table = "Workspace"
    package static let keys = RemoteDestination.allCases.map { "client.destination." + $0.rawValue }
        + ClientState.allCases.map { "client.state." + $0.rawValue }
        + ["client.sidebar", "client.host", "client.scope", "client.kept", "client.reconnect", "client.pair",
           "client.pair.detail", "client.connection", "client.sidebar.show", "client.update.never"]

    package static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// The host's spoken name: "Host: Studio".
    package static func host(_ name: String, bundle: Bundle? = nil) -> String {
        String(format: text("client.host", bundle: bundle), name)
    }

    /// How many workspace destinations stay on the Studio: "6 views stay on the Studio", with each
    /// locale's zero and plural forms.
    package static func kept(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("client.kept", bundle: bundle), locale: locale, count)
    }

    /// The scope beside the host: what this client may do, then how much stays on the Studio.
    package static func scope(_ permitted: [RemoteDestination], bundle: Bundle? = nil,
                              locale: Locale = .current) -> [String] {
        [text("client.scope", bundle: bundle),
         kept(max(0, RemoteDestination.workspaceCount - permitted.count), bundle: bundle, locale: locale)]
    }
}

/// What a remote client says while it operates the Studio's sessions and accounts (S-159): which
/// execution a row is, so a stop names one session and never its peer or a later replacement, and
/// how many sessions wait for a shared resource. In `Resources/Workspace.xcstrings`.
package enum OperateText {
    package static let keys = ["client.session.run", "client.session.stop", "client.session.waiting"]

    /// The part of an execution identity a row shows: its first eight characters, and the marks
    /// that keep two identities from one start apart. The whole identity stays what a stop names.
    package static func short(_ execution: String) -> String {
        String(execution.prefix(8)) + execution.dropFirst(16)
    }

    /// "Run 3f9a01c2": the execution a remote row shows beside its item.
    package static func run(_ execution: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: ClientText.text("client.session.run", bundle: bundle), locale: locale, short(execution))
    }

    /// "Stop S-91, run 3f9a01c2, on Codex cleanly": a remote Stop's spoken name, which names the one
    /// execution it asks the Studio to stop.
    package static func stop(item: String, execution: String, account: String, bundle: Bundle? = nil,
                             locale: Locale = .current) -> String {
        String(format: ClientText.text("client.session.stop", bundle: bundle), locale: locale, item, short(execution),
               account)
    }

    /// "Nothing waits for a resource", "1 waits for a resource", "2 wait for a resource": the
    /// sessions held for a build lease or UI gate, with each locale's forms.
    package static func waiting(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: ClientText.text("client.session.waiting", bundle: bundle), locale: locale, count)
    }
}
