import CroisquesseinRemote
import SwiftUI

/// The Sessions view's content, the same on the Studio's Mac and on a remote client: the title
/// and running count, then one row per session or the empty state. `actions` gives each row its
/// Mac controls; a remote list passes none. A remote list may pass `stop`, each row's Stop cleanly,
/// and `notices`, the outcomes of this client's stops whose rows have gone (S-105).
package struct SessionsList: View {
    let model: SessionsViewModel
    var compact = false
    var actions: ((SessionRowModel) -> SessionRowActions)?
    var stop: (@MainActor (SessionRowModel) -> SessionStopControl)?
    var notices: [SessionStop] = []

    package init(model: SessionsViewModel, compact: Bool = false,
                 actions: ((SessionRowModel) -> SessionRowActions)? = nil,
                 stop: (@MainActor (SessionRowModel) -> SessionStopControl)? = nil, notices: [SessionStop] = []) {
        self.model = model
        self.compact = compact
        self.actions = actions
        self.stop = stop
        self.notices = notices
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: SessionsLayout.sectionGap) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(SessionsStrings.string("sessions.title"))
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                if !model.rows.isEmpty {
                    Text(SessionsStrings.runningCount(model.runningCount))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
                Spacer(minLength: 0)
            }
            // S-159: a remote list says how many sessions wait for a build lease or UI gate.
            if model.isRemote, !model.rows.isEmpty {
                Label(OperateText.waiting(Self.waiting(model)), systemImage: StatusRole.waiting.symbol)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityIdentifier("sessions.waiting")
            }
            ForEach(notices, id: \.request) { notice in
                StopNotice(notice: notice)
            }
            if model.rows.isEmpty {
                EmptySessions(text: model.emptyText())
            } else {
                VStack(alignment: .leading, spacing: SessionsLayout.rowGap) {
                    ForEach(model.rows) { row in
                        SessionRow(row: row, actions: model.showsLocalDetail ? actions?(row) : nil, compact: compact,
                                   remoteStop: model.isRemote ? stop?(row) : nil, identified: model.isRemote)
                    }
                }
            }
        }
    }
}

extension SessionsList {
    /// The sessions held waiting for a build lease or UI gate (S-159).
    package static func waiting(_ model: SessionsViewModel) -> Int {
        model.rows.filter { $0.lease.state == .waiting }.count
    }
}

/// The Sessions view's spacing, in points.
package enum SessionsLayout {
    package static let margin: CGFloat = 28
    static let sectionGap: CGFloat = 18
    static let rowGap: CGFloat = 12
    static let stripeWidth: CGFloat = 6
    /// The width of the output tail's panel.
    static let tailWidth: CGFloat = 400
    /// The width of the Stop cleanly and Open worktree column.
    static let actionsWidth: CGFloat = 180
    /// The least width of each figure (Elapsed, Tokens, Changes).
    static let figureWidth: CGFloat = 140
}

/// The outcome of a stop whose row a read no longer lists: "S-902 on Codex", then what happened.
private struct StopNotice: View {
    let notice: SessionStop

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(SessionsStrings.stopSubject(item: notice.item, account: notice.account.displayName))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            StopNote(outcome: notice.outcome, text: SessionsStrings.string(SessionStopControl.noteKey(notice.outcome)))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .overlay(alignment: .leading) {
            Rectangle().fill(notice.account.hue).frame(width: SessionsLayout.stripeWidth)
        }
        .clipShape(RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("session.\(notice.item).stopNotice")
    }
}

private struct EmptySessions: View {
    let text: (title: String, detail: String)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text.title)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            Text(text.detail)
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .accessibilityElement(children: .combine)
    }
}

/// A remote client's Sessions pane: the Studio's name, whether the view is fresh or the last one
/// known, when it was read, then the list. Stale keeps the rows and says so.
package struct RemoteSessionsPane: View {
    let sessions: RemoteSessionsState
    let updated: Date
    let stale: Bool
    var compact = false
    var stop: (@MainActor (SessionRowModel) -> SessionStopControl)?
    var notices: [SessionStop] = []

    package init(sessions: RemoteSessionsState, updated: Date, stale: Bool, compact: Bool = false,
                 stop: (@MainActor (SessionRowModel) -> SessionStopControl)? = nil, notices: [SessionStop] = []) {
        self.sessions = sessions
        self.updated = updated
        self.stale = stale
        self.compact = compact
        self.stop = stop
        self.notices = notices
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: SessionsLayout.sectionGap) {
            RemoteFreshness(stale: stale, updated: updated, staleText: SessionsStrings.string("sessions.remote.stale"))
            SessionsList(model: SessionsViewModel(remote: sessions), compact: compact, stop: stop, notices: notices)
        }
    }
}

/// Fresh or stale, as a symbol, a role and words, then the last update.
package struct RemoteFreshness: View {
    let stale: Bool
    let updated: Date
    let staleText: String

    package init(stale: Bool, updated: Date, staleText: String) {
        self.stale = stale
        self.updated = updated
        self.staleText = staleText
    }

    package var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { freshness; update }
            VStack(alignment: .leading, spacing: 6) { freshness; update }
        }
    }

    private var freshness: some View {
        Label(stale ? staleText : RemoteText.fresh.text(), systemImage: stale ? "wifi.slash" : "checkmark.shield.fill")
            .font(.headline)
            .foregroundStyle(stale ? StatusRole.attention.role : Palette.tier1)
    }

    private var update: some View {
        Text(RemoteText.update.text() + " · " + updated.formatted(date: .abbreviated, time: .standard))
            .font(.subheadline).monospacedDigit().foregroundStyle(Palette.textSecondary)
            // B-49: at a large type size the time wraps rather than running off the page.
            .fixedSize(horizontal: false, vertical: true)
            .probedFrame("remote.update")
    }
}

/// The views a remote client offers, in both shells' order.
package enum StudioPane: String, CaseIterable, Hashable, Sendable {
    case board, sessions, accounts

    package var title: String { title(nil) }

    /// The title from `bundle`, one locale's strings, or the app's own when nil (B-10).
    package func title(_ bundle: Bundle?) -> String {
        switch self {
        case .board: BoardStrings.string("board.title", bundle: bundle)
        case .sessions: SessionsStrings.string("sessions.title", bundle: bundle)
        case .accounts: AccountCapacityStrings.string("accounts.title", bundle: bundle)
        }
    }

    /// The Mac sidebar's symbols for the same views.
    package var symbol: String {
        switch self {
        case .board: "rectangle.split.3x1"
        case .sessions: "waveform.path.ecg"
        case .accounts: "gauge.with.dots.needle.67percent"
        }
    }
}
