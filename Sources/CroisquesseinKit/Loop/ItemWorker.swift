import CroisquesseinRemote
import Foundation

/// What `ItemWorker` did with one dispatched item: where it ran, its sessions, and the step taken.
public struct WorkedItem: Equatable, Sendable {
    /// Each account it ran on, in order: the dispatch's, then each hand-off's.
    public var accounts: [Provider]
    /// Each session, as captured on exit under runaway detection, each once.
    public var sessions: [SessionRecord]
    /// Each hand-off the resume policy made (S-50), as its decision reads.
    public var resumes: [String]
    /// Each step taken on its outcome, its dependents' included (S-41), the resume policy's wait or
    /// park, or the runaway rule's park, as each reads.
    public var outcomes: [String]
    /// The step taken on its outcome (S-41), the resume policy's `wait` or `park` (S-50), or `park`
    /// when a runaway rule stopped a session (S-23, S-24).
    public var step: String
    public var reason: String
    /// The park, when a runaway rule stopped a session.
    public var parked: ParkedItem?
    /// The item's own action on its outcome (S-41), or nil when none was taken: a runaway park,
    /// or the resume policy's wait or park (S-43 reads it for its stop conditions).
    public var action: OutcomeAction? = nil
    var pendingTicket: GateTicket?
}

/// Takes a dispatched item to its end (SPEC.md, Execution and Safety → Runaway detection): each
/// session runs under `RunawayMonitor` with the stored runaway settings, so it is watched, snapshotted
/// at each interval and captured once on exit; a stop at a limit is resumed by hand-off where the
/// resume policy says (S-22, S-50) and the resumed session is supervised too; a runaway stop is
/// parked by the monitor and never reaches the outcomes; any other end is acted on (S-41). The lease
/// is released on every way out except when an outstanding gate still owns it.
///
/// An unattended run (S-42) works each item it takes through it; S-83 works a hand-dispatched item
/// through the same code. Hand-offs, outcomes, waits and parks are logged under the dispatcher's
/// run (B-02).
public struct ItemWorker: Sendable {
    public let dispatcher: Dispatcher
    public let git: Git
    private let runner: any ProcessRunner
    private let home: URL
    private let interval: Duration
    private let liveSessions: LiveSessions?
    private let watch: (@Sendable (RunawaySupervision) async -> Void)?
    private let onSessionCaptured: (@Sendable () async -> Void)?

    /// `runner` and `home` run the lease status command (S-23) during supervision.
    /// `interval` is how often the monitor checks. `watch`, when given, is handed each supervision as
    /// it starts and reads its progress, as a scenario or test steps the clock with it; it must
    /// return once the progress ends. The supervision reads the session's events itself, so `watch`
    /// may read only its progress.
    public init(
        dispatcher: Dispatcher, git: Git, runner: any ProcessRunner = SystemProcessRunner(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        interval: Duration = RunawayMonitor.checkInterval,
        liveSessions: LiveSessions? = nil,
        watch: (@Sendable (RunawaySupervision) async -> Void)? = nil,
        onSessionCaptured: (@Sendable () async -> Void)? = nil
    ) {
        self.dispatcher = dispatcher
        self.git = git
        self.runner = runner
        self.home = home
        self.interval = interval
        self.liveSessions = liveSessions
        self.watch = watch
        self.onSessionCaptured = onSessionCaptured
    }

    private var store: Store { dispatcher.store }
    private var clock: any CroisquesseinClock { dispatcher.clock }
    private var log: DecisionLog { dispatcher.log }

    /// Works `dispatched`, launched at `startedAt`, to its end, reading dependents from `queue`, then
    /// releases its lease, also when something throws.
    public func work(
        _ dispatched: Dispatched, startedAt: Date, queue: [QueueItem], liveID: UUID = UUID()
    ) async throws -> WorkedItem {
        try await work(dispatched, startedAt: startedAt, queue: queue, liveID: liveID, stopControl: nil)
    }

    func work(
        _ dispatched: Dispatched, startedAt: Date, queue: [QueueItem], liveID: UUID = UUID(),
        stopControl: RunSessionStops?
    ) async throws -> WorkedItem {
        let worked: WorkedItem
        do {
            worked = try await run(dispatched, startedAt: startedAt, queue: queue, liveID: liveID, stopControl: stopControl)
        } catch {
            _ = try? await dispatcher.release(dispatched.item)
            await liveSessions?.finish(id: liveID)
            throw error
        }
        if worked.pendingTicket != nil {
            // A live or indeterminate gate still owns this reservation.
            await liveSessions?.finish(id: liveID)
            return worked
        }
        do {
            try await dispatcher.release(dispatched.item)
        } catch {
            await liveSessions?.finish(id: liveID)
            throw error
        }
        await liveSessions?.finish(id: liveID)
        if worked.action != nil {
            do {
                let settings = try await store.runawaySettings()
                await WorktreeSweeper(
                    store: store, git: git, clock: clock, liveSessions: liveSessions,
                    leaseStatus: settings.leaseAdapter(runner: runner, clock: clock, home: home)
                ).sweep(after: dispatched.worktree)
            } catch {
                NSLog("Croisquessein could not read lease settings for worktree cleanup: %@", String(describing: error))
            }
        }
        return worked
    }

    private func run(
        _ dispatched: Dispatched, startedAt dispatchedAt: Date, queue: [QueueItem], liveID: UUID,
        stopControl: RunSessionStops?
    ) async throws -> WorkedItem {
        let item = dispatched.item
        let worktree = URL(fileURLWithPath: dispatched.worktree.path, isDirectory: true)
        var capture = ExitCapture(
            git: git, store: store, clock: clock, settings: try await store.captureSettings(),
            runFolder: dispatcher.runFolder, sizingItem: item)
        capture.runningLease = dispatched.lease
        capture.delivery = dispatched.delivery
        var settings = dispatched.runawaySettings
        var session = dispatched.session
        var adapter = dispatcher.adapters[dispatched.account]
        var startedAt = dispatchedAt
        // The identity a Sessions read and a remote dispatch give this execution (S-125): every
        // outcome it leaves carries it, through hand-offs and finishing, so a client follows it (S-127).
        let execution = RemoteSessionsState.execution(item: item.id, provider: dispatched.account, startedAt: dispatchedAt)
        var worked = WorkedItem(
            accounts: [dispatched.account], sessions: [], resumes: [], outcomes: [], step: "", reason: "")
        while let current = adapter {
            let monitor = RunawayMonitor(
                capture: capture, settings: settings,
                lease: settings.leaseAdapter(runner: runner, clock: clock, home: home), interval: interval)
            let outcome = try await supervise(
                session, adapter: current, monitor: monitor, worktree: worktree,
                baseCommit: dispatched.worktree.baseCommit, startedAt: startedAt, liveID: liveID, stopControl: stopControl,
                run: dispatched.lease.run, repository: item.repository)
            let record = outcome.record
            worked.sessions.append(record)
            if let stop = outcome.stop {
                await liveSessions?.park(id: liveID, record: record, reason: "\(stop.rule): \(stop.detail)")
                // The monitor has parked it; it is not requeued and its outcome is not acted on.
                worked.step = "park"
                worked.reason = "\(stop.rule): \(stop.detail)"
                worked.parked = outcome.parked
                worked.outcomes.append("\(item.id): parked by the \(stop.rule) rule (\(stop.detail))")
                try await logRun(
                    .park, id: item.id, repository: item.repository, row: item, account: nil,
                    reason: "stopped by the \(stop.rule) rule on \(current.provider.displayName): \(stop.detail)")
                await onSessionCaptured?()
                break
            }
            var staged: [OutcomeAction]?
            if let delivery = capture.delivery {
                var check = await delivery.result
                if check == nil, record.exit == .completed,
                   try await store.outcomeSettings().read(record.receipt).outcome == .failed {
                    // The finisher reported a genuine failure before delivery.
                    // A repair is eligible only after checking the original commit.
                    check = await LandingCheck(git: git).check(worktree: worktree, commit: delivery.commit)
                }
                let step: OutcomeAction.Step = switch check {
                case .confirmed: .closed
                case .notOnRemote: .failedLanding
                case .couldNotCheck: .landingUnconfirmed
                case nil: .parked
                }
                var action = OutcomeAction(
                    item: item.id, outcome: step == .closed ? .landed : .failed, step: step,
                    reason: check?.description ?? "finisher stopped before verified delivery",
                    branch: dispatched.worktree.branch, repository: item.repository, at: clock.now)
                action.execution = execution
                staged = try await store.recordOutcomes([action])
            } else if dispatched.plan != nil && worked.sessions.count == 1
                        && record.exit == .completed && StagePlan.Transition(record.receipt) == .ready {
                do {
                    guard let reservation = try await store.interruptedLeases().first(where: {
                        $0.repository == item.repository && $0.item == item.id && $0.run == dispatched.lease.run
                    }) else { throw BriefRefusal.changedScope }
                    let next = try await finish(reservation, stopControl: stopControl)
                    switch next {
                    case .pending(let ticket):
                        worked.pendingTicket = ticket
                        worked.step = "verification pending"
                        worked.reason = "observe \(ticket.id) before any more work"
                        worked.outcomes.append(worked.reason)
                        try await logRun(.wait, id: item.id, repository: item.repository, row: item,
                                         account: nil, reason: worked.reason)
                        await onSessionCaptured?()
                        return worked
                    case .launched(let fresh, let ticket, let start):
                        await onSessionCaptured?()
                        capture.delivery = fresh.delivery
                        session = fresh.session
                        settings = fresh.runawaySettings
                        startedAt = start
                        worked.accounts.append(current.provider)
                        worked.outcomes.append("ready-for-verification → finish (\(ticket.id))")
                        continue
                    }
                } catch {
                    var refused = OutcomeAction(
                        item: item.id, outcome: nil, step: .parked, reason: "finish refused: \(error)",
                        branch: dispatched.worktree.branch, repository: item.repository, at: clock.now)
                    refused.execution = execution
                    staged = try await store.recordOutcomes([refused])
                }
            } else if let limit = LimitError(provider: current.provider, at: clock.now, exit: record.exit, events: outcome.events) {
                await dispatcher.ledger.recordLimit(limit)
                let decision = try await ResumePolicy(
                    store: store, clock: clock, settings: try await store.resumeSettings()
                ).decide(record, queue: queue, accounts: await resumeAccounts())
                if decision.kind == .resume, let to = decision.account, let next = dispatcher.adapters[to] {
                    worked.resumes.append(decision.description)
                    settings = try await store.runawaySettings()
                    try await logRun(
                        .resume, id: item.id, repository: item.repository, row: item, account: to,
                        reason: "handed off from \(current.provider.displayName): \(decision.reason)")
                    await liveSessions?.handoff(id: liveID, to: to, record: record, at: clock.now)
                    do {
                        guard let prior = try await store.latestAttempt(repository: item.repository, item: item.id),
                              prior.identity.run == dispatched.lease.run,
                              record.checkpointHead != nil else { throw BriefRefusal.changedCheckout }
                        let bound = try await store.runs().first { $0.run == prior.identity.run }?.bound.description
                        let locked = try await store.lockedDefault(repository: item.repository, item: item.id)
                        let delta = """
                        Run \(prior.identity.run), bound \(bound ?? "this item only").
                        Attempt \(prior.identity.attempt), execution \(prior.identity.execution). Locked default: \(locked).
                        Keep \(dispatched.worktree.branch) and the original allowed paths.
                        Evidence: \(prior.evidence). Preserve passed checks and their logs.
                        Next: \(prior.next).
                        """
                        let handoff = try await Resume(git: git, store: store, clock: clock, runFolder: dispatcher.runFolder)
                            .prepare(record, brief: dispatched.brief, to: next.provider, delta: delta)
                        startedAt = clock.now
                        session = try await dispatcher.launchSession(
                            handoff.request, with: next, lease: dispatched.lease,
                            worktree: dispatched.worktree, startedAt: startedAt, row: item).session
                    } catch {
                        if let liveSessions {
                            let reason = String(describing: error)
                            let snapshot = try? await Snapshotter(git: git, clock: clock).latest(item.id, in: worktree)
                            let park = ParkedItem(
                                item: item.id, reason: "hand-off failed", detail: reason, account: current.provider,
                                snapshot: snapshot, folder: record.folder, parkedAt: clock.now)
                            try await store.park(park)
                            await liveSessions.park(id: liveID, record: record)
                        }
                        throw error
                    }
                    adapter = next
                    worked.accounts.append(to)
                    await onSessionCaptured?()
                    continue
                }
                if decision.kind == .park { await liveSessions?.park(id: liveID, record: record) }
                worked.step = decision.kind.rawValue
                worked.reason = decision.reason
                worked.outcomes.append(decision.description)
                // The policy's wait or park, read as its line reads after the item: `wait until … (…)`.
                try await logRun(
                    decision.kind == .park ? .park : .wait, id: item.id, repository: item.repository, row: item,
                    account: nil, reason: String(decision.description.dropFirst("\(item.id): ".count)))
                await onSessionCaptured?()
                break
            }
            let actions: [OutcomeAction]
            if let staged {
                actions = staged
            } else {
                let queueLocations = try await store.mergeQueueSettings().locations(home: home)
                actions = try await Outcomes(
                    store: store, git: git, clock: clock, settings: try await store.outcomeSettings(),
                    queueLocations: queueLocations
                ).act(on: record, queue: queue, repository: item.repository, execution: execution)
            }
            worked.outcomes += actions.map(\.description)
            // One outcome decision per step taken, the item's own first, then its dependents'.
            for action in actions {
                let row = action.item == item.id ? item : queue.first { $0.id == action.item }.map(Tiers.judged)
                try await logRun(
                    .outcome, id: action.item, repository: row?.repository ?? item.repository, row: row, account: nil,
                    reason: "\(action.outcomeName) → \(action.step.rawValue) (\(action.reason))")
            }
            // A failure counts at the item's tier; the second there moves it up, or parks it at tier 3.
            if dispatched.decision.inputs?.mode == .automatic, let first = actions.first, first.outcome == .failed,
               let escalation = try await Tiers.recordFailure(
                item, reason: first.reason, store: store, log: log, at: clock.now) {
                switch escalation {
                case .movedUp(_, _, let decision), .parked(_, let decision): worked.outcomes.append(decision.line)
                }
            }
            worked.action = actions.first
            worked.step = actions.first?.step.rawValue ?? ""
            worked.reason = actions.first?.reason ?? ""
            // Keep the actual outcome for stop conditions and tier accounting.
            // Hold the lease until the safety park is visible to the next dispatch.
            if actions.first?.outcome == .failed, actions.first?.step == .marked,
               try await store.parkedItems(item: item.id).isEmpty {
                let history = try await FailedApproach.history(for: item, store: store, git: git, worktree: worktree)
                if history.count == 2, history[0].repeats(history[1]) {
                    let detail = "\(history[0].check.prefix(240)) failed twice on tree \(history[0].tree). "
                        + "\(history[0].diagnostic.prefix(400))\nLogs: \(history[1].log) and \(history[0].log)"
                    let park = ParkedItem(
                        item: item.id, reason: FailedApproach.reason, detail: detail, account: record.account,
                        snapshot: record.snapshot, folder: record.folder, parkedAt: clock.now)
                    try await store.park(park)
                    worked.parked = park
                    worked.step = "park"
                    worked.reason = "\(park.reason): \(detail)"
                    worked.outcomes.append("\(item.id): \(worked.reason)")
                    try await logRun(.park, id: item.id, repository: item.repository, row: item,
                                     account: nil, reason: worked.reason)
                }
            }
            await onSessionCaptured?()
            break
        }
        return worked
    }

    /// Use exactly the same transition after a restart as after a live capture.
    /// No synthetic implementation session and no new queue item.
    func resumeFinish(_ reservation: InterruptedLease) async throws -> WorkedItem? {
        guard try await store.preparedFinish(reservation) != nil else { return nil }
        if let ticket = reservation.running?.ticket {
            let evidence = try await store.observeGate(ticket)
            switch evidence.verdict(permitsPass: true) {
            case .pending, .inconclusive: return nil
            case .passed, .failed: break
            }
        }
        switch try await finish(reservation, stopControl: nil) {
        case .pending: return nil
        case .launched(let fresh, _, let start):
            return try await work(fresh, startedAt: start, queue: [fresh.item])
        }
    }

    private enum Finish {
        case pending(GateTicket)
        case launched(Dispatched, GateTicket, Date)
    }

    private func finish(
        _ reservation: InterruptedLease, stopControl: RunSessionStops?
    ) async throws -> Finish {
        let dispatcher = self.dispatcher
        guard let running = reservation.running, let item = running.implementation,
              item.repository == reservation.repository, item.id == reservation.item,
              let prior = try await store.preparedFinish(reservation),
              let commit = prior.preparedCommit, let snapshot = prior.snapshot,
              let policy = prior.identity.worker?.inputs.policy,
              let current = dispatcher.adapters[running.account],
              let checkout = dispatcher.checkout(item.repository),
              let record = try await store.liveWorktree(item: item.id, repository: checkout.path),
              record.path == running.worktree, record.baseCommit == prior.baseCommit,
              record.branch == WorktreeManager.branch(for: item.id),
              let lease = try await store.liveLease(item: item.id, repository: item.repository),
              lease.run == reservation.run, lease.takenAt == reservation.takenAt,
              lease.run == dispatcher.log.run, running.runFolder == dispatcher.runFolder.url.path,
              let decision = try await store.decisions(item: item.id).last(where: {
                  $0.run == lease.run && $0.repository == item.repository && $0.kind == .dispatch
              }) else { throw BriefRefusal.changedScope }
        let worktree = URL(fileURLWithPath: record.path, isDirectory: true)
        guard let tree = try await git.run(["rev-parse", "\(commit)^{tree}"], in: worktree).first else {
            throw BriefRefusal.changedCheckout
        }
        let candidate = StagePlan.Candidate(worktree: record, commit: commit, tree: tree)
        @Sendable func authorize() async throws -> StagePlan.Authorization {
            try await dispatcher.authorize(item, lease: lease, policy: policy, adapter: current,
                                           candidate: candidate, snapshot: snapshot, stop: stopControl)
        }
        let authorization = try await authorize()
        let gate = authorization.gate
        let proof: GateEvidence
        let verdict: GateVerdict
        if let ticket = running.ticket {
            guard ticket.key == gate.key, ticket.folder == gate.folder else { throw Store.GateError.unavailable }
            proof = try await store.observeGate(ticket)
            guard proof.ticket == ticket else { throw Store.GateError.invalidRecord }
            verdict = proof.verdict(permitsPass: gate.permitsReuse)
        } else {
            (proof, verdict) = try await Self.verify(gate, store: store, execution: prior.identity.execution)
        }
        let ticket = proof.ticket
        if verdict == .pending || verdict == .inconclusive { return .pending(ticket) }
        guard verdict == .passed else { throw Store.GateError.unavailable }
        @Sendable func checked() async throws -> StagePlan.Authorization {
            let authorization = try await authorize()
            guard authorization.gate.key == ticket.key, ticket.read() == proof.report,
                  proof.verdict(permitsPass: true) == .passed else { throw Store.GateError.unavailable }
            return authorization
        }
        let operation = StageDelivery(commit: candidate.commit) {
            let authorized = try await checked()
            // Even a rejected push can have reached origin.
            try? await authorized.push()
            return await LandingCheck(git: git).check(worktree: worktree, commit: candidate.commit)
        }
        _ = try await checked()
        let prompt = BriefWriter.finish(candidate, ticket: ticket)
            + "\nContinue attempt \(prior.identity.attempt) from \(prior.evidence). Snapshot \(snapshot)."
        let file = try dispatcher.runFolder.writeBrief(prompt, item: item.id, number: 2)
        let settings = try await store.runawaySettings()
        let startedAt = clock.now
        let (session, request) = try await dispatcher.launchSession(
            SessionRequest(item: item.id, prompt: prompt, worktree: worktree), with: current,
            lease: lease, worktree: record, startedAt: startedAt, row: item, fresh: true, delivery: operation)
        let fresh = Dispatched(
            item: item, account: current.provider, worktree: record, brief: prompt, briefFile: file,
            request: request, session: session, runawaySettings: settings, lease: lease,
            decision: decision, departure: nil, delivery: operation)
        return .launched(fresh, ticket, startedAt)
    }

    /// Runs `session` under `monitor` to its end, handing the supervision to `watch` while it runs.
    private func supervise(
        _ session: AgentSession, adapter: any AgentAdapter, monitor: RunawayMonitor, worktree: URL,
        baseCommit: String?, startedAt: Date, liveID: UUID, stopControl: RunSessionStops?,
        run: String? = nil, repository: String? = nil
    ) async throws -> RunawayOutcome {
        let supervision = monitor.supervise(
            session, adapter: adapter, worktree: worktree, baseCommit: baseCommit, startedAt: startedAt)
        let watcher: Task<Void, Never>?
        if let liveSessions {
            await liveSessions.begin(
                id: liveID, session: session, supervision: supervision, provider: adapter.provider,
                startedAt: startedAt, worktree: worktree, tailLength: monitor.capture.settings.tailLength,
                run: run, repository: repository)
            watcher = Task {
                await liveSessions.observe(id: liveID, supervision: supervision, worktree: worktree, baseCommit: baseCommit)
            }
        } else {
            watcher = watch.map { watch in Task { await watch(supervision) } }
        }
        await stopControl?.begin(id: liveID, supervision: supervision)
        do {
            let outcome = try await supervision.outcome()
            await stopControl?.end(id: liveID)
            await watcher?.value
            return outcome
        } catch {
            await stopControl?.end(id: liveID)
            watcher?.cancel()
            throw error
        }
    }

    /// Each account the item could resume on, with its eligibility and usage now.
    private func resumeAccounts() async -> [ResumeAccount] {
        var accounts: [ResumeAccount] = []
        for provider in Provider.allCases where dispatcher.adapters[provider] != nil {
            accounts.append(ResumeAccount(
                provider: provider, eligibility: await dispatcher.ledger.accountEligibility(for: provider),
                usage: await dispatcher.ledger.state.account(provider)))
        }
        return accounts
    }

    /// Logs one of the run's own decisions about an item (B-02): a hand-off, an outcome, or a wait or
    /// park. Its inputs are the item as judged, with any change by hand, or only its id when the
    /// queue no longer holds it.
    private func logRun(
        _ kind: Decision.Kind, id: String, repository: String, row: QueueItem?, account: Provider?, reason: String
    ) async throws {
        var judged = ItemInputs(id: id, tier: nil)
        if let row {
            let override = try await store.itemOverride(item: row.id, repository: row.repository)
            judged = ItemInputs(override.applied(to: row), override: override)
        }
        try await log.record(Decision(
            at: clock.now, run: log.run, item: id, repository: repository, kind: kind, account: account, reason: reason,
            inputs: DecisionInputs(mode: .automatic, item: judged)))
    }
}

extension ItemWorker {
    /// Called only for a configured direct gate. A queue or forge observation
    /// belongs to LandingWatch and supplies no launch capability here.
    static func verify(_ gate: DirectGate, store: Store, execution: UUID? = nil) async throws -> (GateEvidence, GateVerdict) {
        guard gate.key.configured, gate.folder.isFileURL,
              FileManager.default.isReadableFile(atPath: gate.folder.path),
              FileManager.default.isWritableFile(atPath: gate.folder.path),
              (try? gate.folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw Store.GateError.unavailable
        }
        let claim = try await store.reserveGate(GateTicket(id: UUID(), key: gate.key, folder: gate.folder))
        let ticket = claim.evidence.ticket
        if let execution { try await store.bindGate(ticket, execution: execution) }
        if claim.owner {
            // A launch error may come after the adapter started. Leave the reservation
            // intact and consult its record, just as after an interrupted launch.
            do { try await gate.launch(ticket) }
            catch { return (claim.evidence, .inconclusive) }
        }
        let evidence = try await store.observeGate(ticket)
        return (evidence, evidence.verdict(permitsPass: claim.owner || gate.permitsReuse))
    }
}
