import Foundation

/// Why an unattended run stopped, and when.
public struct RunStop: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The agreed bound: a count of items or a wall-clock time (`RunBound`).
        case bound
        /// No row of the queue is left for the run to take. S-43 turns this into a wait.
        case nothingEligible = "nothing eligible"
        /// The next item has no account that may take it, and no known reset frees one.
        case noAccount = "no account"
    }

    public var kind: Kind
    public var reason: String
    public var at: Date
    /// The items the run took.
    public var taken: Int

    public init(kind: Kind, reason: String, at: Date, taken: Int) {
        self.kind = kind
        self.reason = reason
        self.at = at
        self.taken = taken
    }
}

/// One item an unattended run took: where it ran, its sessions and what was done with its outcome.
public struct RunItem: Codable, Equatable, Sendable {
    public var item: String
    public var repository: String
    /// Its place in the run, from 1.
    public var number: Int
    /// Each account it ran on, in order: the dispatch's, then each hand-off's.
    public var accounts: [Provider]
    /// The brief's file, as filed in the run folder.
    public var briefFile: String
    /// Each session, as captured on exit (S-21).
    public var sessions: [SessionRecord]
    /// Each hand-off the resume policy made (S-50), as its decision reads.
    public var resumes: [String]
    /// Each step taken on its outcome, its dependents' included (S-41), or the resume policy's
    /// wait or park, as each reads.
    public var outcomes: [String]
    /// The step taken on its outcome (S-41), or the resume policy's `wait` or `park` (S-50).
    public var step: String
    public var reason: String
    public var at: Date
}

/// What one boundary of an unattended run did.
public enum RunStep: Equatable, Sendable {
    /// An item was taken and run to its end.
    case took(RunItem)
    /// The order's next row was refused by Dispatch; the run passes over it and goes on.
    case passed(item: String, reason: String)
    /// No account may take the next row until `until`; the run waited for it, or for its bound.
    case waited(item: String, until: Date)
    /// The run stopped.
    case stopped(RunStop)
}

/// An unattended run (SPEC.md, Work model → Unattended dispatch): at each item boundary it re-derives
/// the queue (S-31) and takes the first eligible row (S-40) it has not taken; Dispatch chooses the
/// account (S-37), makes the worktree, writes the brief, launches and takes the lease (S-34); when
/// the session ends it is captured (S-21), a stop at a limit is resumed by hand-off where the resume
/// policy says (S-22, S-50), and the outcome is acted on (S-41); then the lease is released and the
/// run repeats until its bound. One worker at a time; S-46 adds a second.
///
/// Every dispatch and wait is in the decision log with its reason (S-34, S-37), and so is every
/// hand-off, outcome and stop (B-02): a `resume` to the account handed to, an `outcome` per step
/// taken, the resume policy's `wait` or `park`, and the `stop` under the run's name. Each is also in
/// the run's ledger: the run folder's `ledger.jsonl`, beside each item's brief and each session's
/// receipt, and the store's `runs` and `run_items`. Outcomes are also each item's `outcomes` rows
/// (S-41), hand-offs its `handoffs` rows (S-22).
public actor UnattendedRun {
    public let dispatcher: Dispatcher
    public let git: Git
    public let bound: RunBound
    private let runner: any ProcessRunner
    private let home: URL
    /// Waits until a time: the clock's `sleep(until:)` unless a test gives its own.
    private let sleep: @Sendable (Date) async throws -> Void
    public private(set) var items: [RunItem] = []
    public private(set) var stop: RunStop?
    private var begun = false
    /// Rows Dispatch refused this run: not offered again until the next run.
    private var passedOver: Set<String> = []

    /// `runner` and `home` run the merge queue command (S-41), as the work-source commands run.
    /// `sleep` waits for a reset; nil sleeps on the dispatcher's clock.
    public init(
        dispatcher: Dispatcher, git: Git, bound: RunBound, runner: any ProcessRunner = SystemProcessRunner(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        sleep: (@Sendable (Date) async throws -> Void)? = nil
    ) {
        self.dispatcher = dispatcher
        self.git = git
        self.bound = bound
        self.runner = runner
        self.home = home
        let clock = dispatcher.clock
        self.sleep = sleep ?? { try await clock.sleep(until: $0) }
    }

    private var store: Store { dispatcher.store }
    private var clock: any CroisquesseinClock { dispatcher.clock }
    private var ledger: Ledger { dispatcher.ledger }
    private var runFolder: RunFolder { dispatcher.runFolder }
    private var log: DecisionLog { dispatcher.log }
    /// The run's name: its run folder's, such as `run-20261210T120000Z`.
    public var run: String { log.run }

    /// Steps the run to its stop, and returns why it stopped.
    @discardableResult
    public func run() async throws -> RunStop {
        while true {
            if case .stopped(let stop) = try await next() { return stop }
        }
    }

    /// One boundary: re-derive the queue and read usage, check the bound, then take the first row
    /// left and run it to its end. Once stopped, it returns the stop again and does nothing.
    public func next() async throws -> RunStep {
        if let stop { return .stopped(stop) }
        if !begun {
            try await store.recordRunStart(run: run, bound: bound, at: clock.now)
            begun = true
        }
        guard let workSource = dispatcher.workSource else {
            return .stopped(try await stopRun(.nothingEligible, "no work source is set", queue: nil))
        }
        let queue = await workSource.itemBoundary()
        await ledger.setItemTiers(Dictionary(
            queue.items.map { ($0.id, Tiers.judged($0).tier) }, uniquingKeysWith: { first, _ in first }))
        await ledger.refresh()
        if let reason = bound.reached(taken: items.count, at: clock.now) {
            return .stopped(try await stopRun(.bound, reason, queue: queue))
        }
        guard let row = try await pick(from: queue) else {
            let why = queue.queueRead.failure.map { "; the queue command failed: \($0)" } ?? ""
            return .stopped(try await stopRun(
                .nothingEligible, "nothing eligible: no row of the queue is left to take" + why, queue: queue))
        }
        let dispatchedAt = clock.now
        let result = try await dispatcher.dispatch(item: row)
        switch result {
        case .started(let dispatched):
            return .took(try await work(dispatched, startedAt: dispatchedAt, queue: queue.items))
        case .refused(let refusals):
            passedOver.insert(row.id)
            let reason = refusals.map(\.description).joined(separator: "; ")
            try runFolder.append(RunLedgerEntry(at: clock.now, item: row.id, step: "refused", reason: reason))
            return .passed(item: row.id, reason: reason)
        case .waiting(let decision, let wait):
            guard case .held(let until, _) = wait else {
                return .stopped(try await stopRun(.noAccount, decision.reason, queue: queue))
            }
            try runFolder.append(RunLedgerEntry(at: clock.now, item: row.id, step: "waiting", reason: decision.reason))
            // Wait for the reset, or only to the wall-clock bound when it comes first.
            var wake = until
            if case .until(let deadline) = bound, deadline < until { wake = deadline }
            try await sleep(wake)
            return .waited(item: row.id, until: wake)
        }
    }

    /// The first row the order makes eligible that the run has not passed over, holds no live lease,
    /// is not parked by hand (S-37) or by a runaway rule or tier escalation (S-23, S-48), and has no
    /// outcome that settles it, read with no tier as tier 2. A row the run took already goes again
    /// only to retry a failure.
    private func pick(from queue: QueueState) async throws -> QueueItem? {
        let order = queue.order ?? Order.decide(queue.items, currentVersion: queue.currentVersion)
        for id in order.eligible {
            guard !passedOver.contains(id), let row = queue.items.first(where: { $0.id == id }) else { continue }
            if try await store.liveLease(item: row.id, repository: row.repository) != nil { continue }
            if try await store.itemOverride(item: row.id, repository: row.repository).parked { continue }
            if try await !store.parkedItems(item: row.id).isEmpty { continue }
            let latest = try await store.latestOutcome(item: row.id)
            if let latest, !Self.retries(latest) { continue }
            // Taken already this run: only a retry goes again, never a wait or a park of the resume policy.
            if items.contains(where: { $0.item == id }), latest.map(Self.retries) != true { continue }
            return Tiers.judged(row)
        }
        return nil
    }

    /// Whether an item whose latest action is `action` is taken again: after a failed outcome, which
    /// counts toward moving it up a tier (S-48), or a failed landing (S-43 stops a run when one fails
    /// twice). Every other step leaves it alone.
    static func retries(_ action: OutcomeAction) -> Bool {
        action.step == .failedLanding || (action.step == .marked && action.outcome == .failed)
    }

    /// Runs a started item to its end: captures each session, resumes a stop at a limit where the
    /// resume policy says, acts on the outcome, then releases the lease and records the item.
    private func work(_ dispatched: Dispatched, startedAt dispatchedAt: Date, queue: [QueueItem]) async throws -> RunItem {
        let item = dispatched.item
        let worktree = URL(fileURLWithPath: dispatched.worktree.path, isDirectory: true)
        let capture = ExitCapture(
            git: git, store: store, clock: clock, settings: try await store.captureSettings(), runFolder: runFolder)
        var session = dispatched.session
        var adapter = dispatcher.adapters[dispatched.account]
        var startedAt = dispatchedAt
        var accounts = [dispatched.account]
        var sessions: [SessionRecord] = []
        var resumes: [String] = []
        var outcomes: [String] = []
        var step = ""
        var reason = ""
        while let current = adapter {
            let events = await session.allEvents()
            let exit = current.classifyExit(events, stopRequested: false)
            let record = try await capture.capture(
                item: item.id, account: current.provider, worktree: worktree, baseCommit: dispatched.worktree.baseCommit,
                events: events, lines: session.transcript?.lines ?? [], exit: exit, startedAt: startedAt)
            sessions.append(record)
            if let limit = LimitError(provider: current.provider, at: clock.now, exit: exit, events: events) {
                await ledger.recordLimit(limit)
                let decision = try await ResumePolicy(
                    store: store, clock: clock, settings: try await store.resumeSettings()
                ).decide(record, queue: queue, accounts: await resumeAccounts())
                if decision.kind == .resume, let to = decision.account, let next = dispatcher.adapters[to] {
                    resumes.append(decision.description)
                    try await logRun(
                        .resume, id: item.id, repository: item.repository, row: item, account: to,
                        reason: "handed off from \(current.provider.displayName): \(decision.reason)")
                    session = try await Resume(git: git, store: store, clock: clock, runFolder: runFolder)
                        .resume(record, brief: dispatched.brief, on: next).session
                    adapter = next
                    startedAt = clock.now
                    accounts.append(to)
                    continue
                }
                step = decision.kind.rawValue
                reason = decision.reason
                outcomes.append(decision.description)
                // The policy's wait or park, read as its line reads after the item: `wait until … (…)`.
                try await logRun(
                    decision.kind == .park ? .park : .wait, id: item.id, repository: item.repository, row: item,
                    account: nil, reason: String(decision.description.dropFirst("\(item.id): ".count)))
                break
            }
            let actions = try await Outcomes(
                store: store, git: git, clock: clock, settings: try await store.outcomeSettings(), runner: runner,
                home: home
            ).act(on: record, queue: queue)
            outcomes = actions.map(\.description)
            // One outcome decision per step taken, the item's own first, then its dependents'.
            for action in actions {
                let row = action.item == item.id ? item : queue.first { $0.id == action.item }.map(Tiers.judged)
                try await logRun(
                    .outcome, id: action.item, repository: row?.repository ?? item.repository, row: row, account: nil,
                    reason: "\(action.outcomeName) → \(action.step.rawValue) (\(action.reason))")
            }
            // A failure counts at the item's tier; the second there moves it up, or parks it at tier 3.
            if let first = actions.first, first.outcome == .failed,
               let escalation = try await Tiers.recordFailure(
                item, reason: first.reason, store: store, log: log, at: clock.now) {
                switch escalation {
                case .movedUp(_, _, let decision), .parked(_, let decision): outcomes.append(decision.line)
                }
            }
            step = actions.first?.step.rawValue ?? ""
            reason = actions.first?.reason ?? ""
            break
        }
        try await dispatcher.release(item)
        let taken = RunItem(
            item: item.id, repository: item.repository, number: items.count + 1, accounts: accounts,
            briefFile: relative(dispatched.briefFile.path), sessions: sessions, resumes: resumes, outcomes: outcomes,
            step: step, reason: reason, at: clock.now)
        items.append(taken)
        try runFolder.append(RunLedgerEntry(
            at: taken.at, item: taken.item, number: taken.number, accounts: accounts, brief: taken.briefFile,
            sessions: sessions.compactMap { $0.folder.map(relative) }, exit: sessions.last?.exit.name, resumes: resumes,
            outcomes: outcomes, step: step, reason: reason))
        try await store.recordRunItem(taken, run: run)
        return taken
    }

    /// Each account the item could resume on, with its eligibility and usage now.
    private func resumeAccounts() async -> [ResumeAccount] {
        var accounts: [ResumeAccount] = []
        for provider in Provider.allCases where dispatcher.adapters[provider] != nil {
            accounts.append(ResumeAccount(
                provider: provider, eligibility: await ledger.accountEligibility(for: provider),
                usage: await ledger.state.account(provider)))
        }
        return accounts
    }

    /// Stops the run: writes the ledger's last line, stores the stop and logs it under the run's
    /// name, with the queue it read last, if any, as its inputs.
    private func stopRun(_ kind: RunStop.Kind, _ reason: String, queue: QueueState?) async throws -> RunStop {
        let stop = RunStop(kind: kind, reason: reason, at: clock.now, taken: items.count)
        try runFolder.append(RunLedgerEntry(at: stop.at, item: nil, step: "stopped", reason: reason))
        try await store.recordRunStop(stop, run: run)
        try await log.record(Decision(
            at: stop.at, run: run, item: run, repository: "", kind: .stop, account: nil, reason: reason,
            inputs: DecisionInputs(
                mode: .automatic, item: ItemInputs(id: run, tier: nil), queue: queue.map(QueueInputs.init))))
        self.stop = stop
        return stop
    }

    /// Logs one of the run's own decisions about an item (B-02): a hand-off, an outcome, or the
    /// resume policy's wait or park. Its inputs are the item as judged, with any change by hand,
    /// or only its id when the queue no longer holds it.
    private func logRun(
        _ kind: Decision.Kind, id: String, repository: String, row: QueueItem?, account: Provider?, reason: String
    ) async throws {
        var judged = ItemInputs(id: id, tier: nil)
        if let row {
            let override = try await store.itemOverride(item: row.id, repository: row.repository)
            judged = ItemInputs(override.applied(to: row), override: override)
        }
        try await log.record(Decision(
            at: clock.now, run: run, item: id, repository: repository, kind: kind, account: account, reason: reason,
            inputs: DecisionInputs(mode: .automatic, item: judged)))
    }

    /// `path` relative to the run folder, or as it is when outside it.
    private func relative(_ path: String) -> String {
        let root = runFolder.url.standardizedFileURL.path + "/"
        let standard = URL(fileURLWithPath: path).standardizedFileURL.path
        return standard.hasPrefix(root) ? String(standard.dropFirst(root.count)) : standard
    }
}

// MARK: - Store

/// A run as the store holds it.
public struct RunRecord: Equatable, Sendable {
    public var run: String
    public var bound: RunBound
    public var startedAt: Date
    public var stop: RunStop?
}

extension Store {
    /// Records that `run` started, with its bound.
    func recordRunStart(run: String, bound: RunBound, at date: Date) throws {
        try open().query(
            "INSERT OR IGNORE INTO runs (run, bound, started_at) VALUES (?, ?, ?)",
            [.text(run), .text(try Self.json(bound)), .integer(Self.seconds(date))])
    }

    /// Records one item `run` took.
    func recordRunItem(_ item: RunItem, run: String) throws {
        let connection = try open()
        try connection.query(
            """
            INSERT INTO run_items (run, number, item, repository, accounts, step, reason, at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(run), .integer(Int64(item.number)), .text(item.item), .text(item.repository),
                .text(item.accounts.map(\.rawValue).joined(separator: ",")), .text(item.step), .text(item.reason),
                .integer(Self.seconds(item.at)),
            ])
        try connection.query("UPDATE runs SET items = ? WHERE run = ?", [.integer(Int64(item.number)), .text(run)])
    }

    /// Records why and when `run` stopped.
    func recordRunStop(_ stop: RunStop, run: String) throws {
        try open().query(
            "UPDATE runs SET stopped_at = ?, stop_kind = ?, stop_reason = ?, items = ? WHERE run = ?",
            [
                .integer(Self.seconds(stop.at)), .text(stop.kind.rawValue), .text(stop.reason),
                .integer(Int64(stop.taken)), .text(run),
            ])
    }

    /// Every run, oldest first; a run with no stop is still going, or crashed.
    public func runs() throws -> [RunRecord] {
        try open().query(
            "SELECT run, bound, started_at, stopped_at, stop_kind, stop_reason, items FROM runs ORDER BY started_at, run"
        ).compactMap { row in
            guard row.count == 7, case .text(let run) = row[0], case .text(let boundText) = row[1],
                  case .integer(let started) = row[2], case .integer(let taken) = row[6],
                  let bound = try? Self.decodeBound(boundText) else { return nil }
            var stop: RunStop?
            if case .integer(let stopped) = row[3], case .text(let kindName) = row[4],
               let kind = RunStop.Kind(rawValue: kindName), case .text(let reason) = row[5] {
                stop = RunStop(
                    kind: kind, reason: reason, at: Date(timeIntervalSince1970: TimeInterval(stopped)), taken: Int(taken))
            }
            return RunRecord(
                run: run, bound: bound, startedAt: Date(timeIntervalSince1970: TimeInterval(started)), stop: stop)
        }
    }

    /// The items `run` took, in order: id, accounts, step and reason.
    public func runItems(run: String) throws -> [(item: String, accounts: [Provider], step: String, reason: String)] {
        try open().query(
            "SELECT item, accounts, step, reason FROM run_items WHERE run = ? ORDER BY number", [.text(run)]
        ).compactMap { row in
            guard row.count == 4, case .text(let item) = row[0], case .text(let accounts) = row[1],
                  case .text(let step) = row[2], case .text(let reason) = row[3] else { return nil }
            return (item, accounts.split(separator: ",").compactMap { Provider(rawValue: String($0)) }, step, reason)
        }
    }

    private static func seconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded(.down))
    }

    private static func json(_ bound: RunBound) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(bound), as: UTF8.self)
    }

    private static func decodeBound(_ text: String) throws -> RunBound {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RunBound.self, from: Data(text.utf8))
    }
}
