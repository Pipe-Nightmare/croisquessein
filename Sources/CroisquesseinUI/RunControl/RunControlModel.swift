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
    private var requestProblem: String?

    @ObservationIgnored private let client: ServiceClient?
    @ObservationIgnored private let clock: any CroisquesseinClock

    public convenience init(client: ServiceClient, clock: any CroisquesseinClock = SystemClock()) {
        self.init(client: client, clock: clock, state: .init())
    }

    init(capture state: RunControlState, now: Date?, run: HostedRunState? = nil) {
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
