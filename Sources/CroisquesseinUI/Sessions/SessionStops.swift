import CroisquesseinKit
import Foundation

/// What Sessions can stop or pause (S-149), each named with its target and what it does before it
/// is pressed: one worker's clean stop, which leaves its peers and the run alone; the run's stop
/// after its current work, which admits nothing more; the run's stop now, which signals the work
/// under way; and pausing new work, which leaves every running worker alone. Built from the
/// snapshot and the Sessions model alone.
public struct SessionStops: Equatable, Sendable {
    /// One stop or pause, with its target.
    public enum Choice: Hashable, Sendable {
        /// Stop cleanly the one execution a worker row shows.
        case worker(execution: String, item: String, provider: Provider)
        /// Stop the run once its current work is done: nothing more is admitted.
        case afterCurrent(run: String)
        /// Stop the run now: its running workers are signalled to stop.
        case now(run: String)
        /// Pause new work on every account. Running workers carry on.
        case pause
        /// Resume new work on every account.
        case resume

        /// Whether it ends work under way, and so is confirmed before it is sent.
        public var confirms: Bool {
            switch self {
            case .worker, .afterCurrent, .now: true
            case .pause, .resume: false
            }
        }
    }

    /// The hosted run while it runs: what its stops act on.
    public struct Run: Equatable, Sendable {
        public let run: String
        /// Its workers running now.
        public let running: Int
        /// The stop already asked of it, if any.
        public let request: RunStopRequest?
    }

    /// How the hosted run ended: which stop was asked for, if any, and the run's final reason.
    public struct Ended: Equatable, Sendable {
        public let run: String
        public let request: RunStopRequest?
        public let reason: String
    }

    public let run: Run?
    public let ended: Ended?
    /// Every account's pause, as the menu's Pause all presses it.
    public let pause: PauseAll
    /// Every worker running now, in any run or outside one.
    public let running: Int

    public init(snapshot: CroisquesseinSnapshot, sessions: SessionRunsModel) {
        running = sessions.runningCount
        pause = PauseAll(accounts: snapshot.accounts)
        if let hosted = snapshot.hostedRun, let name = hosted.run, hosted.running {
            let group = sessions.runs.first { $0.run == name }
            run = Run(run: name, running: group?.runningCount ?? 0,
                      request: hosted.stopping ? hosted.stopRequest ?? .afterCurrent : nil)
            ended = nil
        } else if let hosted = snapshot.hostedRun, let name = hosted.run, let stop = hosted.stop {
            run = nil
            ended = Ended(run: name, request: hosted.stopRequest, reason: stop.reason)
        } else {
            run = nil
            ended = nil
        }
    }

    /// The run's stops on offer: after current until a stop is asked, now until now is asked.
    public var runChoices: [Choice] {
        guard let run else { return [] }
        switch run.request {
        case nil: return [.afterCurrent(run: run.run), .now(run: run.run)]
        case .afterCurrent: return [.now(run: run.run)]
        case .now: return []
        }
    }

    /// Pause new work, or resume it once every account is paused; nil with no account to act on.
    public var pauseChoice: Choice? {
        guard pause.isEnabled else { return nil }
        return pause.pauses ? .pause : .resume
    }

    /// Whether new work is paused on every account.
    public var paused: Bool { pause.isEnabled && !pause.pauses }

    /// A worker's clean stop, while its current session runs.
    public static func choice(for worker: SessionRunsModel.Worker) -> Choice? {
        let row = worker.current.row
        guard row.canStop, let provider = Provider(rawValue: row.provider.rawValue) else { return nil }
        return .worker(execution: row.id, item: row.item, provider: provider)
    }

    /// Whether there is nothing for the panel to show: no run to stop or that has ended, no worker
    /// running, and new work not paused.
    public var isEmpty: Bool { run == nil && ended == nil && running == 0 && !paused }

    // MARK: Requests opened from the Inbox

    /// The runaway stop or hand-off limit request a link into Sessions came from (S-149): the
    /// request whose attempt or item the focus names, preferring the one the Inbox last opened.
    public static func request(in snapshot: CroisquesseinSnapshot, focus key: String?, opened: String? = nil) -> InboxItem? {
        guard let key else { return nil }
        let linked = snapshot.inbox.entries.filter { entry in
            guard entry.kind == .runawayStop || entry.kind == .handoffLimit else { return false }
            return entry.attempt.map(Navigation.resultKey) == key || entry.subject == key
        }
        return linked.first { $0.id == opened } ?? linked.first
    }

    /// What such a request allows from Sessions: retry (requeue) and drop, where it offers them.
    public static func actions(for request: InboxItem) -> [InboxAction] {
        [.requeue, .drop].filter(request.offers)
    }
}

/// The words of Sessions' stops (S-149), in the `Workspace` table.
public enum SessionStopsStrings {
    public static let keys = [
        "workspace.stops.title", "workspace.stops.pause", "workspace.stops.resume", "workspace.stops.afterCurrent",
        "workspace.stops.now", "workspace.stops.worker", "workspace.stops.pause.consequence",
        "workspace.stops.resume.consequence", "workspace.stops.afterCurrent.consequence",
        "workspace.stops.now.consequence", "workspace.stops.worker.consequence", "workspace.stops.cancel",
        "workspace.stops.confirm.title", "workspace.stops.paused", "workspace.stops.stopping.afterCurrent",
        "workspace.stops.stopping.now", "workspace.stops.ended.afterCurrent", "workspace.stops.ended.now",
        "workspace.stops.ended", "workspace.stops.target.run", "workspace.stops.target.worker",
        "workspace.stops.target.accounts", "workspace.stops.request.runawayStop", "workspace.stops.request.handoffLimit",
        "workspace.stops.request.retry", "workspace.stops.request.drop", "workspace.stops.request.note",
    ]

    /// The keys that take a count.
    static let counted = [
        "workspace.stops.pause.consequence", "workspace.stops.afterCurrent.consequence", "workspace.stops.now.consequence",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    private static func format(_ key: String, bundle: Bundle?, locale: Locale, _ arguments: any CVarArg...) -> String {
        String(format: text(key, bundle: bundle), locale: locale, arguments: arguments)
    }

    /// The control's words: "Stop now", "Pause new work", "Stop this worker".
    public static func label(_ choice: SessionStops.Choice, bundle: Bundle? = nil) -> String {
        text(key(choice), bundle: bundle)
    }

    /// What the control acts on: "Run 20261218T090000Z", "alpha/S-42 on Codex", "Every account".
    public static func target(_ choice: SessionStops.Choice, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        switch choice {
        case .worker(_, let item, let provider):
            format("workspace.stops.target.worker", bundle: bundle, locale: locale, item, provider.displayName)
        case .afterCurrent(let run), .now(let run):
            format("workspace.stops.target.run", bundle: bundle, locale: locale, SessionRunsStrings.shownRun(run))
        case .pause, .resume:
            text("workspace.stops.target.accounts", bundle: bundle)
        }
    }

    /// What it does, said before it is pressed. `running` counts the workers it touches or spares:
    /// the run's own for its stops, every running worker for a pause.
    public static func consequence(
        _ choice: SessionStops.Choice, running: Int, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        switch choice {
        case .worker(_, let item, let provider):
            format("workspace.stops.worker.consequence", bundle: bundle, locale: locale, item, provider.displayName)
        case .afterCurrent, .now, .pause:
            format(key(choice) + ".consequence", bundle: bundle, locale: locale, running)
        case .resume:
            text("workspace.stops.resume.consequence", bundle: bundle)
        }
    }

    /// The control's spoken name: its words and its target, "Stop now, Run 20261218T090000Z".
    public static func spoken(_ choice: SessionStops.Choice, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        label(choice, bundle: bundle) + ", " + target(choice, bundle: bundle, locale: locale)
    }

    /// The confirmation's heading: "Stop now: Run 20261218T090000Z?"
    public static func confirmation(_ choice: SessionStops.Choice, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("workspace.stops.confirm.title", bundle: bundle, locale: locale,
               label(choice, bundle: bundle), target(choice, bundle: bundle, locale: locale))
    }

    /// Where a stopping run stands: "Stopping after current work" or "Stopping now".
    public static func stopping(_ request: RunStopRequest, bundle: Bundle? = nil) -> String {
        text(request == .now ? "workspace.stops.stopping.now" : "workspace.stops.stopping.afterCurrent", bundle: bundle)
    }

    /// How the run ended, with its final reason: "Stopped now: the maintainer stopped the run".
    public static func ended(_ ended: SessionStops.Ended, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        let key = switch ended.request {
        case .afterCurrent: "workspace.stops.ended.afterCurrent"
        case .now: "workspace.stops.ended.now"
        case nil: "workspace.stops.ended"
        }
        return format(key, bundle: bundle, locale: locale, ended.reason)
    }

    /// A linked request's heading: "Runaway stop" or "Hand-off limit".
    public static func request(_ kind: InboxItem.Kind, bundle: Bundle? = nil) -> String {
        text(kind == .handoffLimit ? "workspace.stops.request.handoffLimit" : "workspace.stops.request.runawayStop",
             bundle: bundle)
    }

    /// A request action's words: "Retry" for a requeue, "Drop" for a drop.
    public static func action(_ action: InboxAction, bundle: Bundle? = nil) -> String {
        text(action == .drop ? "workspace.stops.request.drop" : "workspace.stops.request.retry", bundle: bundle)
    }

    private static func key(_ choice: SessionStops.Choice) -> String {
        switch choice {
        case .worker: "workspace.stops.worker"
        case .afterCurrent: "workspace.stops.afterCurrent"
        case .now: "workspace.stops.now"
        case .pause: "workspace.stops.pause"
        case .resume: "workspace.stops.resume"
        }
    }
}
