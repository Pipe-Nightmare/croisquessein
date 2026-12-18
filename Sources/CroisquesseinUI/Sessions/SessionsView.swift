import CroisquesseinKit
import SwiftUI

/// The Sessions view (S-147): the workers of each run, newest run first, each worker one execution
/// followed through its interruptions, hand-offs and resumes. A row wears its account's hue, its
/// mark breathing while the session is live and working, with its tail, changes, resource wait and
/// local folder; a worker that replaced another keeps the earlier session apart, with its own
/// output, reason and checkpoint. A start booked for a reset is shown on its own, never as a worker.
/// Ended work says why and links to its result. With nothing on the page it says No active sessions
/// and offers history. Built from the snapshot alone, every elapsed time taken from its `now`.
///
/// A link from the Inbox opens the attempt it names: its worker when it is live, its stored result
/// when only the store holds it.
///
/// Stop cleanly calls the `sessionActions` the window passes in; without them it cannot be pressed,
/// except in a capture, which draws the window as it stands with an engine behind it
/// ([D-35](DECISIONS.md)). Open worktree goes through `worktreeOpener`, Finder by default.
public struct SessionsView: View {
    public let snapshot: CroisquesseinSnapshot
    @Environment(\.sessionActions) private var actions
    @Environment(\.worktreeOpener) private var opener
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.navigation) private var navigation
    @Environment(\.accountActions) private var accountActions
    @Environment(\.runControlModel) private var runControl
    @Environment(\.inboxActionHandler) private var act
    @Environment(\.sessionStopChoice) private var capturedChoice
    @State private var stopping: Set<String> = []
    /// The stop or pause pressed and awaiting confirmation (S-149).
    @State private var pending: SessionStops.Choice?
    /// A request action's refusal, said beside the request.
    @State private var requestProblem: String?

    public init(snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        let item = navigation?.view == Navigation.sessions ? navigation?.item : nil
        let reviews = GateReviewFocus(snapshot: snapshot, focus: item)
        let model = SessionRunsModel(snapshot: snapshot, focus: reviews.focusedRun == nil ? item : nil)
        let stops = SessionStops(snapshot: snapshot, sessions: model)
        let shown = pending ?? (drawsForCapture ? capturedChoice : nil)
        let request = SessionStops.request(in: snapshot, focus: item, opened: navigation?.request)
        let controls = StopControls(
            stops: stops, pending: shown, enabled: { enabled($0) }, choose: { choose($0) },
            confirm: { confirm($0) }, cancel: { pending = nil },
            request: request, requestProblem: requestProblem,
            canAct: act != nil || drawsForCapture, act: { perform($0, on: $1) })
        let content = SessionRunsList(model: model, projects: projects, navigation: navigation, reviews: reviews,
                                      controls: controls) { attempt in
            WorkerActions(
                canStop: actions != nil || drawsForCapture, stopping: stopping.contains(attempt.id),
                stop: {
                    // A row whose account this Mac does not know offers no stop rather than another's.
                    guard let provider = Provider(rawValue: attempt.row.provider.rawValue) else { return }
                    choose(.worker(execution: attempt.row.id, item: attempt.row.item, provider: provider))
                },
                open: { SessionsViewModel.openWorktree(attempt.row, with: opener) })
        }
        .padding(SessionsLayout.margin)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        Group {
            if drawsForCapture {
                content.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) { content }
                        .onAppear {
                            if let worker = model.focus?.worker { proxy.scrollTo(worker, anchor: .top) }
                            if let review = reviews.scrollTarget { proxy.scrollTo(review, anchor: .top) }
                        }
                        .onChange(of: reviews.scrollTarget) { _, review in
                            if let review { proxy.scrollTo(review, anchor: .top) }
                        }
                        .onChange(of: model.focus) { _, focus in
                            if let worker = focus?.worker { proxy.scrollTo(worker, anchor: .top) }
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }

    private var projects: [String] {
        Array(Set(snapshot.sessions.sessions.compactMap(\.repository))).sorted()
    }

    /// Whether `choice` can be sent from this window: a capture draws every control as live.
    private func enabled(_ choice: SessionStops.Choice) -> Bool {
        if drawsForCapture { return true }
        switch choice {
        case .worker(let execution, _, _): return actions != nil && !stopping.contains(execution)
        case .afterCurrent, .now: return runControl.map { !$0.busy } ?? false
        case .pause, .resume: return accountActions != nil
        }
    }

    /// A stop that ends work is confirmed first, its target and consequence on screen; a pause is
    /// sent at once, since it stops nothing.
    private func choose(_ choice: SessionStops.Choice) {
        guard enabled(choice) else { return }
        if choice.confirms {
            pending = choice
        } else {
            confirm(choice)
        }
    }

    /// Sends `choice` once: one worker by its execution, the run through its control, or every
    /// account's pause.
    private func confirm(_ choice: SessionStops.Choice) {
        pending = nil
        guard !drawsForCapture else { return }
        switch choice {
        case .worker(let execution, let item, let provider):
            guard let actions, !stopping.contains(execution) else { return }
            stopping.insert(execution)
            Task { @MainActor in
                await actions.stopCleanly(execution: execution, item: item, provider: provider)
                stopping.remove(execution)
            }
        case .afterCurrent(let run):
            guard let runControl else { return }
            Task { @MainActor in await runControl.stop(run: run, now: false) }
        case .now(let run):
            guard let runControl else { return }
            Task { @MainActor in await runControl.stop(run: run, now: true) }
        case .pause, .resume:
            guard let accountActions else { return }
            let pause = PauseAll(accounts: snapshot.accounts)
            Task { @MainActor in
                for provider in pause.providers { await accountActions.setPaused(choice == .pause, for: provider) }
            }
        }
    }

    /// Retry or drop the request that opened this attempt, through the Inbox's own handler.
    private func perform(_ action: InboxAction, on request: InboxItem) {
        guard let act, !drawsForCapture else { return }
        requestProblem = nil
        Task { @MainActor in
            do {
                if case .refused(let reason) = try await act(action, request.id) { requestProblem = reason }
            } catch {
                requestProblem = String(describing: error)
            }
        }
    }
}

/// The stop and pause controls Sessions draws (S-149), and the runaway or hand-off limit request a
/// link came from, with the window's handlers behind them.
struct StopControls {
    let stops: SessionStops
    /// The choice awaiting confirmation.
    let pending: SessionStops.Choice?
    let enabled: (SessionStops.Choice) -> Bool
    let choose: (SessionStops.Choice) -> Void
    let confirm: (SessionStops.Choice) -> Void
    let cancel: () -> Void
    let request: InboxItem?
    let requestProblem: String?
    let canAct: Bool
    let act: (InboxAction, InboxItem) -> Void
}

/// The title and running count, a booked start, what a link opened, then each run's workers, or
/// No active sessions with a way to history.
struct SessionRunsList: View {
    let model: SessionRunsModel
    let projects: [String]
    let navigation: Navigation?
    var reviews = GateReviewFocus()
    var controls: StopControls?
    let actions: (SessionRunsModel.Attempt) -> WorkerActions

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(SessionsStrings.string("sessions.title"))
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                Text(SessionRunsStrings.running(model.runningCount))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityIdentifier("sessions.running")
                Spacer(minLength: 0)
            }
            if let controls, !controls.stops.isEmpty { StopPanel(controls: controls) }
            if let scheduled = model.scheduled { ScheduledStart(scheduled: scheduled) }
            if let review = reviews.pending {
                PendingReview(review: review, focused: reviews.focusedRun == review.run).id(review.id)
            }
            if let run = reviews.focusedRun, !reviews.logged.isEmpty {
                LoggedMilestones(run: run, entries: reviews.logged).id(GateReviewFocus.loggedID(run))
            }
            if let controls, let request = controls.request { LinkedRequest(request: request, controls: controls) }
            switch model.focus {
            case .stored(let result): StoredAttempt(result: result, navigation: navigation)
            case .missing: FocusMissing(navigation: navigation)
            case .worker, .attempt, nil: EmptyView()
            }
            if model.runs.isEmpty, reviews.pending == nil {
                NoActiveSessions(navigation: navigation, scheduled: model.scheduled != nil)
            }
            ForEach(model.runs) { group in
                RunSection(group: group, focus: model.focus, projects: projects, navigation: navigation,
                           controls: controls, actions: actions)
            }
        }
    }
}

/// What Sessions shows of a run's reviews (S-148): the review the hosted run waits on, and, when a
/// link names a run, that run's unattended milestones, which were logged rather than waited on.
struct GateReviewFocus: Equatable {
    var pending: GateReview?
    var focusedRun: String?
    var logged: [InboxItem] = []

    init() {}

    init(snapshot: CroisquesseinSnapshot, focus: String?) {
        pending = snapshot.pendingReview
        let digests = snapshot.inbox.entries.filter { $0.kind == .gateDigest && $0.id != pending?.id }
        let runs = Set([pending?.run, snapshot.hostedRun?.run].compactMap { $0 } + digests.map(\.subject))
        focusedRun = focus.flatMap { runs.contains($0) ? $0 : nil }
        logged = focusedRun.map { run in digests.filter { $0.subject == run } } ?? []
    }

    static func loggedID(_ run: String) -> String { "logged:\(run)" }

    /// Where a link that named a run lands: its pending review, else its logged milestones.
    var scrollTarget: String? {
        guard let run = focusedRun else { return nil }
        if let pending, pending.run == run { return pending.id }
        return logged.isEmpty ? nil : Self.loggedID(run)
    }
}

/// The review an attended run waits on, the same one the Inbox opens: the plan and bound with any
/// owed rulings and human actions before item one, or a milestone's summary and acceptance links,
/// with the answers that apply. Answered through `gateReviewAnswering`, once.
private struct PendingReview: View {
    let review: GateReview
    let focused: Bool
    @Environment(\.gateReviewAnswering) private var answering
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        let answered = answering?.answered(review) ?? false
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(GateReviewStrings.text("workspace.runGate.title"))
                    .typeStyle(.body)
                    .fontWeight(.bold)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(SessionRunsStrings.run(review.run))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                Text(GateReviewStrings.number(review.number))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 0)
            }
            Label(GateReviewStrings.waiting(review), systemImage: "hourglass")
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.account5)
            Group {
                switch review.content {
                case .gate(let gate):
                    GateSheet(review: review, gate: gate, answered: answered) { answering?.answer(review, $0) }
                case .digest(let digest):
                    DigestSheet(review: review, digest: digest, answered: answered) { answering?.answer(review, $0) }
                }
            }
            .disabled(answering == nil && !drawsForCapture)
        }
        .padding(12)
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                    .strokeBorder(Palette.account5, lineWidth: 3)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessions.review")
    }
}

/// An unattended run's milestones, opened from their Inbox digests: what each said, and that the
/// run did not wait for an answer.
private struct LoggedMilestones: View {
    let run: String
    let entries: [InboxItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label(GateReviewStrings.text("workspace.runGate.logged"), systemImage: "flag.checkered")
                    .typeStyle(.body)
                    .fontWeight(.bold)
                    .foregroundStyle(Palette.textPrimary)
                Text(SessionRunsStrings.run(run))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 0)
            }
            ForEach(entries) { entry in
                Text(entry.reason)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
            }
            Text(GateReviewStrings.text("workspace.runGate.unattended"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface, padding: 16)
        .overlay {
            RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                .strokeBorder(Palette.account5, lineWidth: 3)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sessions.logged")
    }
}

/// A run's header, its state in a symbol and words and its worker count, then its workers.
private struct RunSection: View {
    let group: SessionRunsModel.RunGroup
    let focus: SessionRunsModel.Focus?
    let projects: [String]
    let navigation: Navigation?
    let controls: StopControls?
    let actions: (SessionRunsModel.Attempt) -> WorkerActions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(SessionRunsStrings.run(group.run))
                    .typeStyle(.body)
                    .fontWeight(.bold)
                    .foregroundStyle(Palette.textPrimary)
                if group.state != .outside {
                    Label(SessionRunsStrings.state(group.state), systemImage: symbol)
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(role)
                }
                Text(SessionRunsStrings.workers(group.workers.count))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ForEach(group.workers) { worker in
                WorkerCard(worker: worker, focus: focus, projects: projects, navigation: navigation,
                           controls: controls, actions: actions)
                    .id(worker.id)
            }
        }
    }

    private var symbol: String {
        switch group.state {
        case .running: StatusRole.running.symbol
        case .stopping: "stop.circle"
        case .ended, .outside: "flag.checkered"
        }
    }

    private var role: PaletteRole {
        switch group.state {
        case .running: StatusRole.running.role
        case .stopping: StatusRole.waiting.role
        case .ended, .outside: Palette.textSecondary
        }
    }
}

/// One worker: its current session (item, account, state and resource wait, elapsed time, tokens,
/// changes, project and local folder, then its live tail), how it ended with a link to its result,
/// and the sessions it replaced, each with its own output. Sized for the workspace's content
/// column, so the tail sits under the figures rather than beside them.
private struct WorkerCard: View {
    let worker: SessionRunsModel.Worker
    let focus: SessionRunsModel.Focus?
    let projects: [String]
    let navigation: Navigation?
    let controls: StopControls?
    let actions: (SessionRunsModel.Attempt) -> WorkerActions
    @Environment(\.motionPhase) private var phase

    private var row: SessionRowModel { worker.current.row }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            BreathingMark(role: row.hue, breath: Motion.breathe(phase, live: row.breathes))
            VStack(alignment: .leading, spacing: 10) {
                header
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    StateMark(mark: row.status.mark, text: row.status.mark.word)
                    StateMark(mark: row.lease.mark, text: row.lease.text())
                    if !worker.earlier.isEmpty {
                        Label(SessionRunsStrings.resumed(worker.resumedFrom), systemImage: "arrow.triangle.capsulepath")
                            .typeStyle(.body)
                            .foregroundStyle(Palette.textPrimary)
                    }
                    Spacer(minLength: 0)
                }
                if let controls, let choice = SessionStops.choice(for: worker), controls.pending == choice {
                    ConfirmStop(choice: choice, running: 0, controls: controls)
                }
                figures
                TailLines(label: SessionsStrings.string("sessions.label.output"), lines: row.tail)
                if worker.current.ended {
                    Ending(attempt: worker.current, item: worker.item, repository: worker.repository,
                           navigation: navigation)
                }
                if !worker.earlier.isEmpty {
                    Text(SessionRunsStrings.earlier(worker.earlier.count))
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textSecondary)
                    ForEach(worker.earlier) { attempt in
                        EarlierSession(attempt: attempt, item: worker.item, repository: worker.repository,
                                       focused: focus == .attempt(attempt.id, worker: worker.id),
                                       navigation: navigation)
                    }
                }
            }
        }
        .padding(16)
        .padding(.leading, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .leading) { Rectangle().fill(row.hue).frame(width: 6) }
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .overlay {
            if focus == .worker(worker.id) {
                RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                    .strokeBorder(Palette.account5, lineWidth: 3)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessions.worker.\(worker.item)")
    }

    private var header: some View {
        let controls = actions(worker.current)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: row.item)
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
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
            Spacer(minLength: 8)
            Button(action: controls.stop) {
                Label(SessionsStrings.string("sessions.action.stop"), systemImage: "stop.circle")
            }
            .buttonStyle(SessionLinkStyle())
            .disabled(!controls.canStop || !row.canStop || controls.stopping)
            .accessibilityLabel(Text(SessionsStrings.stopLabel(item: row.item, account: row.name)))
            .accessibilityHint(Text(SessionStops.choice(for: worker).map {
                SessionStopsStrings.consequence($0, running: 0)
            } ?? ""))
            Button(action: controls.open) {
                Label(SessionsStrings.string("sessions.action.open"), systemImage: "folder")
            }
            .buttonStyle(SessionLinkStyle())
            .disabled(row.worktree == nil)
        }
    }

    private var figures: some View {
        HStack(alignment: .top, spacing: 22) {
            figure(SessionsStrings.string("sessions.label.elapsed"), row.elapsedText())
            figure(SessionsStrings.string("sessions.label.tokens"), row.tokensText())
            figure(SessionsStrings.string("sessions.label.changes"),
                   [row.filesText(), row.linesText].compactMap { $0 }.joined(separator: "  "))
            if let repository = worker.repository {
                figure(SessionRunsStrings.text("workspace.sessions.project"), ProjectName.short(repository, among: projects))
            }
            if let folder = row.worktree {
                figure(SessionRunsStrings.text("workspace.sessions.folder"), folder.lastPathComponent)
            }
            Spacer(minLength: 0)
        }
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).typeStyle(.body).foregroundStyle(Palette.textSecondary)
            Text(verbatim: value)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What a worker's row on this Mac can do: Stop cleanly, while an engine (or a capture) is behind
/// the window, and Open worktree.
struct WorkerActions {
    let canStop: Bool
    /// True while this worker's stop is under way.
    let stopping: Bool
    let stop: () -> Void
    let open: () -> Void
}

/// A state as its symbol in its role, then its words: never colour alone.
private struct StateMark: View {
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

/// A session's own output, monospaced on `raised`, its lines clipped rather than wrapped.
private struct TailLines: View {
    let label: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            if lines.isEmpty {
                Text(SessionsStrings.string("sessions.tail.empty"))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.raised, padding: 10)
        .accessibilityElement(children: .combine)
    }
}

/// How a session ended, with Croisquessein's reason verbatim, and its result in Results.
private struct Ending: View {
    let attempt: SessionRunsModel.Attempt
    let item: String
    let repository: String?
    let navigation: Navigation?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label(SessionRunsStrings.exit(attempt.exit), systemImage: attempt.row.status.mark.symbol)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(attempt.row.status.mark.role)
                if let handedTo = attempt.handedTo {
                    Text(SessionRunsStrings.handedOff(handedTo))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textPrimary)
                }
                if let checkpoint = attempt.checkpoint {
                    Text(SessionRunsStrings.checkpoint(checkpoint))
                        .typeStyle(.detail)
                        .monospaced()
                        .foregroundStyle(Palette.textSecondary)
                }
                Spacer(minLength: 0)
                ResultLink(result: attempt.result, item: item, repository: repository, navigation: navigation)
            }
            if let reason = attempt.reason {
                Text(SessionRunsStrings.reason(reason))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// A session the worker replaced: its account, time, how it ended and its own last output.
private struct EarlierSession: View {
    let attempt: SessionRunsModel.Attempt
    let item: String
    let repository: String?
    let focused: Bool
    let navigation: Navigation?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Circle().fill(attempt.row.hue).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(verbatim: attempt.row.name)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                Text(attempt.row.elapsedText())
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                Text(attempt.row.tokensText())
                    .typeStyle(.body)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 0)
            }
            Ending(attempt: attempt, item: item, repository: repository, navigation: navigation)
            if !attempt.row.tail.isEmpty {
                TailLines(label: SessionRunsStrings.text("workspace.sessions.lastOutput"), lines: attempt.row.tail)
            }
        }
        .surface(.ground, padding: 12)
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                    .strokeBorder(Palette.account5, lineWidth: 3)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessions.earlier.\(attempt.id)")
    }
}

/// Open result: the stored attempt in Projects → Results, or that none is recorded yet.
private struct ResultLink: View {
    let result: String?
    let item: String
    let repository: String?
    let navigation: Navigation?

    var body: some View {
        if let result {
            Button {
                SessionRunsModel.openResult(result, project: repository, in: navigation)
            } label: {
                Label(SessionRunsStrings.text("workspace.sessions.result"), systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(SessionLinkStyle())
            .accessibilityLabel(Text(SessionRunsStrings.resultSpoken(item)))
        } else {
            Text(SessionRunsStrings.text("workspace.sessions.result.none"))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
        }
    }
}

/// Stop and pause (S-149): how a stopping or ended run stands, then each control with its target and
/// what it does, the run's stops apart from pausing new work. A stop that ends work is confirmed
/// here, or in its worker's card for one worker, before it is sent.
private struct StopPanel: View {
    let controls: StopControls

    private var stops: SessionStops { controls.stops }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(SessionStopsStrings.text("workspace.stops.title"))
                    .typeStyle(.body)
                    .fontWeight(.bold)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if stops.paused {
                    Label(SessionStopsStrings.text("workspace.stops.paused"), systemImage: "pause.circle.fill")
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(StatusRole.waiting.role)
                        .accessibilityIdentifier("sessions.stops.paused")
                }
                Spacer(minLength: 0)
            }
            if let run = stops.run, let request = run.request {
                Label(SessionStopsStrings.stopping(request), systemImage: "stop.circle")
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(StatusRole.waiting.role)
                    .accessibilityIdentifier("sessions.stops.stopping")
            }
            if let ended = stops.ended {
                Label(SessionStopsStrings.ended(ended), systemImage: "flag.checkered")
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sessions.stops.ended")
            }
            ForEach(stops.runChoices, id: \.self) { choice in
                row(choice, running: stops.run?.running ?? 0)
            }
            if let pause = stops.pauseChoice {
                row(pause, running: stops.running)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessions.stops")
    }

    @ViewBuilder private func row(_ choice: SessionStops.Choice, running: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Button { controls.choose(choice) } label: {
                    Label(SessionStopsStrings.label(choice), systemImage: StopPanel.symbol(choice))
                }
                .buttonStyle(SessionLinkStyle())
                .disabled(!controls.enabled(choice) || controls.pending == choice)
                .accessibilityLabel(Text(SessionStopsStrings.spoken(choice)))
                .accessibilityHint(Text(SessionStopsStrings.consequence(choice, running: running)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(SessionStopsStrings.target(choice))
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                    Text(SessionStopsStrings.consequence(choice, running: running))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            if controls.pending == choice {
                ConfirmStop(choice: choice, running: running, controls: controls)
            }
        }
    }

    static func symbol(_ choice: SessionStops.Choice) -> String {
        switch choice {
        case .worker, .afterCurrent: "stop.circle"
        case .now: "xmark.octagon"
        case .pause: "pause.circle"
        case .resume: "play.circle"
        }
    }
}

/// The confirmation a stop waits on: what it stops, what follows, then the stop itself beside Cancel.
private struct ConfirmStop: View {
    let choice: SessionStops.Choice
    let running: Int
    let controls: StopControls

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(SessionStopsStrings.confirmation(choice), systemImage: "exclamationmark.triangle")
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(SessionStopsStrings.consequence(choice, running: running))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { controls.confirm(choice) } label: {
                    Label(SessionStopsStrings.label(choice), systemImage: StopPanel.symbol(choice))
                }
                .buttonStyle(SessionLinkStyle())
                .disabled(!controls.enabled(choice))
                .accessibilityLabel(Text(SessionStopsStrings.spoken(choice)))
                Button(SessionStopsStrings.text("workspace.stops.cancel"), action: controls.cancel)
                    .buttonStyle(SessionLinkStyle())
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.raised, padding: 12)
        .overlay {
            RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                .strokeBorder(StatusRole.waiting.role, lineWidth: 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessions.stops.confirm")
    }
}

/// The runaway stop or hand-off limit request a link came from: its reason and last output beside
/// the attempt, and the retry or drop it allows.
private struct LinkedRequest: View {
    let request: InboxItem
    let controls: StopControls

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label(SessionStopsStrings.request(request.kind), systemImage: request.kind.symbol)
                    .typeStyle(.body)
                    .fontWeight(.bold)
                    .foregroundStyle(request.kind.role)
                Text(verbatim: request.subject)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 0)
            }
            Text(SessionRunsStrings.reason(request.reason))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let output = request.lastOutput {
                TailLines(label: SessionRunsStrings.text("workspace.sessions.lastOutput"),
                          lines: output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
            }
            let actions = SessionStops.actions(for: request)
            if !actions.isEmpty {
                HStack(spacing: 10) {
                    ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                        Button { controls.act(action, request) } label: {
                            Label(SessionStopsStrings.action(action),
                                  systemImage: action == .drop ? "trash" : "arrow.clockwise")
                        }
                        .buttonStyle(SessionLinkStyle())
                        .disabled(!controls.canAct)
                    }
                    Spacer(minLength: 0)
                }
                Text(SessionStopsStrings.text("workspace.stops.request.note"))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let problem = controls.requestProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .typeStyle(.body)
                    .foregroundStyle(StatusRole.failed.role)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .overlay {
            RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                .strokeBorder(Palette.account5, lineWidth: 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessions.request")
    }
}

/// A start booked for an account's reset: a calendar, when, the mode and bound, and that no worker
/// runs until then.
private struct ScheduledStart: View {
    let scheduled: SessionRunsModel.Scheduled

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: TypeScale.title, weight: .semibold))
                .foregroundStyle(StatusRole.waiting.role)
            VStack(alignment: .leading, spacing: 4) {
                Text(SessionRunsStrings.text("workspace.sessions.scheduled"))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                Text(SessionRunsStrings.scheduled(scheduled))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                Text(RunControl.Strings.text("runControl.mode." + scheduled.mode.rawValue) + " · "
                     + RunControl.Strings.bound(scheduled.bound))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                Text(SessionRunsStrings.text("workspace.sessions.scheduled.note"))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sessions.scheduled")
    }
}

/// An attempt the Inbox opened that only the store still holds: how it ended and its result.
private struct StoredAttempt: View {
    let result: ItemResult
    let navigation: Navigation?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label(SessionRunsStrings.text("workspace.sessions.stored"), systemImage: "stop.circle")
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(StatusRole.attention.role)
                Text(verbatim: result.item)
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 0)
                ResultLink(result: result.execution, item: result.item, repository: result.repository,
                           navigation: navigation)
            }
            Text(SessionRunsStrings.stored(result))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            Text(SessionRunsStrings.exit(result.exit))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            if let reason = result.reason {
                Text(SessionRunsStrings.reason(reason))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .overlay {
            RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                .strokeBorder(Palette.account5, lineWidth: 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessions.stored")
    }
}

/// A link named an attempt that is no longer anywhere: say so and offer history.
private struct FocusMissing: View {
    let navigation: Navigation?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Label(SessionRunsStrings.text("workspace.sessions.missing"), systemImage: "questionmark.circle")
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 0)
            HistoryButton(navigation: navigation)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
    }
}

/// No active sessions, and a way to what ran before.
private struct NoActiveSessions: View {
    let navigation: Navigation?
    let scheduled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(SessionRunsStrings.text("workspace.sessions.empty"))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            Text(SessionRunsStrings.text("workspace.sessions.empty.detail"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HistoryButton(navigation: navigation)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessions.empty")
    }
}

/// Open history: Activity, where earlier runs and their results are.
private struct HistoryButton: View {
    let navigation: Navigation?

    var body: some View {
        Button {
            SessionRunsModel.openHistory(in: navigation)
        } label: {
            Label(SessionRunsStrings.text("workspace.sessions.history"), systemImage: "clock.arrow.circlepath")
        }
        .buttonStyle(SessionLinkStyle())
        .accessibilityIdentifier("sessions.history")
    }
}

/// A capsule on `raised`, drawn by SwiftUI so a capture draws it too.
struct SessionLinkStyle: ButtonStyle {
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
            .frame(minHeight: 32)
            .background(Palette.raised, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}

private struct SessionActionsKey: EnvironmentKey {
    static let defaultValue: (any SessionActions)? = nil
}

private struct SessionStopChoiceKey: EnvironmentKey {
    static let defaultValue: SessionStops.Choice? = nil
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

    /// The stop a capture draws awaiting confirmation (S-149). Read only while drawing for capture.
    var sessionStopChoice: SessionStops.Choice? {
        get { self[SessionStopChoiceKey.self] }
        set { self[SessionStopChoiceKey.self] = newValue }
    }

    /// What Open worktree calls: Finder unless a test or the window passes another.
    public var worktreeOpener: any WorktreeOpener {
        get { self[WorktreeOpenerKey.self] }
        set { self[WorktreeOpenerKey.self] = newValue }
    }
}
