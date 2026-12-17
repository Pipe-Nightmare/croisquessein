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
    private var requestProblem: String?

    @ObservationIgnored private let client: ServiceClient?
    @ObservationIgnored private let clock: any CroisquesseinClock

    public convenience init(client: ServiceClient, clock: any CroisquesseinClock = SystemClock()) {
        self.init(client: client, clock: clock, state: .init())
    }

    init(capture state: RunControlState, now: Date?, run: HostedRunState? = nil, review: RunReview? = nil) {
        let clock = now.map { ScenarioClock(now: $0) as any CroisquesseinClock } ?? SystemClock()
        client = nil
        self.clock = clock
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

    func observe(_ run: HostedRunState?) {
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

    public func startUnattended() async {
        guard canStart else { return }
        await send(.start(RunRequest(mode: .unattended, bound: bound)))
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

    /// Whether the reviewed selection may start now.
    public var canStartReviewed: Bool { review != nil && canStart }

    /// Starts the reviewed selection: the run keeps to it at every claim and stops when it is empty.
    public func startReviewed() async {
        guard let review, canStartReviewed else { return }
        await send(.start(RunRequest(mode: reviewMode, bound: bound, scope: review.scope)))
        if requestProblem == nil { self.review = nil }
    }

    public func cancel() async {
        guard let pending else { return }
        await send(.cancelSchedule(pending.id))
    }

    public func stop(now: Bool = false) async {
        guard let active, active.running, let run = active.run else { return }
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
