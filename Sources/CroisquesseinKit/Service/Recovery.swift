import Foundation

struct RunningSession: Codable, Sendable {
    let account: Provider
    let startedAt: Date
    let worktree: String
    let baseCommit: String
    let runFolder: String
    var process: SessionProcessIdentity?
    var attempt: AttemptIdentity?
    var partial: SessionRecord?
    var implementation: QueueItem?
    var ticket: GateTicket?
    var observedUsage: Bool?
}

extension Dispatcher {
    /// Save the capture location before starting, and the process identity as soon as it starts.
    /// If writing the identity fails, this launch still owns the child and can stop it normally.
    func launchSession(
        _ request: SessionRequest, with adapter: any AgentAdapter,
        lease: ItemLease, worktree: WorktreeRecord, startedAt: Date, row: QueueItem? = nil,
        fresh: Bool = false, decisionInputs: DecisionInputs? = nil,
        implementing: Bool = false, delivery: StageDelivery? = nil
    ) async throws -> (session: AgentSession, request: SessionRequest) {
        var request = request
        let settings = try await store.workerSettings()
        let locked = try await store.lockedDefault(repository: lease.repository, item: lease.item)
        let history = try await store.outcomes(item: lease.item)
        let repair = history.contains {
            ($0.repository == lease.repository || $0.repository == nil)
                && ($0.step == .repair || $0.step == .failedLanding)
        }
        // Legacy accounts without routing settings keep the CLI's own default.
        // Never let removing settings or switching providers bypass a failed attempt.
        if locked || settings.accounts[adapter.provider.rawValue] != nil || (repair && !settings.accounts.isEmpty) {
            let worker = WorkerLaunch(
                provider: adapter.provider, version: adapter.cliVersion, policy: settings[adapter.provider].policy,
                item: row, locked: locked || repair, fresh: fresh && request.handoff == nil, at: startedAt,
                finishing: delivery != nil)
            guard worker.inputs.choice.model != nil else {
                var inputs = decisionInputs ?? DecisionInputs(
                    mode: .automatic, item: ItemInputs(id: lease.item, tier: row.map(Tiers.tier)))
                inputs.worker = worker.inputs
                try await log.record(Decision(
                    at: startedAt, run: lease.run, item: lease.item, repository: lease.repository, kind: .wait,
                    account: nil, reason: worker.reason, inputs: inputs))
                throw StartRefusal.worker(worker.reason)
            }
            request.worker = worker
        }
        if delivery != nil && request.worker?.inputs.choice.canSplit != true {
            throw StartRefusal.worker("finish is no longer eligible")
        }
        var running = RunningSession(
            account: adapter.provider, startedAt: startedAt, worktree: worktree.path,
            baseCommit: worktree.baseCommit, runFolder: runFolder.url.path)
        var attempt = try await store.attemptIdentity(
            repository: lease.repository, item: lease.item, run: lease.run, account: adapter.provider,
            row: row, handoff: request.handoff != nil,
            plannedStage: delivery != nil ? .finish : implementing ? .implement : nil)
        attempt.worker = request.worker
        running.attempt = attempt
        running.implementation = implementing ? row : nil
        let leaseID = try await store.recordRunningSession(running, lease: lease)
        let session: AgentSession
        do {
            if let delivery {
                guard let finisher = adapter as? any FinishAdapter else { throw BriefRefusal.changedScope }
                session = try finisher.launchFinish(request, delivery: delivery)
            } else {
                session = try adapter.launch(request)
            }
        } catch {
            let crash = SessionRecord(
                item: lease.item, account: adapter.provider, startedAt: startedAt, endedAt: clock.now,
                exit: .crashed(reason: "launch failed"), worktree: worktree.path,
                baseCommit: worktree.baseCommit, configCommit: attempt.config)
            try await store.finishCapture(
                runFolder.write(crash), identity: attempt, observedUsage: false,
                leaseUpdate: .captured(lease))
            throw error
        }
        do {
            if let identity = session.processIdentity {
                running.process = identity
                try await store.updateRunningSession(running, leaseID: leaseID)
            }
            return (session, request)
        } catch {
            await adapter.stop(session)
            throw error
        }
    }
}

/// Settles the previous agent's work before the new agent admits or restores dispatch.
struct Recovery: Sendable {
    static let reason = "agent restarted"

    private enum RecoveryError: Error, CustomStringConvertible {
        case groupDidNotExit(Int32)

        var description: String {
            switch self {
            case .groupDidNotExit(let group): "process group \(group) did not settle after the recovery signal"
            }
        }
    }

    let store: Store
    let git: Git
    let clock: any CroisquesseinClock
    let support: URL
    let home: URL

    @discardableResult
    func settle() async throws -> [InterruptedLease] {
        var prepared: [InterruptedLease] = []
        for pending in try await store.gateAttempts(pendingOnly: true) {
            _ = try await store.observeGate(pending.ticket)
        }
        try await store.publishAttempts()
        try await store.stopInterruptedRuns(at: clock.now, reason: Self.reason)
        for lease in try await store.interruptedLeases() {
            if lease.captured {
                // A prepared implementation has exited, but its reservation belongs to
                // the outstanding gate and finish. Never turn that into a new dispatch.
                if try await store.preparedFinish(lease) != nil {
                    prepared.append(lease)
                    continue
                }
                try await store.releaseRecoveredLease(lease.id, at: clock.now)
                continue
            }
            let running = lease.running
            if let identity = running?.process {
                if try identity.stopIfMatching() {
                    // SIGKILL has been placed on the whole group. Wait until its leader has
                    // exited before reading what the group left on disk.
                    for _ in 0..<100 {
                        guard SessionProcessIdentity.read(group: identity.group) == identity else { break }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    guard SessionProcessIdentity.read(group: identity.group) != identity else {
                        throw RecoveryError.groupDidNotExit(identity.group)
                    }
                } else {
                    NSLog("Croisquessein recovery left unmatched process group %d alone for %@ in %@",
                          identity.group, lease.item, lease.repository)
                }
            } else {
                NSLog("Croisquessein recovery had no process identity for %@ in %@", lease.item, lease.repository)
            }

            let legacy = try await legacyWorktree(for: lease, needed: running == nil)
            let path = running?.worktree ?? legacy?.path ?? ""
            let base = running?.baseCommit ?? legacy?.baseCommit
            let folder: RunFolder
            if let running {
                folder = RunFolder(url: URL(fileURLWithPath: running.runFolder, isDirectory: true))
            } else {
                let root = try await store.captureSettings().runsRoot(support: support, home: home)
                folder = RunFolder(url: root.appendingPathComponent(lease.run, isDirectory: true))
            }
            let record = try await capture(
                lease: lease, account: running?.account ?? lease.account, startedAt: running?.startedAt ?? lease.takenAt,
                worktree: path, base: base, folder: folder)
            if let identity = running?.attempt {
                try await store.finishCapture(
                    record, identity: identity, observedUsage: running?.observedUsage == true,
                    leaseUpdate: .recovered(lease.id, clock.now))
            } else {
                // Pre-migration leases never reserved an attempt.
                try await store.recordSession(record, leaseUpdate: .recovered(lease.id, clock.now))
            }
        }
        return prepared
    }

    private func legacyWorktree(for lease: InterruptedLease, needed: Bool) async throws -> WorktreeRecord? {
        guard needed else { return nil }
        let checkouts = try await store.checkoutSettings()
        let repository = checkouts.folder(for: lease.repository, home: home)?.path ?? lease.repository
        return try await store.liveWorktree(item: lease.item, repository: repository)
    }

    private func capture(
        lease: InterruptedLease, account: Provider, startedAt: Date, worktree: String, base: String?, folder: RunFolder
    ) async throws -> SessionRecord {
        var record = lease.running?.partial ?? SessionRecord(
            item: lease.item, account: account, startedAt: wholeSeconds(startedAt), endedAt: wholeSeconds(clock.now),
            exit: .crashed(reason: Self.reason), worktree: worktree, baseCommit: base,
            configCommit: lease.running?.attempt?.config)
        record.exit = .crashed(reason: Self.reason)
        if !worktree.isEmpty, FileManager.default.fileExists(atPath: worktree) {
            let tree = URL(fileURLWithPath: worktree, isDirectory: true)
            let snapshotter = Snapshotter(git: git, clock: clock)
            _ = try await snapshotter.snapshot(lease.item, worktree: tree, reason: .exit)
            let head = try await git.commit("HEAD", in: tree)
            if let tip = try await snapshotter.latest(lease.item, in: tree) ?? head {
                record.snapshot = tip
                record.diffstat = try await git.run(
                    ["-c", "core.quotePath=false", "diff", "--stat=4096,4096", "--no-color", base ?? head ?? tip, tip],
                    in: tree).joined(separator: "\n")
            }
        } else if !worktree.isEmpty {
            NSLog("Croisquessein recovery could not find the recorded worktree at %@", worktree)
        }
        // The same lease always uses the same receipt folder, even if the agent exits before
        // committing the session record and its release to SQLite together.
        return try folder.writeRecovery(record, leaseID: lease.id)
    }

    /// Match the ISO 8601 timestamps in the receipt so the encoded duration also round-trips.
    private func wholeSeconds(_ time: Date) -> Date {
        Date(timeIntervalSince1970: time.timeIntervalSince1970.rounded(.down))
    }
}
