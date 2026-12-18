import Foundation
import IOKit.pwr_mgt

public enum HostedRunAction: Codable, Equatable, Sendable {
    case start(RunRequest)
    case schedule(RunRequest, at: RunReset)
    case cancelSchedule(UUID)
    case stop(run: String, now: Bool)
}

/// Which stop the maintainer asked of a run (S-149): after its current work, admitting nothing
/// more, or now, signalling the work under way. A request for now overrides one for after current.
public enum RunStopRequest: String, Codable, Equatable, Sendable {
    case afterCurrent = "after current"
    case now
}

/// The agent's latest run and its durable reset schedule.
public struct HostedRunState: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public var item: String
        public var accounts: [Provider]
        public var step: String
        public var reason: String
    }

    public var run: String?
    public var request: RunRequest?
    public var pending: ScheduledRun?
    public var running = false
    public var stopping = false
    /// The stop the maintainer asked for (S-149), kept once the run has ended beside its `stop`, so
    /// Sessions can say how it ended and why. Nil when nobody stopped it.
    public var stopRequest: RunStopRequest?
    public var items: [Item] = []
    public var stop: RunStop?
    public var problem: String?
    /// The last selected run started or scheduled from its review (S-141), kept across relaunches.
    /// The menu bar's unattended start reuses its selection and bound rather than widening.
    public var reviewed: RunRequest?

    var control: RunControlState {
        guard let request = pending?.request ?? request else { return RunControlState() }
        let mode: RunControlState.Mode = request.mode == .attended ? .attended : .unattended
        switch request.bound {
        case .items(let count): return RunControlState(mode: mode, itemCount: count, pending: pending)
        case .until(let date): return RunControlState(mode: mode, boundKind: .until, deadline: date, pending: pending)
        }
    }
}

protocol HostedRunExecution: Sendable {
    func next() async throws -> RunStep
    @discardableResult func answer(_ answer: RunCheckpoint.Answer, at number: Int) async -> Bool
    func requestStop(now: Bool) async
    var digests: [Inbox.Digest] { get async }
}

/// The release closure belongs to a single run, so all exits balance the assertion.
typealias RunWakeAssertion = @Sendable () throws -> (@Sendable () -> Void)

enum SystemRunWakeAssertion {
    static func acquire() throws -> @Sendable () -> Void {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), "Croisquessein unattended run" as CFString, &id)
        guard result == kIOReturnSuccess else {
            throw RunHostError("could not prevent idle sleep (IOKit error \(result))")
        }
        let assertion = id
        return { IOPMAssertionRelease(assertion) }
    }
}

struct RunHostError: LocalizedError, Equatable {
    var reason: String

    init(_ reason: String) { self.reason = reason }

    var errorDescription: String? { reason }
}

/// Owns the run task and reset alarm independently of the XPC calls that request them.
actor RunHost {
    typealias MakeExecution = @Sendable (String, RunRequest) async throws -> any HostedRunExecution

    private let store: Store
    private let scheduler: RunScheduler
    private let clock: any CroisquesseinClock
    private let makeExecution: MakeExecution
    private let acquireAssertion: RunWakeAssertion
    private let onRunFinished: (@Sendable (String) async -> Void)?
    private var state = HostedRunState()
    private var execution: (any HostedRunExecution)?
    private var active: Task<Void, Never>?
    private var resetAlarm: Task<Void, Never>?
    private var immediateStop = false
    private var closing = false
    private var lastMutation: Task<String?, Never>?
    private var answers: [UUID: Task<String?, Never>] = [:]
    private var checkpoint: RunCheckpoint?
    private var checkpointWaiter: CheckedContinuation<RunCheckpoint.Answer?, Never>?
    private var checkpointAnswers: [UUID: Task<String?, Never>] = [:]
    private var digests: [Inbox.Digest] = []

    init(
        store: Store, clock: any CroisquesseinClock, acquireAssertion: @escaping RunWakeAssertion,
        onRunFinished: (@Sendable (String) async -> Void)? = nil,
        makeExecution: @escaping MakeExecution
    ) {
        self.store = store
        scheduler = RunScheduler(store: store, clock: clock)
        self.clock = clock
        self.acquireAssertion = acquireAssertion
        self.onRunFinished = onRunFinished
        self.makeExecution = makeExecution
    }

    func restore() async {
        _ = await serialize { host in
            do {
                if let pending = try await host.scheduler.pending() { await host.arm(pending) }
            } catch {
                await host.report(error.localizedDescription)
            }
            // A stored review that cannot be read costs only the menu's reuse, never the schedule.
            do {
                await host.recall(try await host.store.reviewedRun())
            } catch {
                await host.report("could not read the reviewed run: \(error.localizedDescription)")
            }
            return nil
        }.value
    }

    func read() async -> HostedRunState {
        var observed = state
        if let run = observed.run, let items = try? await store.runItems(run: run) {
            observed.items = items.map { .init(item: $0.item, accounts: $0.accounts, step: $0.step, reason: $0.reason) }
        }
        return observed
    }

    func openCheckpoint() -> RunCheckpoint? {
        checkpoint
    }

    /// The review this run waits on (S-148), as the Inbox and Sessions both show it.
    func openReview() -> GateReview? {
        GateReview.pending(in: state, checkpoint: checkpoint)
    }

    func unattendedDigests() async -> [Inbox.Digest] {
        if state.request?.mode == .unattended, let execution {
            return await execution.digests
        }
        return digests
    }

    func answerCheckpoint(
        run: String, number: Int, answer: RunCheckpoint.Answer, requestID: UUID
    ) async -> String? {
        if let previous = checkpointAnswers[requestID] { return await previous.value }
        let task = serialize { await $0.applyCheckpointAnswer(run: run, number: number, answer: answer) }
        checkpointAnswers[requestID] = task
        return await task.value
    }

    func perform(_ action: HostedRunAction, requestID: UUID) async -> String? {
        if let previous = answers[requestID] { return await previous.value }
        let task = serialize { await $0.apply(action) }
        answers[requestID] = task
        return await task.value
    }

    /// Await a scheduled start and its execution without requesting a stop.
    func waitForRun() async {
        await resetAlarm?.value
        await active?.value
    }

    /// Stop the work before the service closes the shared store. Leave a future schedule durable.
    func finish() async {
        closing = true
        _ = await lastMutation?.value
        resetAlarm?.cancel()
        if let active {
            await requestStop(now: true)
            await active.value
        }
    }

    private func serialize(
        _ action: @escaping @Sendable (RunHost) async -> String?
    ) -> Task<String?, Never> {
        let previous = lastMutation
        let task = Task { [weak self] in
            _ = await previous?.value
            guard let self else { return nil as String? }
            return await action(self)
        }
        lastMutation = task
        return task
    }

    private func apply(_ action: HostedRunAction) async -> String? {
        guard !closing else { return "the background service is stopping" }
        do {
            switch action {
            case .start(let request):
                try checkAvailable(for: request)
                _ = try await scheduler.start(request)
                await remember(request)
                launch(request)
            case .schedule(let request, let reset):
                try checkAvailable(for: request)
                let schedule = try await scheduler.schedule(request, at: reset)
                await remember(request)
                arm(schedule)
            case .cancelSchedule(let id):
                guard let pending = state.pending, pending.id == id else {
                    throw RunHostError("that reset schedule is no longer pending")
                }
                _ = try await scheduler.cancel(pending)
                state.pending = nil
                resetAlarm?.cancel()
            case .stop(let run, let now):
                guard state.running, state.run == run else { throw RunHostError("\(run) is no longer running") }
                await requestStop(now: now)
            }
            return nil
        } catch {
            if let refusal = error as? RunScheduler.Refusal {
                return switch refusal {
                case .invalidBound: "the bound must allow the run to start"
                case .resetPassed: "that reset has already passed"
                case .scheduleExists: "a reset schedule is already pending"
                case .invalidScope(let problem): problem
                }
            }
            return error.localizedDescription
        }
    }

    private func checkAvailable(for request: RunRequest) throws {
        if state.running, let run = state.run { throw RunHostError("\(run) is already running") }
        if state.pending != nil { throw RunHostError("a reset schedule is already pending") }
    }

    /// Keeps a selected request as the last reviewed run. Failing to store it loses only the menu's
    /// reuse, so the start or schedule it came with stands and the problem is shown.
    private func remember(_ request: RunRequest) async {
        guard request.scope != nil else { return }
        state.reviewed = request
        do {
            try await store.setReviewedRun(request)
        } catch {
            report("could not keep the reviewed run: \(error.localizedDescription)")
        }
    }

    private func recall(_ request: RunRequest?) {
        state.reviewed = request
    }

    private func applyCheckpointAnswer(run: String, number: Int, answer: RunCheckpoint.Answer) async -> String? {
        guard !closing else { return "the background service is stopping" }
        guard state.running, state.run == run else { return "\(run) is no longer running" }
        // An answer names the review it was read from (S-148): one from an earlier review, through
        // either the Inbox or Sessions, never releases the gate open now.
        guard let open = checkpoint,
              GateReview(run: run, number: number, content: open.content)
                .settles(GateReview(run: state.run ?? run, number: open.number, content: open.content)) else {
            return "checkpoint #\(number) for \(run) is already settled"
        }
        guard open.answers.contains(answer) else {
            return "\(answer.rawValue) is not a valid answer for checkpoint #\(number)"
        }
        checkpoint = nil
        let waiter = checkpointWaiter
        checkpointWaiter = nil
        waiter?.resume(returning: answer)
        return nil
    }

    private func arm(_ pending: ScheduledRun) {
        state.pending = pending
        resetAlarm?.cancel()
        resetAlarm = Task { [weak self, clock] in
            do { try await clock.sleep(until: pending.reset.at) } catch { return }
            await self?.resetReached(pending)
        }
    }

    private func resetReached(_ pending: ScheduledRun) async {
        _ = await serialize { await $0.fire(pending) }.value
    }

    private func fire(_ pending: ScheduledRun) async -> String? {
        guard !closing, state.pending?.id == pending.id else { return nil }
        do {
            let event = try await scheduler.waitForStart(pending)
            state.pending = nil
            if event?.kind == .started { launch(pending.request) }
            if event?.kind == .expired { report("the scheduled run's bound expired") }
            if event?.kind == .refused, let problem = pending.request.scope?.problem {
                report("the scheduled run's selection cannot run: \(problem)")
            }
        } catch {
            report(error.localizedDescription)
        }
        return nil
    }

    private func launch(_ request: RunRequest) {
        let run = "run-\(RunFolder.stamp(clock.now))-\(UUID().uuidString.lowercased())"
        let reviewed = state.reviewed
        state = HostedRunState(run: run, request: request, running: true)
        state.reviewed = reviewed
        checkpoint = nil
        digests = []
        immediateStop = false
        active = Task { await execute(run, request: request) }
    }

    private func requestStop(now: Bool) async {
        state.stopping = true
        immediateStop = immediateStop || now
        state.stopRequest = immediateStop ? .now : .afterCurrent
        await execution?.requestStop(now: immediateStop)
        if let waiter = checkpointWaiter {
            checkpoint = nil
            checkpointWaiter = nil
            waiter.resume(returning: nil)
        }
    }

    private func execute(_ run: String, request: RunRequest) async {
        defer {
            execution = nil
            active = nil
            checkpoint = nil
            if let waiter = checkpointWaiter {
                checkpointWaiter = nil
                waiter.resume(returning: nil)
            }
            state.running = false
            state.stopping = false
        }
        do {
            let next = try await makeExecution(run, request)
            execution = next
            if state.stopping { await next.requestStop(now: immediateStop) }
            let release = try acquireAssertion()
            defer { release() }
            while true {
                let step = try await next.next()
                if request.mode == .unattended {
                    digests = await next.digests
                }
                switch step {
                case .stopped(let stop):
                    state.stop = stop
                    await onRunFinished?(run)
                    return
                case .checkpoint(let open):
                    if state.stopping {
                        _ = await next.answer(.stop, at: open.number)
                        continue
                    }
                    checkpoint = open
                    let answer = await withCheckedContinuation {
                        (continuation: CheckedContinuation<RunCheckpoint.Answer?, Never>) in
                        checkpointWaiter = continuation
                    }
                    checkpointWaiter = nil
                    checkpoint = nil
                    _ = await next.answer(answer ?? .stop, at: open.number)
                case .took, .passed, .waited, .rechecked:
                    continue
                }
            }
        } catch {
            report(error.localizedDescription)
        }
    }

    private func report(_ problem: String) { state.problem = problem }
}

extension UnattendedRun: HostedRunExecution {}

/// Includes a session that finishes launching after a stop-now request. Each session uses
/// its usual grace period, capture and lease release.
actor RunSessionStops {
    private var active: [UUID: RunawaySupervision] = [:]
    private(set) var requested = false

    func begin(id: UUID, supervision: RunawaySupervision) {
        active[id] = supervision
        if requested { Task { await supervision.stop() } }
    }

    func end(id: UUID) { active[id] = nil }

    func stop() {
        guard !requested else { return }
        requested = true
        for supervision in active.values { Task { await supervision.stop() } }
    }
}
