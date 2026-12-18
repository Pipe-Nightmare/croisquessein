import CroisquesseinRemote
import SwiftUI

/// What a row on the Studio's Mac can do. A remote row has none of it.
package struct SessionRowActions {
    /// Whether Stop cleanly can be pressed at all: an engine is behind the window, or a capture.
    let canStop: Bool
    /// True while this row's stop is under way.
    let stopping: Bool
    let stop: () -> Void
    let open: () -> Void

    package init(canStop: Bool, stopping: Bool, stop: @escaping () -> Void, open: @escaping () -> Void) {
        self.canStop = canStop
        self.stopping = stopping
        self.stop = stop
        self.open = open
    }
}

/// A remote row's Stop cleanly (S-105): whether it may be tapped now, the open outcome, and the
/// tap, which asks the Studio once.
package struct SessionStopControl {
    /// False while the view is stale or not yet read: link loss keeps the row, not its control.
    package let enabled: Bool
    /// The session is running, so there is a process to stop; otherwise no button is drawn.
    package let stoppable: Bool
    package let outcome: SessionStop.Outcome?
    package let act: @MainActor () -> Void

    package init(enabled: Bool, stoppable: Bool = true, outcome: SessionStop.Outcome?,
                 act: @escaping @MainActor () -> Void) {
        self.enabled = enabled
        self.stoppable = stoppable
        self.outcome = outcome
        self.act = act
    }

    /// A tap sends: enabled, running, and no stop of this execution in flight, unconfirmed or done.
    package var canTap: Bool { enabled && stoppable && (outcome?.allowsAnother ?? true) }

    /// The note under the button, in the `Sessions` table. Nil with nothing to say.
    package var noteKey: String? {
        outcome.map(Self.noteKey) ?? (stoppable && !enabled ? "sessions.remote.stop.offline" : nil)
    }

    /// What `outcome` says: stopping, refused, did not finish, no answer, or stopped.
    package static func noteKey(_ outcome: SessionStop.Outcome) -> String {
        switch outcome {
        case .pending: "sessions.remote.stop.pending"
        case .unknown: "sessions.remote.stop.unknown"
        case .refused: "sessions.remote.stop.refused"
        case .failed: "sessions.remote.stop.failed"
        case .stopped: "sessions.remote.stop.stopped"
        }
    }

    /// The note's symbol; nil while waiting, which draws progress instead.
    package static func symbol(_ outcome: SessionStop.Outcome?) -> String? {
        switch outcome {
        case .pending: nil
        case .unknown: "questionmark.circle.fill"
        case .refused: "xmark.octagon.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .stopped: "checkmark.circle.fill"
        case nil: "wifi.slash"
        }
    }
}

/// One session: its account's hue down its edge and on its mark, which breathes while the session
/// is live and working; the item, account, status and lease; elapsed time, tokens and diffstat.
/// On the Studio's Mac the output tail follows, monospaced and short, then Stop cleanly and Open
/// worktree. A compact row stacks its states and figures for a narrow window.
package struct SessionRow: View {
    let row: SessionRowModel
    /// Nil on a remote client, which draws no tail and no worktree control.
    let actions: SessionRowActions?
    var compact = false
    /// A remote client's Stop cleanly (S-105). Nil on the Mac and in captures.
    var remoteStop: SessionStopControl?
    /// A remote row names its execution beside its item (S-159), so two sessions, or a session and
    /// its replacement, read apart and a stop says which one it asks for. Nil on the Studio's Mac.
    var identified = false
    @Environment(\.motionPhase) private var phase

    package init(row: SessionRowModel, actions: SessionRowActions?, compact: Bool = false,
                 remoteStop: SessionStopControl? = nil, identified: Bool = false) {
        self.row = row
        self.actions = actions
        self.compact = compact
        self.remoteStop = remoteStop
        self.identified = identified
    }

    package var body: some View {
        HStack(alignment: .top, spacing: compact ? 12 : 18) {
            BreathingMark(role: row.hue, breath: Motion.breathe(phase, live: row.breathes))
            VStack(alignment: .leading, spacing: 12) {
                SessionHeader(row: row, compact: compact, identified: identified)
                let figures = compact
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 26))
                figures {
                    Figure(labelKey: "sessions.label.elapsed") {
                        Text(row.elapsedText())
                    }
                    Figure(labelKey: "sessions.label.tokens") {
                        Text(row.tokensText())
                    }
                    Figure(labelKey: "sessions.label.changes") {
                        HStack(spacing: 8) {
                            Text(row.filesText())
                            if let lines = row.linesText {
                                Text(verbatim: lines)
                                    .typeStyle(.detail)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                }
                if let remoteStop {
                    RemoteStopButton(row: row, control: remoteStop, identified: identified)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let actions {
                TailPanel(lines: row.tail)
                controls(actions)
            }
        }
        .padding(compact ? 14 : Surfaces.padding)
        .padding(.leading, SessionsLayout.stripeWidth)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .leading) {
            Rectangle()
                .fill(row.hue)
                .frame(width: SessionsLayout.stripeWidth)
        }
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identified ? "session.\(row.id)" : "session.\(row.item)")
    }

    private func controls(_ actions: SessionRowActions) -> some View {
        VStack(alignment: .leading, spacing: 8) {
                Button(action: actions.stop) {
                    Label {
                        Text(SessionsStrings.string("sessions.action.stop"))
                    } icon: {
                        Image(systemName: "stop.circle")
                    }
                }
                .disabled(!actions.canStop || !row.canStop || actions.stopping)
                .help(actions.canStop ? "" : SessionsStrings.string("sessions.action.unavailable"))
                Button(action: actions.open) {
                    Label {
                        Text(SessionsStrings.string("sessions.action.open"))
                    } icon: {
                        Image(systemName: "folder")
                    }
                }
                .disabled(row.worktree == nil)
                .help(row.worktree == nil ? SessionsStrings.string("sessions.action.noWorktree") : "")
            }
            .buttonStyle(SessionButtonStyle())
            .frame(width: SessionsLayout.actionsWidth)
    }
}

/// Stop cleanly on a remote client, outlined in the account's hue, and under it what became of the
/// last tap: stopping, refused, did not finish, no answer, or stopped.
struct RemoteStopButton: View {
    let row: SessionRowModel
    let control: SessionStopControl
    /// Names the execution in the spoken label and identifier (S-159).
    var identified = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if control.stoppable {
                Button { control.act() } label: {
                    Label(SessionsStrings.string("sessions.action.stop"), systemImage: "stop.circle.fill")
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Palette.raised, in: Capsule())
                        .overlay { Capsule().strokeBorder(row.hue, lineWidth: 2) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!control.canTap)
                .opacity(control.canTap ? 1 : 0.45)
                .accessibilityLabel(Text(identified
                    ? OperateText.stop(item: row.item, execution: row.id, account: row.name)
                    : SessionsStrings.stopLabel(item: row.item, account: row.name)))
                .accessibilityIdentifier(identified ? "session.\(row.id).stop" : "session.\(row.item).stop")
            }
            if let key = control.noteKey {
                StopNote(outcome: control.outcome, text: SessionsStrings.string(key))
            }
        }
    }
}

/// A stop's outcome as a symbol in its role (or progress while waiting), then its words.
struct StopNote: View {
    let outcome: SessionStop.Outcome?
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let symbol = SessionStopControl.symbol(outcome) {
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
        case .stopped: StatusRole.running.role
        case nil: Palette.textSecondary
        default: StatusRole.attention.role
        }
    }
}

/// A session mark in its account's hue, at one phase of a breath. A still mark has no halo.
package struct BreathingMark: View {
    static let diameter: CGFloat = 22
    let role: PaletteRole
    let breath: Motion.Breath

    package init(role: PaletteRole, breath: Motion.Breath) {
        self.role = role
        self.breath = breath
    }

    package var body: some View {
        ZStack {
            Circle()
                .fill(role)
                .opacity(breath.haloOpacity)
                .frame(width: Self.diameter * breath.haloScale, height: Self.diameter * breath.haloScale)
            Circle()
                .fill(role)
                .frame(width: Self.diameter * breath.scale, height: Self.diameter * breath.scale)
        }
        .frame(width: Self.diameter * Motion.haloPeakScale, height: Self.diameter * Motion.haloPeakScale)
        .accessibilityHidden(true)
    }
}

/// The item, its account, its status and its lease, each state a symbol, a role and a word.
private struct SessionHeader: View {
    let row: SessionRowModel
    let compact: Bool
    var identified = false

    var body: some View {
        if compact {
            stacked
        } else {
            // S-159: a row too narrow for one line, as in a narrow window or a long translation,
            // stacks its states rather than cutting a word.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    item
                    account
                    if identified { run }
                    MarkLine(mark: row.status.mark, text: row.status.mark.word)
                    MarkLine(mark: row.lease.mark, text: row.lease.text())
                    Spacer(minLength: 0)
                }
                stacked
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                item
                account
                if identified { run }
            }
            MarkLine(mark: row.status.mark, text: row.status.mark.word)
            MarkLine(mark: row.lease.mark, text: row.lease.text())
        }
    }

    /// "Run 3f9a01c2", monospaced: which execution of the item this row is.
    private var run: some View {
        Text(OperateText.run(row.id))
            .typeStyle(.detail)
            .foregroundStyle(Palette.textSecondary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityIdentifier("session.\(row.id).run")
    }

    private var item: some View {
        Text(verbatim: row.item)
            .typeStyle(.title)
            .foregroundStyle(Palette.textPrimary)
    }

    private var account: some View {
            HStack(spacing: 6) {
                // S-38: while the item travels, an arrow in the destination's hue leads the words.
                if let destination = row.handoffTo {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: TypeScale.body + 2, weight: .semibold))
                        .foregroundStyle(destination.hue)
                }
                Text(row.accountText())
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
    }
}

/// A figure's label above its value.
private struct Figure<Value: View>: View {
    let labelKey: String
    @ViewBuilder let value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(SessionsStrings.string(labelKey))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            value
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
        }
        // A shared least width lines the figures up from row to row.
        .frame(minWidth: SessionsLayout.figureWidth, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The output tail, monospaced on `raised`, its lines clipped rather than wrapped.
private struct TailPanel: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(SessionsStrings.string("sessions.label.output"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            if lines.isEmpty {
                Text(SessionsStrings.string("sessions.tail.empty"))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .frame(width: SessionsLayout.tailWidth, alignment: .leading)
        .surface(.raised, padding: 10)
        .accessibilityElement(children: .combine)
    }
}

/// A state as its symbol in its role, then its words.
private struct MarkLine: View {
    let mark: SessionMarkStyle
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: mark.symbol)
                .font(.system(size: TypeScale.body + 2, weight: .semibold))
                .foregroundStyle(mark.role)
            Text(text)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A calm capsule on `raised`, drawn by SwiftUI so a capture draws it too.
private struct SessionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}
