import CroisquesseinKit
import SwiftUI

/// The Sessions view: one row per session, newest first, each wearing its account's hue, its mark
/// breathing while the session is live and working. Built from the snapshot's `SessionsState`
/// alone, with every elapsed time taken from the snapshot's `now`.
///
/// Stop cleanly calls the `sessionActions` the window passes in; without them it cannot be pressed,
/// except in a capture, which draws the window as it stands with an engine behind it
/// ([D-35](DECISIONS.md)). Open worktree goes through `worktreeOpener`, Finder by default.
public struct SessionsView: View {
    public let snapshot: CroisquesseinSnapshot
    @Environment(\.sessionActions) private var actions
    @Environment(\.worktreeOpener) private var opener
    @Environment(\.drawsForCapture) private var drawsForCapture
    @State private var stopping: Set<String> = []

    public init(snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        let model = SessionsViewModel(sessions: snapshot.sessions, now: snapshot.now)
        let content = VStack(alignment: .leading, spacing: SessionsLayout.sectionGap) {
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
            if model.rows.isEmpty {
                EmptySessions()
            } else {
                VStack(alignment: .leading, spacing: SessionsLayout.rowGap) {
                    ForEach(model.rows) { row in
                        SessionRow(
                            row: row, canStop: actions != nil || drawsForCapture,
                            stopping: stopping.contains(row.id),
                            stop: { stop(row) },
                            open: { SessionsViewModel.openWorktree(row, with: opener) })
                    }
                }
            }
        }
        .padding(SessionsLayout.margin)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        Group {
            if drawsForCapture {
                content.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView(.vertical) { content }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }

    /// One press, one stop: the button is disabled until the stop returns.
    private func stop(_ row: SessionRowModel) {
        guard let actions, !stopping.contains(row.id) else { return }
        stopping.insert(row.id)
        Task { @MainActor in
            await SessionsViewModel.stop(row, with: actions)
            stopping.remove(row.id)
        }
    }
}

/// The Sessions view's spacing, in points.
enum SessionsLayout {
    static let margin: CGFloat = 28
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

private struct EmptySessions: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(SessionsStrings.string("sessions.empty"))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            Text(SessionsStrings.string("sessions.empty.detail"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
    }
}

private struct SessionActionsKey: EnvironmentKey {
    static let defaultValue: (any SessionActions)? = nil
}

private struct WorktreeOpenerKey: EnvironmentKey {
    static let defaultValue: any WorktreeOpener = FinderWorktreeOpener()
}

extension EnvironmentValues {
    /// What Stop cleanly calls. Nil (the default) until the window passes the engine's actions;
    /// the button cannot be pressed then.
    public var sessionActions: (any SessionActions)? {
        get { self[SessionActionsKey.self] }
        set { self[SessionActionsKey.self] = newValue }
    }

    /// What Open worktree calls: Finder unless a test or the window passes another.
    public var worktreeOpener: any WorktreeOpener {
        get { self[WorktreeOpenerKey.self] }
        set { self[WorktreeOpenerKey.self] = newValue }
    }
}
