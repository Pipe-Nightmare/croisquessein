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
    /// Opens the item's review (S-158): the entry offers Review in place of Dispatch, so nothing
    /// starts from a list. Nil sends from this button, as the review's own confirmation does.
    var review: (() -> Void)?
    let showSession: () -> Void

    package init(entry: DispatchEntry, showsSubject: Bool = true, review: (() -> Void)? = nil,
                 showSession: @escaping () -> Void) {
        self.entry = entry
        self.showsSubject = showsSubject
        self.review = review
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
            if let review {
                Button(action: review) {
                    Label(ReviewText.text("review.open"), systemImage: "doc.text.magnifyingglass")
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Palette.raised, in: Capsule())
                        .overlay { Capsule().strokeBorder(Palette.tier2, lineWidth: 2) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(ReviewText.open(item: entry.id)))
                .accessibilityIdentifier("review.\(entry.id)")
            } else if entry.control.dispatchable, entry.control.outcome?.allowsAnother ?? true {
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

// MARK: Review one item (S-158)

/// Strings for browsing a remote Board and reviewing one item (S-158), in this package's
/// `Resources/Workspace.xcstrings`.
package enum ReviewText {
    package static let keys = [
        "review.title", "review.back", "review.open", "review.open.item", "review.host", "review.account",
        "review.scope", "review.lane", "review.ready", "review.notReady", "review.noTarget", "review.search",
        "review.matches", "review.browse", "review.accessibility",
    ]

    package static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: ClientText.table)
    }

    static func format(_ key: String, bundle: Bundle?, locale: Locale, _ arguments: any CVarArg...) -> String {
        String(format: text(key, bundle: bundle), locale: locale, arguments: arguments)
    }

    /// "Review S-201", the list button's spoken name.
    package static func open(item: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("review.open.item", bundle: bundle, locale: locale, item)
    }

    /// "No items match", "1 item matches", "3 items match", with each locale's forms.
    package static func matches(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("review.matches", bundle: bundle, locale: locale, count)
    }
}

extension RemoteBoardState.Row {
    /// Whether the row answers `query` (S-158): every word found, in any case, accent or width, in
    /// its item label, title or lane. The Board's order is kept; a search only hides rows.
    package func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let fields = [id, title, lane]
        return words.allSatisfy { word in
            fields.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil }
        }
    }
}

/// One item's review on a remote client (S-158): the exact item, where it would start, that the
/// Studio chooses the account, that nothing wider than this item can start, and whether it is
/// ready. Every line comes from the Board read; the opaque target is sent, never shown.
package struct RemoteReview {
    package let row: RemoteBoardState.Row
    package let host: String
    package let dependents: [String]
    /// Nil for a reader that cannot act: the review explains and offers no Dispatch.
    package let control: DispatchControl?
    let bundle: Bundle?
    let locale: Locale

    package init(row: RemoteBoardState.Row, host: String, dependents: [String] = [], control: DispatchControl?,
                 bundle: Bundle? = nil, locale: Locale = .current) {
        self.row = row
        self.host = host
        self.dependents = dependents
        self.control = control
        self.bundle = bundle
        self.locale = locale
    }

    package var title: String { ReviewText.text("review.title", bundle: bundle) }
    package var back: String { ReviewText.text("review.back", bundle: bundle) }
    /// "S-201 · Dispatch from either native Board".
    package var subject: String { row.id + " · " + row.title }
    package var lane: String? {
        row.lane.isEmpty ? nil : ReviewText.format("review.lane", bundle: bundle, locale: locale, row.lane)
    }
    /// "Starts on Studio".
    package var hostLine: String { ReviewText.format("review.host", bundle: bundle, locale: locale, host) }
    /// "Studio chooses the account under its own rules": a client never picks one.
    package var account: String { ReviewText.format("review.account", bundle: bundle, locale: locale, host) }
    /// One item only: no lane, version or run setting can start from a client.
    package var scope: String { ReviewText.text("review.scope", bundle: bundle) }

    /// The Studio can start this item from a client: eligible, with a target.
    package var dispatchable: Bool { row.status == .eligible && row.target != nil }

    /// Before any Dispatch, whether one may be sent; nil once an outcome speaks instead.
    package var readiness: String? {
        guard control?.outcome == nil else { return nil }
        if row.target == nil { return ReviewText.text("review.noTarget", bundle: bundle) }
        return ReviewText.text(control?.canTap == true ? "review.ready" : "review.notReady", bundle: bundle)
    }

    package var readinessRole: StatusRole { control?.canTap == true ? .landed : .attention }

    /// "Waits on S-201" for an item that is not ready because of other work or a decision.
    package var waits: String? {
        row.waitsOn.isEmpty ? nil : BoardStrings.waitsOn(row.waitsOn, bundle: bundle, locale: locale)
    }

    package var accessibilityLabel: String {
        ReviewText.format("review.accessibility", bundle: bundle, locale: locale, row.id)
    }

    /// Every line the review shows, for checking what crosses to a client.
    package var lines: [String] {
        [title, back, subject, lane, hostLine, account, scope, readiness, waits].compactMap { $0 }
            + [control?.noteText(bundle: bundle, locale: locale)].compactMap { $0 }
    }
}

/// The review both clients draw (S-158): Back first, which starts nothing, then the item and what a
/// confirmation would do, then the one Dispatch and what became of it.
package struct RemoteReviewView: View {
    let review: RemoteReview
    let back: (() -> Void)?
    let showSession: () -> Void

    package init(review: RemoteReview, back: (() -> Void)?, showSession: @escaping () -> Void = {}) {
        self.review = review
        self.back = back
        self.showSession = showSession
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let back {
                Button(action: back) {
                    Label(review.back, systemImage: "chevron.backward")
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.tier2)
                .accessibilityIdentifier("review.back")
            }
            Text(review.title)
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: review.subject)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let lane = review.lane {
                    Text(lane).typeStyle(.body).foregroundStyle(Palette.textSecondary)
                }
                StatusLine(status: review.row.status)
                if let waits = review.waits {
                    Label(waits, systemImage: "arrow.turn.up.left")
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textPrimary)
                }
                if !review.dependents.isEmpty {
                    Label(RemoteText.dependents.text() + " · " + review.dependents.formatted(),
                          systemImage: "arrow.turn.down.right")
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Label(review.hostLine, systemImage: "desktopcomputer")
                Label(review.account, systemImage: "wand.and.stars")
                Label(review.scope, systemImage: "1.circle")
            }
            .typeStyle(.body)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            if let readiness = review.readiness {
                Label(readiness, systemImage: review.readinessRole.symbol)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(review.readinessRole.role)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let control = review.control, control.dispatchable || control.outcome != nil {
                DispatchItem(entry: DispatchEntry(id: review.row.id, title: review.row.title, control: control),
                             showsSubject: false, showSession: showSession)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(review.accessibilityLabel)
        .accessibilityIdentifier("review")
    }
}

/// The Mac's browse column (S-158): a search over the Board, every matching item in the Board's
/// order with Review, then this client's Dispatches whose items have left the Board.
package struct BrowseList: View {
    let entries: [DispatchEntry]
    let gone: [DispatchEntry]
    let followed: [RemoteBoardState.Execution]
    @Binding var query: String
    let searching: Bool
    /// Draws the search field as a caption, as a capture must: ImageRenderer draws no text field.
    let capture: Bool
    let review: (String) -> Void
    let showSession: () -> Void

    package init(entries: [DispatchEntry], gone: [DispatchEntry] = [], followed: [RemoteBoardState.Execution] = [],
                 query: Binding<String>, capture: Bool = false, review: @escaping (String) -> Void,
                 showSession: @escaping () -> Void) {
        self.entries = entries
        self.gone = gone
        self.followed = followed
        _query = query
        searching = !query.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty
        self.capture = capture
        self.review = review
        self.showSession = showSession
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(ReviewText.text("review.browse"))
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Group {
                if capture {
                    Label(query.isEmpty ? ReviewText.text("review.search") : query, systemImage: "magnifyingglass")
                        .foregroundStyle(query.isEmpty ? Palette.textSecondary : Palette.textPrimary)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
                } else {
                    TextField(ReviewText.text("review.search"), text: $query)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("review.search")
                }
            }
            .typeStyle(.body)
            if searching {
                Text(ReviewText.matches(entries.count))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityIdentifier("review.matches")
            }
            ForEach(entries) { entry in
                DispatchItem(entry: entry, review: { review(entry.id) }, showSession: showSession)
            }
            ForEach(gone) { entry in
                DispatchItem(entry: entry, showSession: showSession)
            }
            FollowedList(executions: followed)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.browse")
    }
}
