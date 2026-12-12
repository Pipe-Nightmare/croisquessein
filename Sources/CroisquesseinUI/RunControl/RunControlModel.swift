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
    public private(set) var lastEvent: RunControlEvent?
    public private(set) var problem: String?
    public private(set) var ready = true
    public private(set) var busy = false

    @ObservationIgnored private let scheduler: RunScheduler?
    @ObservationIgnored private let clock: any CroisquesseinClock
    @ObservationIgnored private var waiter: Task<Void, Never>?

    public init(
        scheduler: RunScheduler, clock: any CroisquesseinClock = SystemClock(), state: RunControlState = .init()
    ) {
        self.scheduler = scheduler
        self.clock = clock
        mode = state.mode
        boundKind = state.boundKind
        itemCount = state.itemCount
        deadline = state.deadline ?? clock.now.addingTimeInterval(3600)
        pending = state.pending
    }

    /// S-45 stores the control's pending handoff in its own local database. The background
    /// engine's store and connection remain owned by the agent. S-87 takes over the handoff.
    public static func launch(defaults: UserDefaults = .standard) -> RunControlModel {
        do {
            let folder = Store.folder(defaults: defaults).appendingPathComponent("RunControl", isDirectory: true)
            let model = RunControlModel(scheduler: RunScheduler(store: try Store(folder: folder)))
            model.ready = false
            Task { await model.restore() }
            return model
        } catch {
            let model = RunControlModel(capture: .init(), now: nil)
            model.ready = false
            model.problem = error.localizedDescription
            return model
        }
    }

    init(capture state: RunControlState, now: Date?) {
        scheduler = nil
        clock = now.map { ScenarioClock(now: $0) as any CroisquesseinClock } ?? SystemClock()
        mode = state.mode
        boundKind = state.boundKind
        itemCount = state.itemCount
        deadline = state.deadline ?? clock.now.addingTimeInterval(3600)
        pending = state.pending
    }

    deinit { waiter?.cancel() }

    public var bound: RunBound {
        switch boundKind {
        case .items: .items(itemCount)
        case .until: .until(deadline)
        }
    }

    public var canStart: Bool { ready && !busy && pending == nil && bound.reached(taken: 0, at: clock.now) == nil }

    public func resets(in ledger: LedgerState) -> [RunReset] {
        RunReset.choices(in: ledger, at: clock.now)
    }

    /// Recovers the saved schedule even if the window stays closed after the app opens.
    public func restore() async {
        guard let scheduler else { return }
        do {
            pending = try await scheduler.pending()
            if let request = pending?.request {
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
            ready = true
            armSchedule()
        } catch {
            problem = error.localizedDescription
        }
    }

    public func startSelected() async {
        guard let mode = mode.runMode else { return }
        await start(mode)
    }

    public func startUnattended() async { await start(.unattended) }

    private func start(_ runMode: RunMode) async {
        guard let scheduler, canStart else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            lastEvent = try await scheduler.start(RunRequest(mode: runMode, bound: bound))
            mode = runMode == .attended ? .attended : .unattended
        } catch {
            problem = Self.message(for: error)
        }
    }

    public func schedule(at reset: RunReset) async {
        guard let scheduler, let runMode = mode.runMode, canStart else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            pending = try await scheduler.schedule(RunRequest(mode: runMode, bound: bound), at: reset)
            lastEvent = nil
            armSchedule()
        } catch {
            problem = Self.message(for: error)
        }
    }

    public func cancel() async {
        guard let scheduler, let pending, !busy else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            if let event = try await scheduler.cancel(pending) {
                lastEvent = event
                self.pending = nil
                waiter?.cancel()
            }
        } catch {
            problem = Self.message(for: error)
        }
    }

    private func armSchedule() {
        waiter?.cancel()
        guard let scheduler, let pending else { return }
        waiter = Task { [weak self] in
            do {
                let event = try await scheduler.waitForStart(pending)
                guard let self, self.pending?.id == pending.id else { return }
                self.pending = nil
                if let event { self.lastEvent = event }
            } catch is CancellationError {
                return
            } catch {
                self?.problem = Self.message(for: error)
            }
        }
    }

    private static func message(for error: any Error) -> String {
        switch error as? RunScheduler.Refusal {
        case .invalidBound: RunControl.Strings.text("runControl.invalidBound")
        case .resetPassed: RunControl.Strings.text("runControl.resetPassed")
        case .scheduleExists: RunControl.Strings.text("runControl.scheduleExists")
        case nil: error.localizedDescription
        }
    }
}
