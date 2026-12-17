import CroisquesseinKit
import SwiftUI

/// The same compact group appears in the window toolbar and in headless captures.
public struct RunControl: View {
    @Bindable private var model: RunControlModel
    private let ledger: LedgerState
    @State private var showsBound = false
    @State private var showsResets = false
    /// Opens the review of the selected work (S-140). While set, Start is Review and no reset can be
    /// scheduled: a selected run starts only from its review.
    private let reviewSelection: (() -> Void)?

    public init(model: RunControlModel, ledger: LedgerState, reviewSelection: (() -> Void)? = nil) {
        self.model = model
        self.ledger = ledger
        self.reviewSelection = reviewSelection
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
            } else if let reviewSelection {
                Button(action: reviewSelection) {
                    Label(WorkspaceStrings.text("workspace.runReview.open"), systemImage: "list.bullet.clipboard")
                }
                .buttonStyle(RunControlButtonStyle(prominent: true))
                .disabled(!model.canStartSelected)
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
                // A selected run's reason names its selection and the work it left alone (S-140).
                Text(stop.reason)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(3)
                    .frame(maxWidth: 300, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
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

        static func bound(_ bound: RunBound, bundle: Bundle? = nil) -> String {
            switch bound {
            case .items(1): text("runControl.oneItem", bundle: bundle)
            case .items(let count): String.localizedStringWithFormat(text("runControl.itemCount", bundle: bundle), count)
            case .until(let date):
                String.localizedStringWithFormat(text("runControl.deadline", bundle: bundle), dateLabel(date))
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

/// The toolbar's only run content (S-130): while a run is active or scheduled, a status that opens
/// Sessions and the control that stops or cancels it. Idle, it draws nothing, so the toolbar stays
/// clear; idle run setup lives behind Projects' Work project action.
public struct RunIndicator: View {
    /// What the indicator shows, or nil while idle.
    public enum Kind: Equatable {
        case running(stopping: Bool)
        case scheduled(RunReset)

        /// A schedule waiting wins over a finished run; a run counts only while it is running.
        @MainActor public init?(_ model: RunControlModel) {
            if let pending = model.pending {
                self = .scheduled(pending.reset)
            } else if let run = model.active, run.running {
                self = .running(stopping: run.stopping)
            } else {
                return nil
            }
        }
    }

    private let model: RunControlModel
    private let openSessions: () -> Void

    public init(model: RunControlModel, openSessions: @escaping () -> Void) {
        self.model = model
        self.openSessions = openSessions
    }

    /// Opens Sessions in `navigation`, where the run's workers and their stop controls are.
    public static func open(in navigation: Navigation?) {
        navigation?.show(Navigation.sessions)
    }

    public var body: some View {
        if let kind = Kind(model) {
            HStack(spacing: 8) {
                Button(action: openSessions) {
                    Label(WorkspaceStrings.run(kind), systemImage: Self.symbol(kind))
                        .foregroundStyle(Self.role(kind))
                }
                .buttonStyle(RunControlButtonStyle())
                .accessibilityLabel(WorkspaceStrings.openSessions(WorkspaceStrings.run(kind)))
                switch kind {
                case .scheduled:
                    Button(RunControl.Strings.text("runControl.cancelShort")) { Task { await model.cancel() } }
                        .buttonStyle(RunControlButtonStyle())
                        .accessibilityLabel(RunControl.Strings.text("runControl.cancel"))
                        .disabled(model.busy)
                case .running(let stopping):
                    Button(RunControl.Strings.text(stopping ? "runControl.stopping" : "runControl.stop")) {
                        Task { await model.stop() }
                    }
                    .buttonStyle(RunControlButtonStyle())
                    .disabled(stopping || model.busy)
                    Button(RunControl.Strings.text("runControl.stopNow")) { Task { await model.stop(now: true) } }
                        .buttonStyle(RunControlButtonStyle())
                        .disabled(model.busy)
                }
            }
            .controlSize(.small)
            .fixedSize()
        }
    }

    static func symbol(_ kind: Kind) -> String {
        switch kind {
        case .running: StatusRole.running.symbol
        case .scheduled: "calendar.badge.clock"
        }
    }

    static func role(_ kind: Kind) -> PaletteRole {
        switch kind {
        case .running: StatusRole.running.role
        case .scheduled: StatusRole.waiting.role
        }
    }
}

private struct RunControlModelKey: EnvironmentKey {
    static let defaultValue: RunControlModel? = nil
}

extension EnvironmentValues {
    /// The window's run control, which Projects' Work project action opens. Nil in captures and
    /// tests without a service, where the action shows but cannot start anything.
    public var runControlModel: RunControlModel? {
        get { self[RunControlModelKey.self] }
        set { self[RunControlModelKey.self] = newValue }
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

// MARK: Review a selected run (S-140)

/// What a selected run's review shows, in the order it shows it, every line localized here so the
/// strings can be checked without drawing anything.
public struct RunScopeReviewModel: Equatable, Sendable {
    /// One line of the review: a row's number and what is said about it.
    public struct Line: Equatable, Sendable, Identifiable {
        public let id: String
        public let number: String
        public let text: String
    }

    public let review: RunReview
    public let mode: RunMode
    public let bound: RunBound
    public let projects: [String]
    public let locale: Locale
    let bundle: Bundle?
    let boardBundle: Bundle?
    let runBundle: Bundle?

    public init(
        review: RunReview, mode: RunMode, bound: RunBound, projects: [String] = [], bundle: Bundle? = nil,
        boardBundle: Bundle? = nil, runBundle: Bundle? = nil, locale: Locale = .current
    ) {
        self.review = review
        self.mode = mode
        self.bound = bound
        self.projects = projects
        self.bundle = bundle
        self.boardBundle = boardBundle
        self.runBundle = runBundle ?? bundle
        self.locale = locale
    }

    private func text(_ key: String) -> String { WorkspaceStrings.text(key, bundle: bundle) }

    private func format(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }

    private func part(_ key: String, _ value: String) -> String {
        String(format: text("workspace.filter.value"), text(key), value)
    }

    public var title: String { text("workspace.runReview.title") }

    /// The selection, one part a line: "Project: alpha", "Lane: WORKSPACE", "Version: No version",
    /// "Kind: Slice". A part the selection leaves open is not listed.
    public var target: [String] {
        let scope = review.scope
        var lines = [part("workspace.runReview.project", ProjectName.short(scope.repository, among: projects))]
        if let version = scope.version {
            lines.append(part("workspace.filter.version", version.isEmpty ? text("workspace.release.unversioned") : version))
        }
        if let lane = scope.lane {
            lines.append(part("workspace.filter.lane", lane.isEmpty ? text("workspace.lane.unassigned") : lane))
        }
        if let kind = scope.workType {
            lines.append(part("workspace.filter.kind", BoardStrings.className(kind, bundle: boardBundle)))
        }
        return lines
    }

    /// "Nothing in this selection", "1 item included", "3 items included".
    public var included: String { format("workspace.runReview.included", review.included) }
    /// "Nothing left out", "1 item left out", "4 items left out".
    public var excludedCount: String { format("workspace.runReview.excluded", review.excluded.count) }
    /// "No ready work outside it", "1 ready item outside stays untouched", "… items … stay untouched".
    public var outside: String { format("workspace.runReview.outside", review.readyOutside) }

    /// The rows a run would take, in order: "1. S-140 Keep a run inside its selected work".
    public var candidates: [Line] {
        review.candidates.enumerated().map { index, row in
            Line(id: row.id, number: row.number, text: format("workspace.runReview.candidate", index + 1, row.number, row.title))
        }
    }

    /// Said when nothing included can start now: the run would stop at once rather than widen.
    public var nothingToTake: String? { review.candidates.isEmpty ? text("workspace.runReview.none") : nil }

    /// The included rows held back, each with every reason: "S-141: waits on alpha/S-140".
    public var held: [Line] {
        review.held.map { row in
            var reasons = row.skipped.map(\.description)
            if let unavailable = row.unavailable { reasons.append(text("workspace.runReview.unavailable." + unavailable.rawValue)) }
            return Line(id: row.id, number: row.number,
                        text: format("workspace.runReview.reason", row.number, reasons.joined(separator: "; ")))
        }
    }

    /// The rows left out, each with the part it differs in: "B-26: in beta", "S-12: lane BOARD".
    public var excluded: [Line] {
        review.excluded.map { row in
            Line(id: row.id, number: row.number, text: format("workspace.runReview.reason", row.number, exclusion(row.exclusion)))
        }
    }

    private func exclusion(_ exclusion: RunScope.Exclusion) -> String {
        switch exclusion {
        case .project(let repository):
            format("workspace.runReview.exclusion.project", ProjectName.short(repository, among: projects))
        case .version(let version):
            version.isEmpty ? text("workspace.release.unversioned") : format("workspace.runReview.exclusion.version", version)
        case .lane(let lane):
            lane.isEmpty ? text("workspace.lane.unassigned") : format("workspace.runReview.exclusion.lane", lane)
        case .workType(let kind): BoardStrings.className(kind, bundle: boardBundle)
        }
    }

    /// "Up to 1 worker at once", "Up to 2 workers at once": the stricter limit.
    public var workers: String { format("workspace.runReview.workers", review.workerLimit) }

    /// "Stops after 3 items, or when this selection has nothing left".
    public var stopRule: String { format("workspace.runReview.stop", RunControl.Strings.bound(bound, bundle: runBundle)) }

    /// "Mode: Unattended".
    public var modeLine: String {
        part("workspace.runReview.mode", RunControl.Strings.text("runControl.mode." + mode.rawValue, bundle: runBundle))
    }

    /// The search, state filter and sort only change what the list shows.
    public var note: String { text("workspace.runReview.note") }

    public var accessibilityLabel: String {
        format("workspace.runReview.accessibility", target.joined(separator: ", "))
    }
}

/// The review of a selected run: the selection, how much it includes and leaves out, the rows in
/// the order the run would take them, those held back and those left out with their reasons, the
/// worker limit and stopping rule, then Cancel beside Start. Start sends one request.
struct RunScopeReviewView: View {
    let model: RunScopeReviewModel
    /// Nil in a capture: the buttons are drawn and do nothing.
    var start: (() async -> Void)?
    var cancel: (() -> Void)?
    var canStart = true
    /// Why the last request was refused, shown beneath the buttons.
    var problem: String?
    @State private var sending = false
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.title)
                .font(.system(size: TypeScale.body + 4, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(model.target, id: \.self) { line in
                    Text(verbatim: line)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                }
            }
            .typeStyle(.body)
            .accessibilityElement(children: .combine)
            HStack(spacing: 14) {
                Label(model.included, systemImage: "checkmark.circle")
                Label(model.excludedCount, systemImage: "minus.circle")
            }
            .typeStyle(.body)
            .foregroundStyle(Palette.textSecondary)
            section("workspace.runReview.candidates") {
                if let none = model.nothingToTake {
                    Label(none, systemImage: StatusRole.attention.symbol)
                        .foregroundStyle(StatusRole.attention.role)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.candidates) { line in
                    Text(verbatim: line.text)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !model.held.isEmpty {
                section("workspace.runReview.held") {
                    ForEach(model.held) { line in
                        Text(verbatim: line.text)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !model.excluded.isEmpty {
                section("workspace.runReview.left") {
                    ForEach(model.excluded) { line in
                        Text(verbatim: line.text)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(model.outside, systemImage: "lock.circle")
                Label(model.workers, systemImage: "person.2")
                Label(model.stopRule, systemImage: "stop.circle")
                Label(model.modeLine, systemImage: "dial.medium")
                Label(model.note, systemImage: "line.3.horizontal.decrease")
            }
            .typeStyle(.body)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(WorkspaceStrings.text("workspace.review.cancel")) { cancel?() }
                    .buttonStyle(RunControlButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button {
                    guard let start, !sending else { return }
                    sending = true
                    Task { @MainActor in
                        await start()
                        sending = false
                    }
                } label: {
                    Label(WorkspaceStrings.text("workspace.review.start"), systemImage: "play.fill")
                }
                .buttonStyle(RunControlButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!canStart || sending || (start == nil && !drawsForCapture))
            }
            if let problem {
                Label(problem, systemImage: StatusRole.attention.symbol)
                    .typeStyle(.body)
                    .foregroundStyle(StatusRole.attention.role)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 440, alignment: .topLeading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.accessibilityLabel)
    }

    private func section(_ key: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(WorkspaceStrings.text(key))
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .typeStyle(.body)
    }
}

extension WorkspaceStrings {
    /// S-140's keys in the `Workspace` table: the selected run's review and the header's actions.
    public static let runReviewKeys = [
        "workspace.runReview.title", "workspace.runReview.open", "workspace.runReview.project",
        "workspace.runReview.included", "workspace.runReview.excluded", "workspace.runReview.outside",
        "workspace.runReview.candidates", "workspace.runReview.candidate", "workspace.runReview.none",
        "workspace.runReview.held", "workspace.runReview.left", "workspace.runReview.reason",
        "workspace.runReview.unavailable.running", "workspace.runReview.unavailable.parked",
        "workspace.runReview.unavailable.settled", "workspace.runReview.exclusion.project",
        "workspace.runReview.exclusion.version", "workspace.runReview.exclusion.lane", "workspace.runReview.workers",
        "workspace.runReview.stop", "workspace.runReview.mode", "workspace.runReview.note",
        "workspace.runReview.accessibility", "workspace.workLane", "workspace.workRelease", "workspace.workSelection",
    ]
}
