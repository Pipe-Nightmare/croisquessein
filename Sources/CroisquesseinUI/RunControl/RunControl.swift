import CroisquesseinKit
import SwiftUI

/// The same compact group appears in the window toolbar and in headless captures.
public struct RunControl: View {
    @Bindable private var model: RunControlModel
    private let ledger: LedgerState
    @State private var showsBound = false
    @State private var showsResets = false

    public init(model: RunControlModel, ledger: LedgerState) {
        self.model = model
        self.ledger = ledger
    }

    public var body: some View {
        HStack(spacing: 10) {
            modes
            Button {
                showsBound.toggle()
            } label: {
                Label(Strings.bound(model.bound), systemImage: "slider.horizontal.3")
            }
            .buttonStyle(RunControlButtonStyle())
            .accessibilityLabel(Text(Strings.text("runControl.bound") + ": " + Strings.bound(model.bound)))
            .popover(isPresented: $showsBound) { boundEditor }
            .disabled(model.pending != nil || model.active?.running == true || model.busy)

            if let schedule = model.pending {
                Text(Strings.reset(schedule.reset, key: "runControl.pending", compact: true))
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityLabel(Strings.reset(schedule.reset, key: "runControl.pending"))
                    .help(Strings.reset(schedule.reset, key: "runControl.pending"))
                Button(Strings.text("runControl.cancelShort")) { Task { await model.cancel() } }
                    .buttonStyle(RunControlButtonStyle())
                    .accessibilityLabel(Strings.text("runControl.cancel"))
                    .disabled(model.busy)
            } else if let run = model.active, run.running {
                Button(Strings.text(run.stopping ? "runControl.stopping" : "runControl.stop")) {
                    Task { await model.stop() }
                }
                .buttonStyle(RunControlButtonStyle())
                .disabled(run.stopping || model.busy)
                Button(Strings.text("runControl.stopNow")) { Task { await model.stop(now: true) } }
                    .buttonStyle(RunControlButtonStyle())
                    .disabled(model.busy)
            } else {
                Button {
                    showsResets.toggle()
                } label: {
                    Label(Strings.text("runControl.schedule"), systemImage: "calendar.badge.clock")
                }
                .buttonStyle(RunControlButtonStyle())
                .disabled(!model.canStartSelected)
                .popover(isPresented: $showsResets) { resetPicker }

                Button {
                    Task { await model.startSelected() }
                } label: {
                    Label(Strings.text("runControl.start"), systemImage: "play.fill")
                }
                .buttonStyle(RunControlButtonStyle(prominent: true))
                .disabled(!model.canStartSelected)
            }

            if let problem = model.problem {
                Text(problem)
                    .foregroundStyle(StatusRole.attention.role)
                    .lineLimit(1)
                    .help(problem)
            } else if let stop = model.active?.stop {
                Text(stop.reason)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .help(stop.reason)
            }
        }
        .controlSize(.small)
        .fixedSize()
    }

    private var modes: some View {
        HStack(spacing: 2) {
            ForEach(RunControlState.Mode.allCases, id: \.self) { mode in
                Button {
                    model.mode = mode
                } label: {
                    Text(Strings.text("runControl.mode." + mode.rawValue))
                        .fontWeight(model.mode == mode ? .semibold : .regular)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background {
                            if model.mode == mode {
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(Color.accentColor.opacity(0.21))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.text("runControl.mode"))
        .disabled(model.pending != nil || model.busy)
    }

    private var boundEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(Strings.text("runControl.bound"), selection: $model.boundKind) {
                Text(Strings.text("runControl.items")).tag(RunControlState.BoundKind.items)
                Text(Strings.text("runControl.until")).tag(RunControlState.BoundKind.until)
            }
            .pickerStyle(.segmented)
            switch model.boundKind {
            case .items:
                TextField(Strings.text("runControl.items"), value: $model.itemCount, format: .number)
            case .until:
                DatePicker(Strings.text("runControl.until"), selection: $model.deadline)
            }
        }
        .padding(14)
        .frame(width: 250)
    }

    private var resetPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            let resets = model.resets(in: ledger)
            if resets.isEmpty {
                Text(Strings.text("runControl.noResets")).foregroundStyle(Palette.textSecondary)
            }
            ForEach(resets) { reset in
                Button(Strings.reset(reset, key: "runControl.reset")) {
                    showsResets = false
                    Task { await model.schedule(at: reset) }
                }
            }
        }
        .padding(14)
    }

    static func capture(_ snapshot: CroisquesseinSnapshot) -> some View {
        RunControl(model: RunControlModel(capture: snapshot.runControl ?? .init(), now: snapshot.now, run: snapshot.hostedRun),
                   ledger: snapshot.ledger)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor))
    }

    public enum Strings {
        public static let keys = [
            "runControl.mode", "runControl.mode.manual", "runControl.mode.attended", "runControl.mode.unattended",
            "runControl.bound", "runControl.items", "runControl.until", "runControl.oneItem", "runControl.itemCount",
            "runControl.deadline", "runControl.start", "runControl.stop", "runControl.stopping", "runControl.stopNow", "runControl.startUnattended", "runControl.schedule",
            "runControl.cancel", "runControl.cancelShort", "runControl.noResets", "runControl.reset", "runControl.pending",
            "runControl.requested", "runControl.cancelled", "runControl.expired",
            "runControl.invalidBound", "runControl.resetPassed", "runControl.scheduleExists",
        ]

        public static func text(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: "RunControl")
        }

        static func bound(_ bound: RunBound) -> String {
            switch bound {
            case .items(1): text("runControl.oneItem")
            case .items(let count): String.localizedStringWithFormat(text("runControl.itemCount"), count)
            case .until(let date):
                String.localizedStringWithFormat(text("runControl.deadline"), dateLabel(date))
            }
        }

        static func reset(_ reset: RunReset, key: String, compact: Bool = false) -> String {
            let date = compact
                ? reset.at.formatted(.dateTime.day().month(.abbreviated).hour().minute())
                : dateLabel(reset.at)
            return String.localizedStringWithFormat(text(key), reset.provider.displayName, date)
        }

        private static func dateLabel(_ date: Date) -> String {
            date.formatted(date: .abbreviated, time: .shortened)
        }
    }
}

/// Draws the controls without an AppKit backing view, including in ImageRenderer.
private struct RunControlButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                prominent ? Color.accentColor.opacity(0.26) : Color.primary.opacity(0.07),
                in: RoundedRectangle(cornerRadius: 5))
            .contentShape(RoundedRectangle(cornerRadius: 5))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}
