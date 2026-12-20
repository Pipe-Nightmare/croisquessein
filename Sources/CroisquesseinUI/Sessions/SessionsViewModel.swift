import AppKit
import CroisquesseinKit
import CroisquesseinRemote
import Foundation

/// What the Sessions view asks of the engine. The window passes it in; a capture and a window with
/// no background service pass none, and Stop cleanly is drawn but cannot be pressed
/// ([D-35](DECISIONS.md)).
public protocol SessionActions: Sendable {
    /// Stops the item's live session cleanly: S-18's clean stop, through its account's adapter.
    func stopCleanly(item: String, provider: Provider) async
    /// Stops the one execution a Sessions row showed (S-149), named by its identity, so a request
    /// read from a replaced session never reaches its replacement. Without an identity to send, the
    /// item's session on that account.
    func stopCleanly(execution: String, item: String, provider: Provider) async
}

extension SessionActions {
    public func stopCleanly(execution: String, item: String, provider: Provider) async {
        await stopCleanly(item: item, provider: provider)
    }
}

/// The stop on the engine's own parts: the live session for an item and its account's adapter,
/// whose `stop` is S-18's `CleanStop` with that adapter's grace period and verification stop. An
/// item with no live session, or an account with no adapter, is left alone.
public struct SessionEngineActions: SessionActions {
    public let session: @Sendable (String) async -> AgentSession?
    public let adapter: @Sendable (Provider) -> (any AgentAdapter)?

    public init(
        session: @escaping @Sendable (String) async -> AgentSession?,
        adapter: @escaping @Sendable (Provider) -> (any AgentAdapter)?
    ) {
        self.session = session
        self.adapter = adapter
    }

    public func stopCleanly(item: String, provider: Provider) async {
        guard let session = await session(item), let adapter = adapter(provider) else { return }
        await adapter.stop(session)
    }
}

/// Reveals a session's worktree. Injected, so a test never opens Finder.
public protocol WorktreeOpener: Sendable {
    func open(_ folder: URL)
}

/// Selects the worktree folder in a Finder window.
public struct FinderWorktreeOpener: WorktreeOpener {
    public init() {}

    public func open(_ folder: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}

extension SessionsViewModel {
    /// The Sessions view on the Studio's Mac, composed from `SessionsState` alone: one row per
    /// session in the engine's order, newest first, with its tail and worktree.
    ///
    /// - Parameters:
    ///   - now: The snapshot's "now". Without one, the latest moment the sessions record stands in,
    ///     so a capture never reads the wall clock.
    ///   - tailLines: The most tail lines a row shows, at least 1.
    public init(sessions: SessionsState, now: Date? = nil, tailLines: Int = SessionsViewModel.defaultTailLines) {
        let lines = max(1, tailLines)
        // The same projection the Studio sends remote clients, plus what stays on this Mac.
        let rows = zip(sessions.sessions, RemoteSessionsState.rows(sessions.sessions, now: now)).map { session, row in
            SessionRowModel(row, tail: Array(session.tail.suffix(lines)),
                            worktree: session.worktree.map { URL(fileURLWithPath: $0, isDirectory: true) })
        }
        self.init(rows: rows, tailLines: lines, isRemote: false)
    }

    /// Stops `row`'s session through `actions`, once. A row that is not running, or a remote row,
    /// is left alone.
    public static func stop(_ row: SessionRowModel, with actions: any SessionActions) async {
        guard row.canStop, let provider = Provider(rawValue: row.provider.rawValue) else { return }
        await actions.stopCleanly(execution: row.id, item: row.item, provider: provider)
    }

    /// Reveals `row`'s worktree through `opener`. A row with no worktree recorded does nothing.
    public static func openWorktree(_ row: SessionRowModel, with opener: any WorktreeOpener) {
        guard let worktree = row.worktree else { return }
        opener.open(worktree)
    }
}

// MARK: Workers by run (S-147)

/// Sessions on the Studio's Mac as the workspace draws them (S-147): workers grouped by the run
/// they belong to, each worker one execution followed through its interruptions, hand-offs and
/// resumes, with a start booked for a reset kept apart from the workers, since nothing runs until
/// then. Built from the snapshot alone; output, folders and checkpoints stay on this Mac.
public struct SessionRunsModel: Equatable, Sendable {
    /// One session of an execution: the current one, or one it replaced.
    public struct Attempt: Identifiable, Equatable, Sendable {
        /// The display fields, tail and folder, as a Sessions row draws them.
        public let row: SessionRowModel
        /// How it ended, as `ExitClass.name`; nil while it runs.
        public let exit: String?
        /// Croisquessein's or the CLI's own reason, verbatim; nil when nothing more was said.
        public let reason: String?
        /// The commit it left, or for the current session of a resumed worker the one it resumed from.
        public let checkpoint: String?
        /// The account it was handed to when it ended in a hand-off.
        public let handedTo: RemoteSessionsState.Account?
        /// The stored attempt's execution, for its Results link; nil until the store holds it.
        public let result: String?

        public var id: String { row.id }

        /// Whether it has stopped: every status but running.
        public var ended: Bool { row.status != .running }
    }

    /// One worker: the execution's current session, the project and run it belongs to, and the
    /// sessions it replaced, newest first. The replacement's tail is its own.
    public struct Worker: Identifiable, Equatable, Sendable {
        public let current: Attempt
        public let repository: String?
        public let earlier: [Attempt]
        /// What the worker is doing now (S-182), apart from how its run stands.
        public var activity: Activity = .working
        /// What its waited-on lease guards (`ui-gate`, `build`); nil when unnamed or not waiting.
        public var waitKind: String?
        /// How long it has waited, from the lease command's own start to the snapshot's `now`; nil
        /// when either is unknown, so no wait is ever guessed.
        public var waited: TimeInterval?

        public var id: String { current.id }
        public var item: String { current.row.item }

        /// The checkpoint the current session resumed from, once an earlier session left one.
        public var resumedFrom: String? { earlier.isEmpty ? nil : current.checkpoint }

        /// Whether it is one of the active workers: running, or stopped and still listed.
        public var isRunning: Bool { current.row.status == .running }
    }

    /// What one worker is doing (S-182): working, held waiting for a lease such as UI access, or
    /// stopped. A run can be running while one of its workers waits and another has stopped.
    public enum Activity: String, Equatable, Sendable, CaseIterable {
        case working, waiting, stopped
    }

    /// Where a run stands, as its header says it.
    public enum RunState: String, Equatable, Sendable, CaseIterable {
        case running, stopping, ended
        /// The workers were started outside any recorded run.
        case outside
    }

    /// The workers of one run, newest first.
    public struct RunGroup: Identifiable, Equatable, Sendable {
        /// The run folder's name; nil for workers started outside a run.
        public let run: String?
        public let state: RunState
        public let workers: [Worker]

        public var id: String { run ?? "" }
        public var runningCount: Int { workers.count(where: \.isRunning) }
    }

    /// A start booked for an account's reset: shown apart, and never counted as a worker.
    public struct Scheduled: Equatable, Sendable {
        public let provider: Provider
        public let at: Date
        public let mode: RunMode
        public let bound: RunBound
    }

    /// What a link into Sessions opened (S-147): a live worker, one of the sessions it replaced, a
    /// stored attempt with no live row (after a relaunch), or an attempt no longer anywhere.
    public enum Focus: Equatable, Sendable {
        case worker(String)
        case attempt(String, worker: String)
        case stored(ItemResult)
        case missing(String)

        /// The worker the focus scrolls to, when it is live.
        public var worker: String? {
            switch self {
            case .worker(let id), .attempt(_, worker: let id): id
            case .stored, .missing: nil
            }
        }
    }

    public let runs: [RunGroup]
    public let scheduled: Scheduled?
    public let focus: Focus?

    /// - Parameters:
    ///   - focus: The window's selection in Sessions: `Navigation.resultKey` of an execution, as the
    ///     Inbox opens a stopped attempt, or a queue key. Nil for none.
    ///   - tailLines: The most tail lines each session shows, at least 1.
    public init(snapshot: CroisquesseinSnapshot, focus key: String? = nil,
                tailLines: Int = SessionsViewModel.defaultTailLines) {
        let lines = max(1, tailLines)
        let history = snapshot.results?.results ?? []
        let sessions = snapshot.sessions.active
        let rows = RemoteSessionsState.rows(sessions, now: snapshot.now)
        let workers = zip(sessions, rows).map { session, row in
            // An earlier session ran on its own account: its hand-off says where the item went
            // next, never which account it ran on.
            let earlierRows = RemoteSessionsState.rows(session.earlier.map { earlier in
                var ran = earlier
                ran.handoff = nil
                return ran
            }, now: snapshot.now)
            var worker = Worker(
                current: Self.attempt(session, row: row, tailLines: lines, history: history, parent: session),
                repository: session.repository,
                earlier: zip(session.earlier, earlierRows).map {
                    Self.attempt($0, row: $1, tailLines: lines, history: history, parent: session)
                })
            if session.status != .running {
                worker.activity = .stopped
            } else if session.lease.state == .waiting {
                worker.activity = .waiting
                worker.waitKind = session.lease.kind.flatMap { $0.isEmpty ? nil : $0 }
                if let since = session.lease.since, let now = snapshot.now, now >= since {
                    worker.waited = now.timeIntervalSince(since)
                }
            }
            return (session, worker)
        }
        var order: [String?] = []
        var grouped: [String: [Worker]] = [:]
        for (session, worker) in workers {
            if !order.contains(session.run) { order.append(session.run) }
            grouped[session.run ?? "", default: []].append(worker)
        }
        let hosted = snapshot.hostedRun
        runs = order.map { run in
            let members = grouped[run ?? ""] ?? []
            let state: RunState
            if run == nil {
                state = .outside
            } else if let hosted, hosted.run == run, hosted.running || hosted.stopping {
                state = hosted.stopping ? .stopping : .running
            } else {
                state = members.contains(where: \.isRunning) ? .running : .ended
            }
            return RunGroup(run: run, state: state, workers: members)
        }
        if let pending = snapshot.hostedRun?.pending ?? snapshot.runControl?.pending {
            scheduled = Scheduled(provider: pending.reset.provider, at: pending.reset.at,
                                  mode: pending.request.mode, bound: pending.request.bound)
        } else {
            scheduled = nil
        }
        focus = Self.focus(key, workers: workers.map(\.1), history: history)
        // The latest stored attempts, newest end first, for an idle page (S-182). S-195: the attempt
        // a recent row opened stays listed on return, after the store has recorded newer ones.
        let returned = Navigation.recentExecution(in: key)
        let latest = history.sorted { $0.endedAt > $1.endedAt }
        let listed = Array(latest.prefix(Self.recentLimit))
            + latest.dropFirst(Self.recentLimit).filter { $0.execution == returned }
        recent = listed.map { Recent($0, queue: snapshot.queue.items) }
        selectedRecent = returned.flatMap { execution in listed.contains { $0.execution == execution } ? execution : nil }
    }

    /// The most recent attempts an idle page lists.
    public static let recentLimit = 3

    /// The latest stored attempts, newest first, at most `recentLimit`, and the one a recent row
    /// opened: what an idle page offers instead of workers. Empty when nothing has been stored.
    public let recent: [Recent]

    /// The execution of the recent attempt whose result was opened from this page and returned to,
    /// or nil (S-195).
    public let selectedRecent: String?

    /// One stored attempt as the idle page names it (S-195): its project, number and title where
    /// they can be attributed to it, so two projects' items of one number and two attempts at one
    /// item read apart before Open result.
    public struct Recent: Identifiable, Equatable, Sendable {
        public let result: ItemResult
        /// The project's own number while the queue holds the item in the attempt's project, else
        /// the attempt's queue key.
        public let number: String
        /// The title the queue gives the item in the attempt's own project, or nil: unknown once the
        /// row has left, and never borrowed from another project's item of the same number or for
        /// an attempt recorded without a project.
        public let title: String?
        public var execution: String { result.execution }
        public var id: String { execution }
        /// The attempt's project as the store recorded it; nil when it recorded none, never guessed.
        public var project: String? { result.repository }

        public init(_ result: ItemResult, queue: [QueueItem]) {
            self.result = result
            let row = result.repository.flatMap { repository in
                queue.first { $0.id == result.item && $0.repository == repository }
            }
            number = row?.shownID ?? result.item
            title = row.flatMap { $0.title.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.title }
        }
    }

    /// Open result from a recent row (S-195): the row is selected first, so Back from Results
    /// returns to this same attempt on this page, then the attempt opens by its execution.
    @MainActor public static func openRecent(_ recent: Recent, in navigation: Navigation?) {
        guard let navigation else { return }
        if navigation.view == Navigation.sessions { navigation.item = Navigation.recentKey(recent.execution) }
        navigation.open(result: recent.execution, project: recent.project)
    }

    /// Every worker, run by run.
    public var workers: [Worker] { runs.flatMap(\.workers) }

    /// How many workers are running now.
    public var runningCount: Int { runs.reduce(0) { $0 + $1.runningCount } }

    /// Nothing on the page: no worker, running or ended, and no start booked. The view says so and
    /// offers history instead.
    public var isIdle: Bool { runs.isEmpty && scheduled == nil }

    /// Open result: the stored attempt `execution` in Projects → Results, in its project.
    @MainActor public static func openResult(_ execution: String, project: String?, in navigation: Navigation?) {
        navigation?.open(result: execution, project: project)
    }

    /// Open history: Activity, where earlier runs, their attempts and results are.
    @MainActor public static func openHistory(in navigation: Navigation?) {
        navigation?.show(Navigation.activity)
    }

    private static func attempt(
        _ session: LiveSession, row: RemoteSessionsState.Row, tailLines: Int, history: [ItemResult],
        parent: LiveSession
    ) -> Attempt {
        let folder = (session.worktree ?? parent.worktree).map { URL(fileURLWithPath: $0, isDirectory: true) }
        let handedTo = session.status == .running ? nil
            : session.handoff.flatMap { RemoteSessionsState.Account(rawValue: $0.to.rawValue) }
        return Attempt(
            row: SessionRowModel(row, tail: Array(session.tail.suffix(tailLines)), worktree: folder),
            exit: session.exit, reason: session.reason, checkpoint: session.checkpoint,
            handedTo: handedTo == row.provider ? nil : handedTo,
            result: stored(session, repository: session.repository ?? parent.repository,
                           run: session.run ?? parent.run, in: history)?.execution)
    }

    /// The stored attempt a session is: the same item, project and run, launched in the same second.
    /// Nil while the store has not recorded it, which the view says rather than guessing.
    static func stored(_ session: LiveSession, repository: String?, run: String?, in history: [ItemResult]) -> ItemResult? {
        guard let started = session.startedAt else { return nil }
        return history.last { result in
            result.item == session.item && (repository == nil || result.repository == nil || result.repository == repository)
                && (run == nil || result.run == run) && abs(result.startedAt.timeIntervalSince(started)) < 1
        }
    }

    private static func focus(_ key: String?, workers: [Worker], history: [ItemResult]) -> Focus? {
        guard let key else { return nil }
        // S-195: a recent row returned to is shown in the list; one no longer stored is said to be gone.
        if let recent = Navigation.recentExecution(in: key) {
            return history.contains { $0.execution == recent } ? nil : .missing(recent)
        }
        guard let execution = Navigation.execution(in: key) else {
            // A queue key: the newest worker on that item.
            return workers.first { $0.item == key }.map { .worker($0.id) }
        }
        for worker in workers {
            if worker.current.id == execution || worker.current.result == execution { return .worker(worker.id) }
            if let attempt = worker.earlier.first(where: { $0.id == execution || $0.result == execution }) {
                return .attempt(attempt.id, worker: worker.id)
            }
        }
        if let result = history.first(where: { $0.execution == execution }) { return .stored(result) }
        return .missing(execution)
    }
}

/// The words of the workspace's Sessions (S-147), in the `Workspace` table.
public enum SessionRunsStrings {
    public static let keys = [
        "workspace.sessions.running", "workspace.sessions.workers", "workspace.sessions.earlier",
        "workspace.sessions.empty", "workspace.sessions.empty.detail", "workspace.sessions.history",
        "workspace.sessions.run", "workspace.sessions.run.outside", "workspace.sessions.run.running",
        "workspace.sessions.run.stopping", "workspace.sessions.run.ended", "workspace.sessions.scheduled",
        "workspace.sessions.scheduled.at", "workspace.sessions.scheduled.note", "workspace.sessions.project",
        "workspace.sessions.folder", "workspace.sessions.exit.limit reached", "workspace.sessions.exit.killed",
        "workspace.sessions.exit.crashed", "workspace.sessions.exit.failed", "workspace.sessions.exit.completed",
        "workspace.sessions.exit.unknown", "workspace.sessions.reason", "workspace.sessions.handedOff",
        "workspace.sessions.resumed", "workspace.sessions.resumed.none", "workspace.sessions.checkpoint",
        "workspace.sessions.lastOutput", "workspace.sessions.result", "workspace.sessions.result.spoken",
        "workspace.sessions.result.none", "workspace.sessions.stored", "workspace.sessions.stored.detail",
        "workspace.sessions.missing", "workspace.sessions.attempt",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    private static func format(_ key: String, bundle: Bundle?, locale: Locale, _ arguments: any CVarArg...) -> String {
        String(format: text(key, bundle: bundle), locale: locale, arguments: arguments)
    }

    /// "None running", "1 running", "2 running".
    public static func running(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.sessions.running", bundle: bundle, locale: locale, count)
    }

    /// "No workers", "1 worker", "2 workers".
    public static func workers(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.sessions.workers", bundle: bundle, locale: locale, count)
    }

    /// "No earlier sessions", "1 earlier session", "2 earlier sessions".
    public static func earlier(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.sessions.earlier", bundle: bundle, locale: locale, count)
    }

    /// "Run 20261218T090000Z", or "Started outside a run". A run folder's name is `run-`, its
    /// start stamp and an identity; the heading shows the stamp.
    public static func run(_ run: String?, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let run else { return text("workspace.sessions.run.outside", bundle: bundle) }
        return format("workspace.sessions.run", bundle: bundle, locale: locale, shownRun(run))
    }

    /// `run-20261218T090000Z-3f…` as `20261218T090000Z`; any other name as it is.
    public static func shownRun(_ run: String) -> String {
        guard run.hasPrefix("run-") else { return run }
        let rest = run.dropFirst(4)
        return String(rest.split(separator: "-", maxSplits: 1).first ?? rest)
    }

    /// The run's state in words: running, stopping after current work, or ended.
    public static func state(_ state: SessionRunsModel.RunState, bundle: Bundle? = nil) -> String {
        state == .outside ? "" : text("workspace.sessions.run." + state.rawValue, bundle: bundle)
    }

    /// "Starts at Codex's reset, 18 Dec at 06:00".
    public static func scheduled(_ scheduled: SessionRunsModel.Scheduled, bundle: Bundle? = nil,
                                 locale: Locale = .current) -> String {
        format("workspace.sessions.scheduled.at", bundle: bundle, locale: locale, scheduled.provider.displayName,
               scheduled.at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
    }

    /// How the session ended, in words: "Reached its account's limit", "Stopped by Croisquessein".
    public static func exit(_ exit: String?, bundle: Bundle? = nil) -> String {
        let known = ["limit reached", "killed", "crashed", "failed", "completed"]
        return text("workspace.sessions.exit." + (exit.flatMap { known.contains($0) ? $0 : nil } ?? "unknown"),
                    bundle: bundle)
    }

    /// "Why: token rule: 2,000,000 tokens in 20 minutes", the engine's words kept verbatim.
    public static func reason(_ reason: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.sessions.reason", bundle: bundle, locale: locale, reason)
    }

    /// "Handed off to Claude Code".
    public static func handedOff(_ account: RemoteSessionsState.Account, bundle: Bundle? = nil,
                                 locale: Locale = .current) -> String {
        format("workspace.sessions.handedOff", bundle: bundle, locale: locale, account.displayName)
    }

    /// "Resumed from checkpoint 4f2a9c1", or that none was recorded.
    public static func resumed(_ checkpoint: String?, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let checkpoint else { return text("workspace.sessions.resumed.none", bundle: bundle) }
        return format("workspace.sessions.resumed", bundle: bundle, locale: locale, short(checkpoint))
    }

    /// "Checkpoint 4f2a9c1".
    public static func checkpoint(_ checkpoint: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.sessions.checkpoint", bundle: bundle, locale: locale, short(checkpoint))
    }

    /// "Open the result of S-41 in Results", for VoiceOver.
    public static func resultSpoken(_ item: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.sessions.result.spoken", bundle: bundle, locale: locale, item)
    }

    /// "Attempt 2 · ended 18 Dec at 09:40": a stored attempt's place.
    public static func stored(_ result: ItemResult, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.sessions.stored.detail", bundle: bundle, locale: locale, result.attempt,
               result.endedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
    }

    /// A commit as the views show it: its first seven characters.
    public static func short(_ commit: String) -> String { String(commit.prefix(7)) }
}

extension RecoveryStrings {
    /// S-195's keys in the `Recovery` table: how an idle page names each recent attempt.
    public static let recentKeys = [
        "recovery.recent.project.unknown", "recovery.recent.title.unknown", "recovery.recent.open.spoken",
    ]

    /// The attempt's project as recorded, or "Project not recorded".
    public static func recentProject(_ recent: SessionRunsModel.Recent, bundle: Bundle? = nil) -> String {
        recent.project ?? text("recovery.recent.project.unknown", bundle: bundle)
    }

    /// The item's title from its own project's queue row, or "Title unavailable".
    public static func recentTitle(_ recent: SessionRunsModel.Recent, bundle: Bundle? = nil) -> String {
        recent.title ?? text("recovery.recent.title.unknown", bundle: bundle)
    }

    /// "Open the result of attempt 2 at S-50, Ledger export, in example/beta", for VoiceOver on a
    /// recent row's Open result: every part that tells it from the other rows.
    public static func recentOpenSpoken(_ recent: SessionRunsModel.Recent, bundle: Bundle? = nil,
                                        locale: Locale = .current) -> String {
        String(format: text("recovery.recent.open.spoken", bundle: bundle), locale: locale, recent.result.attempt,
               recent.number, recentTitle(recent, bundle: bundle), recentProject(recent, bundle: bundle))
    }
}

/// The words of S-182's worker states, idle page and earlier output, in the lane's
/// `PolishFollowup` table.
public enum SessionStateStrings {
    public static let keys = [
        "followup.sessions.working", "followup.sessions.waiting.ui", "followup.sessions.waiting.build",
        "followup.sessions.waiting.other", "followup.sessions.waiting.unnamed", "followup.sessions.waited",
        "followup.sessions.waited.short", "followup.sessions.stopped", "followup.sessions.parked",
        "followup.sessions.finished", "followup.sessions.earlier.show", "followup.sessions.earlier.hide",
        "followup.sessions.earlier.spoken", "followup.sessions.idle.recent", "followup.sessions.idle.none",
        "followup.sessions.recent",
    ]
    /// The keys whose text is a plural selector.
    static let counted = ["followup.sessions.earlier.show", "followup.sessions.recent"]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        PolishFollowupStrings.text(key, bundle: bundle)
    }

    private static func format(_ key: String, bundle: Bundle?, locale: Locale, _ arguments: any CVarArg...) -> String {
        String(format: text(key, bundle: bundle), locale: locale, arguments: arguments)
    }

    /// What the worker is doing, in words: "Working", "Waiting for UI access", "Stopped and parked".
    public static func activity(_ worker: SessionRunsModel.Worker, bundle: Bundle? = nil,
                                locale: Locale = .current) -> String {
        switch worker.activity {
        case .working: return text("followup.sessions.working", bundle: bundle)
        case .waiting:
            switch worker.waitKind {
            case "ui-gate": return text("followup.sessions.waiting.ui", bundle: bundle)
            case "build": return text("followup.sessions.waiting.build", bundle: bundle)
            case let kind?: return format("followup.sessions.waiting.other", bundle: bundle, locale: locale, kind)
            case nil: return text("followup.sessions.waiting.unnamed", bundle: bundle)
            }
        case .stopped:
            switch worker.current.row.status {
            case .parked: return text("followup.sessions.parked", bundle: bundle)
            case .finished: return text("followup.sessions.finished", bundle: bundle)
            case .running, .stopped: return text("followup.sessions.stopped", bundle: bundle)
            }
        }
    }

    /// The worker's headline: its activity, and how long it has waited when the start is known:
    /// "Waiting for UI access, 4 minutes so far".
    public static func headline(_ worker: SessionRunsModel.Worker, bundle: Bundle? = nil,
                                locale: Locale = .current) -> String {
        let words = activity(worker, bundle: bundle, locale: locale)
        guard worker.activity == .waiting, let waited = worker.waited else { return words }
        guard waited >= 60 else { return format("followup.sessions.waited.short", bundle: bundle, locale: locale, words) }
        return format("followup.sessions.waited", bundle: bundle, locale: locale, words,
                      BoardStrings.duration(waited, locale: locale))
    }

    /// "Show 3 lines" of an earlier session's output.
    public static func showEarlier(_ lines: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("followup.sessions.earlier.show", bundle: bundle, locale: locale, lines)
    }

    /// "The earlier session of beta/S-50 on Claude Code", for VoiceOver on its output toggle.
    public static func earlierSpoken(item: String, account: String, bundle: Bundle? = nil,
                                     locale: Locale = .current) -> String {
        format("followup.sessions.earlier.spoken", bundle: bundle, locale: locale, item, account)
    }

    /// The idle page's detail: with stored attempts to offer, or the honest fallback.
    public static func idle(hasHistory: Bool, bundle: Bundle? = nil) -> String {
        text(hasHistory ? "followup.sessions.idle.recent" : "followup.sessions.idle.none", bundle: bundle)
    }

    /// "Latest 3 attempts" over the idle page's list.
    public static func recent(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("followup.sessions.recent", bundle: bundle, locale: locale, count)
    }
}
