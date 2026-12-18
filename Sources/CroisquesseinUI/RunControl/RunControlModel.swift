import CroisquesseinKit
import Foundation
import Observation

@MainActor @Observable
public final class RunControlModel {
    public var mode: RunControlState.Mode
    public var boundKind: RunControlState.BoundKind
    public var itemCount: Int
    public var deadline: Date
    public private(set) var pending: ScheduledRun?
    public private(set) var active: HostedRunState?
    public private(set) var ready: Bool
    public private(set) var busy = false
    /// The selected run under review (S-140), or nil. It holds no claim: cancelling it starts nothing.
    public private(set) var review: RunReview?
    /// The last selected run started or scheduled from its review (S-141), as the service keeps it.
    public private(set) var reviewed: RunRequest?
    /// The ledger the last snapshot carried: its next resets are where a reviewed run can be scheduled.
    public private(set) var ledger: LedgerState
    private var requestProblem: String?

    @ObservationIgnored private let client: ServiceClient?
    @ObservationIgnored private let clock: any CroisquesseinClock

    public convenience init(client: ServiceClient, clock: any CroisquesseinClock = SystemClock()) {
        self.init(client: client, clock: clock, state: .init())
    }

    init(
        capture state: RunControlState, now: Date?, run: HostedRunState? = nil, review: RunReview? = nil,
        ledger: LedgerState = LedgerState()
    ) {
        let clock = now.map { ScenarioClock(now: $0) as any CroisquesseinClock } ?? SystemClock()
        client = nil
        self.clock = clock
        self.ledger = ledger
        reviewed = run?.reviewed
        mode = state.mode
        boundKind = state.boundKind
        itemCount = state.itemCount
        deadline = state.deadline ?? clock.now.addingTimeInterval(3600)
        pending = state.pending
        active = run
        ready = true
        self.review = review
    }

    private init(client: ServiceClient, clock: any CroisquesseinClock, state: RunControlState) {
        self.client = client
        self.clock = clock
        mode = state.mode
        boundKind = state.boundKind
        itemCount = state.itemCount
        deadline = state.deadline ?? clock.now.addingTimeInterval(3600)
        pending = state.pending
        ledger = LedgerState()
        ready = false
    }

    public var bound: RunBound {
        switch boundKind {
        case .items: .items(itemCount)
        case .until: .until(deadline)
        }
    }

    public var canStart: Bool {
        ready && !busy && active?.running != true && pending == nil && bound.reached(taken: 0, at: clock.now) == nil
    }

    var canStartSelected: Bool { canStart && mode != .manual }

    public var problem: String? { requestProblem ?? active?.problem }

    public func resets(in ledger: LedgerState) -> [RunReset] {
        RunReset.choices(in: ledger, at: clock.now)
    }

    /// Takes the service's run state and, when given, the snapshot's ledger.
    func observe(_ run: HostedRunState?, ledger: LedgerState? = nil) {
        if let ledger { self.ledger = ledger }
        reviewed = run?.reviewed
        let newSchedule = run?.pending?.id != pending?.id ? run?.pending?.request : nil
        let newRun = run?.running == true && run?.run != active?.run ? run?.request : nil
        if let request = newSchedule ?? newRun {
            mode = request.mode == .attended ? .attended : .unattended
            switch request.bound {
            case .items(let count):
                boundKind = .items
                itemCount = count
            case .until(let date):
                boundKind = .until
                deadline = date
            }
        }
        ready = run != nil
        pending = run?.pending
        active = run
    }

    public func startSelected() async {
        guard canStartSelected else { return }
        let runMode: RunMode = mode == .attended ? .attended : .unattended
        await send(.start(RunRequest(mode: runMode, bound: bound)))
    }

    /// What the menu bar's unattended start sends (S-141): the last reviewed selection and its bound,
    /// so the menu never widens past what was reviewed; with nothing reviewed, the whole queue under
    /// the current bound, as before.
    public var unattendedRequest: RunRequest {
        RunRequest(mode: .unattended, bound: reviewed?.bound ?? bound, scope: reviewed?.scope)
    }

    /// Whether the menu's unattended start may send `unattendedRequest` now.
    public var canStartUnattended: Bool {
        ready && !busy && active?.running != true && pending == nil
            && unattendedRequest.bound.reached(taken: 0, at: clock.now) == nil
    }

    public func startUnattended() async {
        guard canStartUnattended else { return }
        await send(.start(unattendedRequest))
        if requestProblem == nil { mode = .unattended }
    }

    public func schedule(at reset: RunReset) async {
        guard canStartSelected else { return }
        let runMode: RunMode = mode == .attended ? .attended : .unattended
        await send(.schedule(RunRequest(mode: runMode, bound: bound), at: reset))
    }

    /// The mode a reviewed selection starts in: attended when chosen, otherwise unattended.
    public var reviewMode: RunMode { mode == .attended ? .attended : .unattended }

    /// Reviews a run of `scope` over `queue`, the rows the window shows, under the service's worker
    /// limit (S-140). `unavailable` names the rows the window shows running, parked or settled.
    public func review(_ scope: RunScope, in queue: QueueState, unavailable: [String: RunReview.Unavailable] = [:]) async {
        var settings = WorkerPoolSettings()
        if let client {
            do {
                settings = try await client.state().workerPoolSettings ?? settings
            } catch {
                requestProblem = String(describing: error)
                return
            }
        }
        requestProblem = nil
        review = RunReview(queue: queue, scope: scope, poolLimit: settings.limit, unavailable: unavailable)
    }

    /// Closes the review; nothing was claimed, so nothing is undone.
    public func dismissReview() { review = nil }

    /// Whether the chosen bound lets a run start now: a positive count, or an end still ahead.
    public var boundValid: Bool { bound.reached(taken: 0, at: clock.now) == nil }

    /// Whether the reviewed selection may start or be scheduled now. Manual starts nothing by itself.
    public var canStartReviewed: Bool { review != nil && mode != .manual && canStart }

    /// The resets a reviewed run can be scheduled at (S-141): each account's next reset still ahead,
    /// oldest first, at which the bound would still let the run start.
    public var reviewResets: [RunReset] {
        RunReset.choices(in: ledger, at: clock.now).filter { bound.reached(taken: 0, at: $0.at) == nil }
    }

    /// The request the review starts or schedules: its mode and bound with the reviewed selection.
    public var reviewRequest: RunRequest? {
        review.map { RunRequest(mode: reviewMode, bound: bound, scope: $0.scope) }
    }

    /// Starts the reviewed selection: the run keeps to it at every claim and stops when it is empty.
    public func startReviewed() async {
        guard let request = reviewRequest, canStartReviewed else { return }
        await send(.start(request))
        if requestProblem == nil { review = nil }
    }

    /// Schedules the reviewed selection to start at `reset` (S-141). The schedule keeps the mode,
    /// bound and selection until it is cancelled or starts; nothing is claimed before then.
    public func scheduleReviewed(at reset: RunReset) async {
        guard let request = reviewRequest, canStartReviewed else { return }
        await send(.schedule(request, at: reset))
        if requestProblem == nil { review = nil }
    }

    public func cancel() async {
        guard let pending else { return }
        await send(.cancelSchedule(pending.id))
    }

    public func stop(now: Bool = false) async {
        guard let active, active.running, let run = active.run else { return }
        await send(.stop(run: run, now: now))
    }

    /// Stops the run Sessions confirmed by name (S-149). The service refuses a name that is not its
    /// current run, so a confirmation read from a run that has since ended never stops the next.
    public func stop(run: String, now: Bool) async {
        await send(.stop(run: run, now: now))
    }

    private func send(_ action: HostedRunAction) async {
        guard let client, !busy else { return }
        busy = true
        requestProblem = nil
        defer { busy = false }
        do {
            observe(try await client.send(.runControl(action, requestID: UUID())).hostedRun)
        } catch {
            requestProblem = String(describing: error)
        }
    }
}
