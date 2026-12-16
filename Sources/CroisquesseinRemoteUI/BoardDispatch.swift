import CroisquesseinRemote
import Foundation
import SwiftUI

/// One Dispatch this client sent for one Board item (S-126), and what became of it. The Mac's
/// remote panel and the iPad queue share it; only their shells differ.
package struct BoardDispatch: Equatable, Sendable {
    package enum Outcome: Equatable, Sendable {
        /// Sent; no answer yet.
        case pending
        /// The reply was lost, or the Studio had not settled it: shown until a read carries the
        /// host's record of this request. A row that appears or vanishes confirms nothing.
        case unknown
        /// Started on the Studio's chosen account; `execution` is the session a Sessions read
        /// shows it as, when the Studio saw it start.
        case started(account: RemoteSessionsState.Account?, execution: String?)
        /// Nothing started, and the same item may start later as a new request.
        case waiting(RemoteDispatchOutcome.Reason)
        /// Nothing started: the Studio turned it down, for this reason when it gave one.
        case refused(RemoteDispatchOutcome.Reason?)

        /// The Studio's answer as an outcome; nil while it has none.
        package init?(_ result: RemoteActionReceipt.Result, _ dispatch: RemoteDispatchOutcome?) {
            switch result {
            case .applied: self = .started(account: dispatch?.account, execution: dispatch?.execution)
            case .pending: return nil
            case .unlisted, .conflict, .unavailable, .refused, .failed:
                if let reason = dispatch?.reason, reason.isWait {
                    self = .waiting(reason)
                } else {
                    self = .refused(dispatch?.reason)
                }
            }
        }

        /// The host has said what happened.
        package var isSettled: Bool {
            switch self {
            case .pending, .unknown: false
            case .started, .waiting, .refused: true
            }
        }

        /// Another Dispatch of the same attempt may be sent: never while one may be in flight, may
        /// have started unseen, or has started.
        package var allowsAnother: Bool {
            switch self {
            case .pending, .unknown, .started: false
            case .waiting, .refused: true
            }
        }

        /// The words under the control, in the `Remote` table.
        package var text: RemoteText {
            switch self {
            case .pending: .dispatchPending
            case .unknown: .dispatchUnknown
            case .started(_, let execution): execution == nil ? .dispatchStartedUnlisted : .dispatchStarted
            case .waiting(let reason): RemoteText(reason)
            case .refused(let reason): reason.map(RemoteText.init) ?? .dispatchRefused
            }
        }

        /// The note's symbol; nil while waiting for the answer, which draws progress instead.
        package var symbol: String? {
            switch self {
            case .pending: nil
            case .unknown: "questionmark.circle.fill"
            case .started: "play.circle.fill"
            case .waiting: "hourglass"
            case .refused: "xmark.octagon.fill"
            }
        }
    }

    package let item: String
    package let title: String
    /// The target the request named: a later attempt on the same item carries another.
    package let target: String
    package let request: UUID
    package var outcome: Outcome
    /// Orders notices by when they were sent.
    package let sent = ContinuousClock.now

    /// Whether this record speaks for `row` as it stands now: its own attempt, or one still open.
    package func covers(_ row: RemoteBoardState.Row) -> Bool {
        row.id == item && (row.target == target || !outcome.isSettled)
    }
}

/// What one Board item's Dispatch offers on a remote client now.
package struct DispatchControl {
    /// False unless the Board is a fresh authenticated read of a source that read cleanly.
    package let enabled: Bool
    /// The item is eligible and carries a target the Studio can start; otherwise no button.
    package let dispatchable: Bool
    package let outcome: BoardDispatch.Outcome?
    /// The started session is in the latest Sessions read, so the shell can link to it.
    package let sessionListed: Bool
    /// Once the started session has gone, where the Studio says that execution stands (S-127).
    package let follow: RemoteBoardState.Execution.State?
    package let act: @MainActor () -> Void

    package init(enabled: Bool, dispatchable: Bool = true, outcome: BoardDispatch.Outcome?,
                 sessionListed: Bool = false, follow: RemoteBoardState.Execution.State? = nil,
                 act: @escaping @MainActor () -> Void) {
        self.enabled = enabled
        self.dispatchable = dispatchable
        self.outcome = outcome
        self.sessionListed = sessionListed
        self.follow = follow
        self.act = act
    }

    /// A tap sends: enabled, eligible, and no Dispatch of this attempt open or started.
    package var canTap: Bool { enabled && dispatchable && (outcome?.allowsAnother ?? true) }

    /// What the note says; nil with nothing to say.
    package var note: RemoteText? {
        outcome?.text ?? (dispatchable && !enabled ? .dispatchOffline : nil)
    }

    /// The note in the reader's language, with the chosen account named for a start.
    package func noteText(bundle: Bundle? = nil, locale: Locale = .current) -> String? {
        guard let note else { return nil }
        if case .started(let account, _) = outcome {
            return String(format: note.text(bundle), locale: locale, account?.displayName ?? "—")
        }
        return note.text(bundle)
    }
}

/// One item a remote Board lists for Dispatch: an eligible card, or one this client dispatched.
package struct DispatchEntry: Identifiable {
    package let id: String
    package let title: String
    package let control: DispatchControl

    package init(id: String, title: String, control: DispatchControl) {
        self.id = id
        self.title = title
        self.control = control
    }
}

extension RemoteText {
    init(_ reason: RemoteDispatchOutcome.Reason) {
        self = switch reason {
        case .queueUnavailable: .reasonQueueUnavailable
        case .targetChanged: .reasonTargetChanged
        case .ineligible: .reasonIneligible
        case .parked: .reasonParked
        case .alreadyStarted: .reasonAlreadyStarted
        case .unknownLanding: .reasonUnknownLanding
        case .protectedTarget: .reasonProtectedTarget
        case .noAccount: .reasonNoAccount
        case .remoteCISaturated: .reasonRemoteCISaturated
        case .notConfigured: .reasonNotConfigured
        case .interrupted: .reasonInterrupted
        }
    }

    /// "Dispatch S-201" for the button's accessibility label.
    package static func dispatchLabel(item: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: RemoteText.dispatchItem.text(bundle), locale: locale, item)
    }
}

/// One item's Dispatch: its id and title, the button while it may be sent, then what happened and
/// a link to the started session. Shared by the Mac panel and the iPad's selected card.
package struct DispatchItem: View {
    let entry: DispatchEntry
    var showsSubject = true
    let showSession: () -> Void

    package init(entry: DispatchEntry, showsSubject: Bool = true, showSession: @escaping () -> Void) {
        self.entry = entry
        self.showsSubject = showsSubject
        self.showSession = showSession
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsSubject {
                Text(verbatim: entry.id + " · " + entry.title)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if entry.control.dispatchable, entry.control.outcome?.allowsAnother ?? true {
                Button { entry.control.act() } label: {
                    Label(RemoteText.dispatch.text(), systemImage: "play.fill")
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Palette.raised, in: Capsule())
                        .overlay { Capsule().strokeBorder(Palette.tier1, lineWidth: 2) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!entry.control.canTap)
                .opacity(entry.control.canTap ? 1 : 0.45)
                .accessibilityLabel(Text(RemoteText.dispatchLabel(item: entry.id)))
                .accessibilityIdentifier("dispatch.\(entry.id)")
            }
            if let text = entry.control.noteText() {
                DispatchNote(outcome: entry.control.outcome, text: text)
            }
            if let follow = entry.control.follow {
                FollowLine(state: follow)
                    .accessibilityIdentifier("dispatch.\(entry.id).follow")
            }
            if entry.control.sessionListed {
                Button(action: showSession) {
                    Label(RemoteText.showSession.text(), systemImage: SessionsLink.symbol)
                        .typeStyle(.body)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.tier2)
                .accessibilityIdentifier("dispatch.\(entry.id).session")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

private enum SessionsLink {
    static let symbol = "arrow.right.circle.fill"
}

/// A Dispatch's outcome as a symbol in its role (or progress while waiting), then its words.
struct DispatchNote: View {
    let outcome: BoardDispatch.Outcome?
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // No outcome means the control is offline; a pending one draws progress.
            if let symbol = outcome == nil ? "wifi.slash" : outcome?.symbol {
                Image(systemName: symbol)
                    .font(.system(size: TypeScale.body + 1, weight: .semibold))
                    .foregroundStyle(role)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text)
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var role: PaletteRole {
        switch outcome {
        case .started: StatusRole.running.role
        case .waiting: Palette.tier3
        case nil: Palette.textSecondary
        default: StatusRole.attention.role
        }
    }
}

/// The Mac panel's Dispatch column: every eligible card and every Dispatch this client sent, then
/// the executions the Studio follows for other Dispatches (S-127).
package struct DispatchList: View {
    let entries: [DispatchEntry]
    let followed: [RemoteBoardState.Execution]
    let showSession: () -> Void

    package init(entries: [DispatchEntry], followed: [RemoteBoardState.Execution] = [],
                 showSession: @escaping () -> Void) {
        self.entries = entries
        self.followed = followed
        self.showSession = showSession
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(RemoteText.dispatchTitle.text())
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textPrimary)
            if entries.isEmpty {
                Text(RemoteText.dispatchNone.text())
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(entries) { entry in
                DispatchItem(entry: entry, showSession: showSession)
            }
            FollowedList(executions: followed)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dispatch.list")
    }
}

/// A followed execution's state (S-127): its symbol in its role, then its word.
package struct FollowLine: View {
    let state: RemoteBoardState.Execution.State

    package init(state: RemoteBoardState.Execution.State) {
        self.state = state
    }

    package var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: state.symbol)
                .font(.system(size: TypeScale.body + 1, weight: .semibold))
                .foregroundStyle(state.role)
            Text(state.word())
                .typeStyle(.body)
                .fontWeight(state == .confirmed ? .bold : .regular)
                .foregroundStyle(Palette.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The executions the Studio follows for every enrolled client (S-127), newest dispatch first:
/// each item, the account it ran on and where its landing stands. Nothing shows while there are none.
package struct FollowedList: View {
    let executions: [RemoteBoardState.Execution]

    package init(executions: [RemoteBoardState.Execution]) {
        self.executions = executions
    }

    package var body: some View {
        if !executions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(RemoteText.followTitle.text())
                    .typeStyle(.body)
                    .fontWeight(.bold)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(executions, id: \.execution) { execution in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: execution.item + " · " + execution.account.displayName)
                            .typeStyle(.body)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                        FollowLine(state: execution.state)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surface(.raised, padding: 12)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(execution.accessibilityText())
                    .accessibilityIdentifier("follow." + execution.execution)
                }
            }
        }
    }
}
