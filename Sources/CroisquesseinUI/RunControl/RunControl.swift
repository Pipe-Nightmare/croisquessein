import CroisquesseinKit
import SwiftUI

/// The same compact group appears in the window toolbar and in headless captures.
public struct RunControl: View {
    @Bindable private var model: RunControlModel
    private let ledger: LedgerState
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
            RunModePicker(model: model)
            RunBoundButton(model: model)

            if let schedule = model.pending {
                Text(Strings.reset(schedule.reset, key: "runControl.pending", compact: true))
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityLabel(Strings.reset(schedule.reset, key: "runControl.pending"))
                    .help(Strings.reset(schedule.reset, key: "runControl.pending"))
                // The selection the schedule keeps until it starts or is cancelled (S-141).
                if let scope = schedule.request.scope {
                    let line = RunScopeReviewModel.scopeLine(scope)
                    Text(verbatim: line)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                        .frame(maxWidth: 260, alignment: .leading)
                        .help(line)
                }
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

/// Manual, attended and unattended as one group, drawn without an AppKit backing view. The run
/// control and a selected run's review share it (S-141), so a review keeps the same three choices.
struct RunModePicker: View {
    @Bindable var model: RunControlModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(RunControlState.Mode.allCases, id: \.self) { mode in
                Button {
                    model.mode = mode
                } label: {
                    Text(RunControl.Strings.text("runControl.mode." + mode.rawValue))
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
        .accessibilityLabel(RunControl.Strings.text("runControl.mode"))
        .disabled(model.pending != nil || model.busy)
    }
}

/// The bound, a count of items or an end time, behind a button that opens its editor. The run
/// control and a selected run's review share it (S-141).
struct RunBoundButton: View {
    @Bindable var model: RunControlModel
    @State private var showsEditor = false

    var body: some View {
        Button {
            showsEditor.toggle()
        } label: {
            Label(RunControl.Strings.bound(model.bound), systemImage: "slider.horizontal.3")
        }
        .buttonStyle(RunControlButtonStyle())
        .accessibilityLabel(Text(RunControl.Strings.text("runControl.bound") + ": " + RunControl.Strings.bound(model.bound)))
        .popover(isPresented: $showsEditor) { editor }
        .disabled(model.pending != nil || model.active?.running == true || model.busy)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(RunControl.Strings.text("runControl.bound"), selection: $model.boundKind) {
                Text(RunControl.Strings.text("runControl.items")).tag(RunControlState.BoundKind.items)
                Text(RunControl.Strings.text("runControl.until")).tag(RunControlState.BoundKind.until)
            }
            .pickerStyle(.segmented)
            switch model.boundKind {
            case .items:
                TextField(RunControl.Strings.text("runControl.items"), value: $model.itemCount, format: .number)
            case .until:
                DatePicker(RunControl.Strings.text("runControl.until"), selection: $model.deadline)
            }
        }
        .padding(14)
        .frame(width: 250)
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
                    HStack(spacing: 6) {
                        Label(WorkspaceStrings.run(kind), systemImage: Self.symbol(kind))
                            .foregroundStyle(Self.role(kind))
                        // A scheduled selection shows what it keeps until it starts (S-141).
                        if let scope {
                            Text(verbatim: scope)
                                .foregroundStyle(Palette.textSecondary)
                                .lineLimit(1)
                                .frame(maxWidth: 260, alignment: .leading)
                        }
                    }
                }
                .buttonStyle(RunControlButtonStyle())
                .accessibilityLabel(Self.spoken(kind, scope: scope))
                .help(scope ?? "")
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

    /// The indicator's spoken name: "Scheduled 17 Dec, 11:30, Project: alpha, Lane: WORKSPACE. Open
    /// Sessions", or without a selection as before.
    static func spoken(_ kind: Kind, scope: String?, bundle: Bundle? = nil, locale: Locale = .current,
                       timeZone: TimeZone = .current) -> String {
        let status = WorkspaceStrings.run(kind, bundle: bundle, locale: locale, timeZone: timeZone)
        return WorkspaceStrings.openSessions([status, scope].compactMap { $0 }.joined(separator: ", "), bundle: bundle)
    }

    /// The scheduled selection, "Project: alpha, Lane: WORKSPACE", while a schedule keeps one. S-172:
    /// a started selection keeps naming its lane or project for as long as it runs.
    private var scope: String? { Self.keptScope(model) }

    /// The selection a schedule or a running run keeps, on one line, or nil for neither.
    @MainActor static func keptScope(_ model: RunControlModel, bundle: Bundle? = nil, boardBundle: Bundle? = nil) -> String? {
        let kept = model.pending?.request.scope ?? (model.active?.running == true ? model.active?.request?.scope : nil)
        return kept.map { RunScopeReviewModel.scopeLine($0, bundle: bundle, boardBundle: boardBundle) }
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

/// S-172: what a selected run's review can honestly promise, read from the window's own snapshot
/// rather than a service request. Only a review that matches the current queue read, whose setup
/// and accounts are known, and that holds at least one row with nothing missing, promises a start;
/// the run still checks every claim itself.
public struct RunScopeCheck: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        /// The first row can start now, on this account.
        case ready(Provider)
        /// Nothing the selection includes can start now.
        case nothing
        /// Every account refuses new work.
        case blocked
        /// The setup, usage or the chooser's account has not been read, or the queue was never read.
        case uncertain
        /// The queue changed since the review, its last read failed, or the window's refresh did.
        case stale
        /// S-193: the window's open selection is no longer the reviewed one: the open selection, or
        /// nil once no project is open. The review stays on screen and nothing starts from it.
        case moved(RunScope?)
    }

    /// An included row the order would take that a missing setting holds back.
    public struct Missing: Equatable, Sendable, Identifiable {
        public let id: String
        public let number: String
        public let blocker: StartBlocker
    }

    public let verdict: Verdict
    /// Rows the order would take with nothing missing.
    public let startable: Int
    /// Included rows that wait: held back by the order or the window, or missing a setting.
    public let waiting: Int
    /// The order's rows a missing setting holds, each with the first setting missing.
    public let missing: [Missing]
    /// Whether the setup and accounts were read and a row with nothing missing can take a worker.
    public var promisesStart: Bool {
        if case .ready = verdict { true } else { false }
    }

    public init(verdict: Verdict, startable: Int, waiting: Int, missing: [Missing] = []) {
        self.verdict = verdict
        self.startable = startable
        self.waiting = waiting
        self.missing = missing
    }

    /// Checks `review` against `snapshot`, the window's current read, and its refresh `status`.
    public static func check(_ review: RunReview, in snapshot: CroisquesseinSnapshot,
                             status: WorkspaceStatus? = nil) -> RunScopeCheck {
        let items = Dictionary(snapshot.queue.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let missing: [Missing] = review.candidates.compactMap { row in
            guard let item = items[row.id],
                  let first = StartBlocker.setup(for: item, in: snapshot.config.setup)?.first else { return nil }
            return Missing(id: row.id, number: row.number, blocker: first)
        }
        let held = Set(missing.map(\.id))
        let ready = review.candidates.filter { !held.contains($0.id) }
        let current = RunReview(queue: snapshot.queue, scope: review.scope, poolLimit: review.poolLimit,
                                unavailable: ProjectsView.unavailable(in: snapshot))
        let read = snapshot.queue.queueRead.status
        let verdict: Verdict
        if current != review || read == .stale || status?.failure != nil {
            verdict = .stale
        } else if ready.isEmpty {
            verdict = .nothing
        } else if read != .fresh {
            verdict = .uncertain
        } else {
            switch OverviewModel.capacity(snapshot, eligible: ready.map(\.id)) {
            case .verified(_, let account): verdict = .ready(account)
            case .blocked: verdict = .blocked
            case .unknown: verdict = .uncertain
            }
        }
        return RunScopeCheck(verdict: verdict, startable: ready.count, waiting: review.held.count + missing.count,
                             missing: missing)
    }

    /// S-193: checks `review` as `check(_:in:status:)` does, and against `current`, the selection
    /// the window has open now. A different selection, or none, outranks every other verdict: the
    /// confirmation no longer describes what the header's action would run.
    public static func check(_ review: RunReview, in snapshot: CroisquesseinSnapshot, status: WorkspaceStatus? = nil,
                             within current: RunScope?) -> RunScopeCheck {
        let checked = check(review, in: snapshot, status: status)
        guard current != review.scope else { return checked }
        return RunScopeCheck(verdict: .moved(current), startable: checked.startable, waiting: checked.waiting,
                             missing: checked.missing)
    }
}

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
    public let timeZone: TimeZone
    /// S-172: the review checked against the window's current read; nil where nothing was checked,
    /// which promises nothing it did not before.
    public let check: RunScopeCheck?
    let bundle: Bundle?
    let boardBundle: Bundle?
    let runBundle: Bundle?

    public init(
        review: RunReview, mode: RunMode, bound: RunBound, projects: [String] = [], check: RunScopeCheck? = nil,
        bundle: Bundle? = nil, boardBundle: Bundle? = nil, runBundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) {
        self.timeZone = timeZone
        self.check = check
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
        Self.target(review.scope, projects: projects, bundle: bundle, boardBundle: boardBundle)
    }

    /// A selection's parts, one a line, as `target` gives them.
    static func target(_ scope: RunScope, projects: [String] = [], bundle: Bundle? = nil, boardBundle: Bundle? = nil) -> [String] {
        func text(_ key: String) -> String { WorkspaceStrings.text(key, bundle: bundle) }
        func part(_ key: String, _ value: String) -> String {
            String(format: text("workspace.filter.value"), text(key), value)
        }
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

    /// A scheduled or reviewed selection on one line (S-141): "Project: alpha, Lane: WORKSPACE".
    public static func scopeLine(_ scope: RunScope, bundle: Bundle? = nil, boardBundle: Bundle? = nil) -> String {
        target(scope, bundle: bundle, boardBundle: boardBundle).joined(separator: ", ")
    }

    /// The menu's line under its unattended start (S-141): "Reviewed: Project: alpha, Lane:
    /// WORKSPACE · 3 items", or nil when the last run had no selection.
    public static func reviewedLine(
        _ request: RunRequest?, bundle: Bundle? = nil, boardBundle: Bundle? = nil, runBundle: Bundle? = nil
    ) -> String? {
        guard let request, let scope = request.scope else { return nil }
        return String(format: WorkspaceStrings.text("workspace.runReview.reviewed", bundle: bundle),
                      scopeLine(scope, bundle: bundle, boardBundle: boardBundle),
                      RunControl.Strings.bound(request.bound, bundle: runBundle ?? bundle))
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
    /// "Starts nothing after 17 Dec 2026 at 11:00, and stops when this selection has nothing left"
    /// for an end time (S-141).
    public var stopRule: String {
        switch bound {
        case .items: format("workspace.runReview.stop", RunControl.Strings.bound(bound, bundle: runBundle))
        case .until(let end):
            format("workspace.runReview.stopUntil",
                   end.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone)))
        }
    }

    /// "Mode: Unattended".
    public var modeLine: String {
        part("workspace.runReview.mode", RunControl.Strings.text("runControl.mode." + mode.rawValue, bundle: runBundle))
    }

    /// The search, state filter and sort only change what the list shows.
    public var note: String { text("workspace.runReview.note") }

    /// What happens to a question (S-141): attended asks here and waits; unattended defers the
    /// ruling to Decisions and carries on with other work.
    public var questions: String {
        text(mode == .attended ? "workspace.runReview.questions.attended" : "workspace.runReview.questions.unattended")
    }

    /// The run's other stopping conditions, which hold whatever the bound.
    public var stopsAlso: String { text("workspace.runReview.stopsAlso") }

    /// Said while Manual is chosen: nothing starts by itself.
    public var manualNote: String { text("workspace.runReview.manual") }

    /// Said while the bound would stop the run before its first item.
    public var invalidBound: String { RunControl.Strings.text("runControl.invalidBound", bundle: runBundle) }

    /// The heading over the resets a start can be scheduled at: "No reset the bound allows",
    /// "Start at 1 reset", "Start at one of 2 resets".
    public func resets(_ count: Int) -> String { format("workspace.runReview.resets", count) }

    /// One reset to schedule at: "When Codex resets, 17 Dec, 11:30".
    public func reset(_ reset: RunReset) -> String {
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.abbreviated).hour().minute()
        return format("workspace.runReview.reset", reset.provider.displayName, reset.at.formatted(style))
    }

    public var accessibilityLabel: String {
        format("workspace.runReview.accessibility", target.joined(separator: ", "))
    }

    // MARK: Exact scope (S-172)

    private func polish(_ key: String) -> String { PolishProjectsStrings.text(key, bundle: bundle) }

    private func polish(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: polish(key), locale: locale, arguments: arguments)
    }

    /// The part that bounds the run most closely, as the target names it: "Lane: WORKSPACE", or
    /// "Project: alpha" for a whole project.
    public var scopeName: String { target.last ?? "" }

    /// "1 can start", or "1 eligible" where the setup or accounts are not known or every account
    /// refuses, so a count is never called startable on less than the snapshot says.
    public var startableCount: String {
        guard let check else { return polish("projects.scope.eligible", review.candidates.count) }
        switch check.verdict {
        case .uncertain, .blocked: return polish("projects.scope.eligible", review.candidates.count)
        case .ready, .nothing, .stale, .moved: return polish("projects.scope.startable", check.startable)
        }
    }

    /// "1 waiting": rows the selection includes that wait, never those it leaves out.
    public var waitingCount: String { polish("projects.scope.waiting", check?.waiting ?? review.held.count) }

    /// "At most 3 items", or "Until 17 Dec 2026 at 11:00" for an end time.
    public var limitCount: String { Self.limit(bound, bundle: bundle, locale: locale, timeZone: timeZone) }

    /// A bound as the summary says it, "At most 1 item" (S-193: also before run setup opens).
    static func limit(_ bound: RunBound, bundle: Bundle? = nil, locale: Locale = .current,
                      timeZone: TimeZone = .current) -> String {
        func polish(_ key: String, _ arguments: any CVarArg...) -> String {
            String(format: PolishProjectsStrings.text(key, bundle: bundle), locale: locale, arguments: arguments)
        }
        switch bound {
        case .items(let count): return polish("projects.scope.limit", count)
        case .until(let end):
            return polish("projects.scope.until",
                          end.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone)))
        }
    }

    /// The selection's parts above the summary: every part but the one the summary names, so the
    /// lane is said once; all of them where nothing was checked.
    public var headingTarget: [String] { check == nil ? target : Array(target.dropLast()) }

    /// The confirmation's one line, in order: the lane or project, then what can start, what
    /// waits and the run's limit.
    public var summary: [String] { [scopeName, startableCount, waitingCount, limitCount] }

    /// What VoiceOver reads for the summary: "Lane: WORKSPACE: 1 can start, 1 waiting, at most 3 items".
    public var spokenSummary: String {
        polish("projects.scope.spoken", scopeName, [startableCount, waitingCount, limitCount].joined(separator: ", "))
    }

    /// Whether Start may be offered: only where the check promises one, or where nothing was checked.
    public var promisesStart: Bool { check?.promisesStart ?? true }

    /// Whether this review is out of date and has to be read again before anything starts: the
    /// queue changed, or (S-193) the open selection did.
    public var isStale: Bool {
        switch check?.verdict {
        case .stale, .moved: true
        default: false
        }
    }

    /// What the review can promise, said above the lists, and its role; nil where nothing was checked.
    public var verdict: (text: String, role: StatusRole)? {
        guard let check else { return nil }
        switch check.verdict {
        case .ready(let account):
            guard let first = review.candidates.first(where: { row in !check.missing.contains { $0.id == row.id } })
            else { return nil }
            return (polish("projects.scope.ready", first.number, account.displayName), .landed)
        case .nothing: return (text("workspace.runReview.none"), .attention)
        case .blocked: return (polish("projects.scope.blocked"), .attention)
        case .uncertain: return (polish("projects.scope.uncertain"), .attention)
        case .stale: return (polish("projects.scope.stale"), .attention)
        case .moved(let current):
            return (RecoveryStrings.moved(current, projects: projects, bundle: bundle, boardBundle: boardBundle), .attention)
        }
    }

    /// The order's rows the run would take now; those a missing setting holds move to waiting.
    public var startableCandidates: [Line] {
        let missing = Set(check?.missing.map(\.id) ?? [])
        return review.candidates.filter { !missing.contains($0.id) }.enumerated().map { index, row in
            Line(id: row.id, number: row.number, text: format("workspace.runReview.candidate", index + 1, row.number, row.title))
        }
    }

    /// Every included row that waits, each with its reasons: a missing setting first, as the item
    /// names it, then the rows the order or the window holds back.
    public var waiting: [Line] {
        let missing = (check?.missing ?? []).map { row in
            Line(id: row.id, number: row.number, text: format(
                "workspace.runReview.reason", row.number,
                PolishProjectsStrings.blocker(.setup(row.blocker), now: nil, bundle: bundle, locale: locale).reason))
        }
        return missing + held
    }

    /// The heading over the rows that wait, "Waiting in this selection".
    public var waitingTitle: String { polish("projects.scope.waiting.title") }

    /// The heading over the rows left out, "Left out of this run".
    public var excludedTitle: String { polish("projects.scope.excluded.title") }

    /// What VoiceOver reads for the folded exclusions: "4 items left out. Show reasons".
    public func excludedToggle(open: Bool) -> String {
        polish(open ? "projects.scope.excluded.hide" : "projects.scope.excluded.show", excludedCount)
    }

    /// The action that reads the same selection again after the queue changed.
    public var reviewAgain: String { polish("projects.scope.again") }
}

extension PolishProjectsStrings {
    /// S-172's keys: the run review's summary, its verdict, the folded exclusions and the list's
    /// warning that search and state do not narrow a run.
    public static let scopeKeys = [
        "projects.scope.eligible", "projects.scope.startable", "projects.scope.waiting", "projects.scope.limit",
        "projects.scope.until", "projects.scope.spoken", "projects.scope.ready", "projects.scope.blocked",
        "projects.scope.uncertain", "projects.scope.stale", "projects.scope.waiting.title",
        "projects.scope.excluded.title", "projects.scope.excluded.show", "projects.scope.excluded.hide",
        "projects.scope.again", "projects.scope.list", "projects.scope.list.spoken",
    ]

    /// Beside the filters while search or the state filter leave fewer rows listed than a run of
    /// the open selection covers: "Work lane takes from all 2 items, not only those listed".
    public static func listScope(_ work: String, covers count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("projects.scope.list", bundle: bundle), locale: locale, count, work)
    }

    /// What VoiceOver reads for that warning, with the selection named: "Lane: WORKSPACE. Work lane
    /// takes from all 2 items, not only those listed".
    public static func listScopeSpoken(_ scope: String, warning: String, bundle: Bundle? = nil) -> String {
        String(format: text("projects.scope.list.spoken", bundle: bundle), scope, warning)
    }
}

/// The review of a selected run: the selection, how much it includes and leaves out, the rows in
/// the order the run would take them, those held back and those left out with their reasons, the
/// worker limit and stopping rule, then Cancel beside Start. Start sends one request.
///
/// S-141: with a run control, the review keeps the manual, attended and unattended choices and the
/// bound, says what a question does and when else the run stops, and schedules the same request at
/// a reset. The schedule keeps the selection until it starts or is cancelled.
struct RunScopeReviewView: View {
    let model: RunScopeReviewModel
    /// Nil in a capture: the buttons are drawn and do nothing.
    var start: (() async -> Void)?
    var cancel: (() -> Void)?
    var canStart = true
    /// Why the last request was refused, shown beneath the buttons.
    var problem: String?
    /// The run control whose mode and bound the review sets and whose resets it offers; the
    /// window's, from the environment, unless given.
    var control: RunControlModel?
    /// Whether the resets start open, as a capture shows them.
    var resetsOpen = false
    /// S-172: reads the same selection again once the review is out of date; nil in a capture.
    var reviewAgain: (() async -> Void)?
    /// S-172: whether the rows left out start unfolded, as a capture shows them.
    var exclusionsOpen = false
    @State private var sending = false
    @State private var toggledResets: Bool?
    @State private var toggledExclusions: Bool?
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.runControlModel) private var environmentControl

    private var runControl: RunControlModel? { control ?? environmentControl }
    private var showsResets: Bool { toggledResets ?? resetsOpen }
    private var manual: Bool { runControl?.mode == .manual }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.title)
                .font(.system(size: TypeScale.body + 4, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(model.headingTarget, id: \.self) { line in
                    Text(verbatim: line)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                }
            }
            .typeStyle(.body)
            .accessibilityElement(children: .combine)
            if let runControl {
                HStack(spacing: 10) {
                    RunModePicker(model: runControl).fixedSize()
                    RunBoundButton(model: runControl).fixedSize()
                }
                .controlSize(.small)
            }
            if model.check != nil {
                checkedLists
            } else {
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
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(model.outside, systemImage: "lock.circle")
                Label(model.workers, systemImage: "person.2")
                Label(model.stopRule, systemImage: "stop.circle")
                Label(model.stopsAlso, systemImage: "exclamationmark.octagon")
                if !manual {
                    Label(model.modeLine, systemImage: "dial.medium")
                    Label(model.questions, systemImage: "questionmark.bubble")
                }
                Label(model.note, systemImage: "line.3.horizontal.decrease")
            }
            .typeStyle(.body)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            if manual {
                attention(model.manualNote)
            } else if runControl?.boundValid == false {
                attention(model.invalidBound)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(WorkspaceStrings.text("workspace.review.cancel")) { cancel?() }
                    .buttonStyle(RunControlButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button {
                    toggledResets = !showsResets
                } label: {
                    Label(RunControl.Strings.text("runControl.schedule"), systemImage: "calendar.badge.clock")
                }
                .buttonStyle(RunControlButtonStyle())
                .disabled(!canStart || model.isStale || (runControl == nil && !drawsForCapture))
                Button {
                    guard let start, !sending, model.promisesStart else { return }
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
                .disabled(!canStart || !model.promisesStart || sending || (start == nil && !drawsForCapture))
                .probedFrame("runReview.start")
            }
            if showsResets, canStart, !model.isStale {
                resetChoices
            }
            if let problem {
                attention(problem)
            }
        }
        .padding(18)
        .frame(width: 440, alignment: .topLeading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.accessibilityLabel)
    }

    // MARK: Exact scope (S-172)

    /// The checked review: the lane or project beside what can start, what waits and the limit,
    /// then what it can promise, the rows it would take, those that wait, and those left out
    /// folded under their count.
    @ViewBuilder private var checkedLists: some View {
        summary
        if let verdict = model.verdict {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(verdict.text, systemImage: verdict.role.symbol)
                    .fontWeight(.semibold)
                    .foregroundStyle(verdict.role.role)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if model.isStale {
                    Button {
                        guard let reviewAgain, !sending else { return }
                        sending = true
                        Task { @MainActor in
                            await reviewAgain()
                            sending = false
                        }
                    } label: {
                        Label(model.reviewAgain, systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(RunControlButtonStyle())
                    .fixedSize()
                    .disabled(sending || (reviewAgain == nil && !drawsForCapture))
                    .probedFrame("runReview.again")
                }
            }
            .typeStyle(.body)
            .accessibilityElement(children: .contain)
            .probedFrame("runReview.verdict")
        }
        if !model.startableCandidates.isEmpty {
            section("workspace.runReview.candidates") {
                ForEach(model.startableCandidates) { line in
                    Text(verbatim: line.text)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if !model.waiting.isEmpty {
            titledSection(model.waitingTitle) {
                ForEach(model.waiting) { line in
                    Label {
                        Text(verbatim: line.text).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: BoardStatus.waitingOnItem.symbol)
                    }
                    .foregroundStyle(Palette.textSecondary)
                }
            }
            .probedFrame("runReview.waiting")
        }
        if !model.excluded.isEmpty {
            exclusions
        }
    }

    /// The summary line, wrapping to two lines where one does not fit.
    private var summary: some View {
        let parts = model.summary
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { summaryParts(parts) }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) { summaryParts(Array(parts.prefix(2))) }
                HStack(spacing: 12) { summaryParts(Array(parts.dropFirst(2)), offset: 2) }
            }
            VStack(alignment: .leading, spacing: 4) { summaryParts(parts) }
        }
        .typeStyle(.body)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.spokenSummary)
        .probedFrame("runReview.summary")
    }

    private static let summarySymbols = ["scope", "checkmark.circle", BoardStatus.waitingOnItem.symbol, "number.circle"]

    @ViewBuilder private func summaryParts(_ parts: [String], offset: Int = 0) -> some View {
        ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
            Label(part, systemImage: Self.summarySymbols[min(index + offset, Self.summarySymbols.count - 1)])
                .fontWeight(index + offset == 0 ? .semibold : .regular)
                .foregroundStyle(index + offset == 0 ? Palette.textPrimary : Palette.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// The rows left out, folded under their count; unfolded, each with the part it differs in.
    private var exclusions: some View {
        let open = toggledExclusions ?? exclusionsOpen
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                toggledExclusions = !open
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 12)
                    Text(verbatim: model.excludedTitle)
                        .fontWeight(.semibold)
                    Text(verbatim: model.excludedCount)
                        .foregroundStyle(Palette.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.textPrimary)
            .accessibilityLabel(model.excludedToggle(open: open))
            .accessibilityValue(open ? Text(verbatim: "1") : Text(verbatim: "0"))
            .probedFrame("runReview.excluded")
            if open {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.excluded) { line in
                        Label {
                            Text(verbatim: line.text).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "minus.circle")
                        }
                        .foregroundStyle(Palette.textSecondary)
                    }
                }
                .padding(.leading, 18)
                .probedFrame("runReview.excluded.rows")
            }
        }
        .typeStyle(.body)
    }

    private func titledSection(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .typeStyle(.body)
    }

    /// The resets the same request can be scheduled at, each one button.
    private var resetChoices: some View {
        let resets = runControl?.reviewResets ?? []
        return VStack(alignment: .leading, spacing: 6) {
            Text(model.resets(resets.count))
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(resets) { reset in
                Button {
                    guard let runControl, !sending else { return }
                    sending = true
                    Task { @MainActor in
                        await runControl.scheduleReviewed(at: reset)
                        sending = false
                    }
                } label: {
                    Label(model.reset(reset), systemImage: "calendar.badge.clock")
                }
                .buttonStyle(RunControlButtonStyle())
                .disabled(sending || (runControl?.canStartReviewed != true && !drawsForCapture))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func attention(_ text: String) -> some View {
        Label(text, systemImage: StatusRole.attention.symbol)
            .typeStyle(.body)
            .foregroundStyle(StatusRole.attention.role)
            .fixedSize(horizontal: false, vertical: true)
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

    /// S-141's keys in the `Workspace` table: what a question does, the other stopping conditions,
    /// manual, the resets to schedule at and the menu's reviewed run.
    public static let scheduleKeys = [
        "workspace.runReview.questions.attended", "workspace.runReview.questions.unattended",
        "workspace.runReview.stopsAlso", "workspace.runReview.manual", "workspace.runReview.resets",
        "workspace.runReview.reset", "workspace.runReview.reviewed", "workspace.runReview.stopUntil",
    ]
}

extension RecoveryStrings {
    /// S-193's keys: how far each Work action reaches before run setup opens, and why a review of
    /// a selection the window no longer has open starts nothing.
    public static let reachKeys = ["recovery.reach.scope", "recovery.reach.item", "recovery.scope.moved", "recovery.scope.closed"]

    /// "Work lane reviews all 3 items in Lane: WORKSPACE": every row the selection holds, whatever
    /// the search and state filter list.
    public static func reachScope(_ work: String, count: Int, in name: String, bundle: Bundle? = nil,
                                  locale: Locale = .current) -> String {
        String(format: text("recovery.reach.scope", bundle: bundle), locale: locale, count, work, name)
    }

    /// "Work this item starts only S-140, then stops".
    public static func reachItem(_ number: String, bundle: Bundle? = nil) -> String {
        String(format: text("recovery.reach.item", bundle: bundle),
               WorkspaceStrings.text("workspace.inspector.work", bundle: bundle), number)
    }

    /// Why a review starts nothing once the open selection changed: "The open selection is now
    /// Project: alpha, not the one reviewed. Nothing was sent", or that no project is open.
    public static func moved(_ current: RunScope?, projects: [String] = [], bundle: Bundle? = nil,
                             boardBundle: Bundle? = nil) -> String {
        guard let current else { return text("recovery.scope.closed", bundle: bundle) }
        let line = RunScopeReviewModel.target(current, projects: projects, bundle: bundle, boardBundle: boardBundle)
            .joined(separator: ", ")
        return String(format: text("recovery.scope.moved", bundle: bundle), line)
    }
}

extension RunControlModel {
    /// S-193: starts the reviewed selection only while `current`, the selection the window has open,
    /// is still the reviewed one. Otherwise nothing is sent and the review stays, so the user can
    /// read why and review the open selection instead.
    public func startReviewed(within current: RunScope?) async {
        guard let review, review.scope == current else { return }
        await startReviewed()
    }
}

/// S-193: what each Work action reaches, above the run control before any review opens: the
/// header's action over its whole selection with the run's limit, then Work this item's one row.
struct WorkReachLines: View {
    let lines: [String]

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    Label {
                        Text(verbatim: line).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: index == 0 ? "scope" : "1.circle")
                    }
                    .foregroundStyle(index == 0 ? Palette.textPrimary : Palette.textSecondary)
                }
            }
            .typeStyle(.body)
            .frame(maxWidth: 420, alignment: .leading)
            .accessibilityElement(children: .combine)
            .probedFrame("runSetup.reach")
        }
    }
}
