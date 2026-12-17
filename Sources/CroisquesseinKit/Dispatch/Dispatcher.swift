import Foundation

/// Why an item was dispatched, as its decision logs it.
public struct DispatchReason: Codable, Equatable, Sendable, CustomStringConvertible {
    public var text: String

    public init(_ text: String) {
        self.text = text
    }

    /// An item dropped on an account card (S-34).
    public static let byHand = DispatchReason("chosen by hand")

    public var description: String { text }
}

/// One reason a dispatch started nothing.
public enum StartRefusal: Error, Equatable, Sendable, CustomStringConvertible {
    /// The order refuses the item outright (S-40): it is a decision owed, or not in the queue.
    case order(DispatchRefusal)
    /// The account may not take new work (S-28): paused, unconfigured, cooling and the rest.
    case account(WorkRefusal)
    /// The item is estimated to exceed the named account's remaining token budget (S-49).
    case budget(SizeAssessment)
    /// The item already holds a lease: it was dispatched and has not been released.
    case leaseHeld(ItemLease)
    case sweepingWorktree
    /// The protected queue already holds this candidate; dispatch waits for its outcome.
    case followingQueue
    /// No brief could be written: its class has no prompt template.
    case brief(BriefRefusal)
    /// Croisquessein knows no main checkout for the item's repository.
    case noCheckout(repository: String)
    /// Croisquessein has no adapter for the account's CLI.
    case noAdapter(Provider)
    /// The item was parked by hand (S-37); it is not dispatched until it is unparked.
    case parked
    case worker(String)
    /// The repository's runner is saturated. Only a confirmed manual drop can start anyway.
    case remoteCISaturated(reason: String, recheckAt: Date)
    /// The item, its revision or the policy that judged it changed after its review (S-139).
    case changedSinceReview

    public var description: String {
        switch self {
        case .order(let refusal): refusal.description
        case .account(let refusal): refusal.description
        case .budget(let sizing): "budget does not fit: \(sizing.reason)"
        case .leaseHeld(let lease):
            "already dispatched to \(lease.account.displayName) at \(ISO8601Text.text(lease.takenAt)); its lease is held"
        case .followingQueue: "the item is still following the merge queue"
        case .sweepingWorktree: "worktree cleanup is in progress"
        case .brief(let refusal): refusal.description
        case .noCheckout(let repository): "no checkout of \(repository) is known"
        case .noAdapter(let provider): "no \(provider.displayName) CLI is set up"
        case .worker(let reason): reason
        case .parked: "parked by hand"
        case .remoteCISaturated(let reason, _): reason
        case .changedSinceReview: "the item or its account changed since it was reviewed; review it again"
        }
    }
}

/// A dispatch that started: the worktree, the brief as given and as filed, the session and its
/// logged decision.
public struct Dispatched: Sendable {
    public let item: QueueItem
    public let account: Provider
    public let worktree: WorktreeRecord
    public let brief: String
    /// The brief's file in the run folder: `<run>/<item>/brief-<n>.md`.
    public let briefFile: URL
    public let request: SessionRequest
    public let session: AgentSession
    /// The limits and supervision rules in force when the CLI was launched.
    let runawaySettings: RunawaySettings
    public let lease: ItemLease
    public let decision: Decision
    /// The departure from the order the work source logged (S-40), or nil when the item was the
    /// order's own next row or no work source was given.
    public let departure: OrderDeparture?
    var plan: StagePlan? = nil
    var delivery: StageDelivery? = nil
}

/// What asking to dispatch an item did.
public enum DispatchResult: Sendable {
    case started(Dispatched)
    /// Nothing was started, for every one of these reasons.
    case refused([StartRefusal])
    /// Dispatch found no account that may take the item (S-37): the logged decision says why, and
    /// the wait is S-30's, the earliest reset that frees an account that could take it.
    case waiting(Decision, ItemWait)

    public var refusals: [StartRefusal] {
        if case .refused(let refusals) = self { return refusals }
        return []
    }

    public var dispatched: Dispatched? {
        if case .started(let dispatched) = self { return dispatched }
        return nil
    }

    /// The logged wait, when no account may take the item.
    public var waiting: (decision: Decision, wait: ItemWait)? {
        if case .waiting(let decision, let wait) = self { return (decision, wait) }
        return nil
    }
}

/// Starts an item on an account (SPEC.md, Work model → Manual dispatch): check the order allows it
/// (S-40) and the account may take work (S-28), take the item's lease in Croisquessein's store,
/// create its worktree (S-19), write its brief, launch the account's CLI there (S-16, S-17), and
/// log the decision, in the store and the run folder, and any departure from the order in the work
/// source. Preflight reports all known refusals. Checkout validation runs under the lease
/// and releases that reservation if preparation fails. Dispatch without an account lets `AccountChooser` pick
/// one (S-37); a tier changed by hand and a parked item are overrides kept in the store, and logged.
/// Every logged decision carries the inputs it was made from (S-75), read as the decision read them.
public struct Dispatcher: Sendable {
    public let store: Store
    public let ledger: Ledger
    /// The queue the item comes from, whose order a dispatch is checked against; nil checks none.
    public let workSource: WorkSource?
    public let worktrees: WorktreeManager
    public let adapters: [Provider: any AgentAdapter]
    /// The main checkout of a repository the work source names, or nil when none is known.
    public let checkout: @Sendable (String) -> URL?
    public let runFolder: RunFolder
    public let clock: any CroisquesseinClock
    /// Whether an account may take an item of a tier. Every account takes every tier until S-48
    /// gives each account its allowed tiers.
    public let allowsTier: @Sendable (Provider, Int) -> Bool
    var stagePlan: (@Sendable (QueueItem) -> StagePlan?)?
    private let remoteCIState: (@Sendable () async -> RemoteCIState)?

    public init(
        store: Store, ledger: Ledger, workSource: WorkSource? = nil, worktrees: WorktreeManager,
        adapters: [any AgentAdapter], checkout: @escaping @Sendable (String) -> URL?, runFolder: RunFolder,
        clock: any CroisquesseinClock, allowsTier: @escaping @Sendable (Provider, Int) -> Bool = { _, _ in true },
        remoteCIState: (@Sendable () async -> RemoteCIState)? = nil
    ) {
        self.store = store
        self.ledger = ledger
        self.workSource = workSource
        self.worktrees = worktrees
        var byProvider: [Provider: any AgentAdapter] = [:]
        for adapter in adapters where byProvider[adapter.provider] == nil { byProvider[adapter.provider] = adapter }
        self.adapters = byProvider
        self.checkout = checkout
        self.runFolder = runFolder
        self.clock = clock
        self.allowsTier = allowsTier
        self.remoteCIState = remoteCIState
    }

    public var log: DecisionLog { DecisionLog(store: store, runFolder: runFolder) }

    /// Dispatches `item` to `account` for `reason`, an account named by hand: its decision's inputs
    /// say "by hand". A refusal starts nothing; a failure after the lease is taken (git, the
    /// brief's file, the launch) releases it and throws.
    public func dispatch(
        item original: QueueItem, account: Provider, reason: DispatchReason, overridingRemoteCI: Bool = false
    ) async throws -> DispatchResult {
        let hold = try await remoteCIHold(for: original)
        return try await start(
            item: original, account: account, reason: reason, chosen: nil,
            ciHold: hold, overridingRemoteCI: overridingRemoteCI)
    }

    func remoteCIHold(for item: QueueItem) async throws -> RemoteCIHold? {
        guard let remoteCIState else { return nil }
        let settings = try await store.remoteCISettings()
        return await RemoteCIHold(repository: item.repository, state: remoteCIState(), settings: settings, at: clock.now)
    }

    /// Dispatches `item` to `account`. `chosen` is the chooser's judgement of every account and the
    /// cost order it read, when Dispatch picked the account (S-37), recorded as the decision's
    /// inputs; nil when it was named by hand, and each account is then read for the record once
    /// nothing refuses the start.
    private func start(
        item original: QueueItem, account: Provider, reason: DispatchReason,
        chosen: (candidates: [AccountCandidate], order: AccountOrder)?, orderDeparture: OrderDeparture? = nil,
        ciHold: RemoteCIHold?, overridingRemoteCI: Bool = false
    ) async throws -> DispatchResult {
        let override = try await store.itemOverride(item: original.id, repository: original.repository)
        let item = override.applied(to: original)
        var refusals: [StartRefusal] = override.parked ? [.parked] : []
        var queueRead: QueueState?
        var departure: OrderDeparture?
        if let workSource {
            let queue = await workSource.state
            queueRead = queue
            let order = queue.order ?? Order.decide(queue.items, currentVersion: queue.currentVersion)
            do {
                let ranked = try order.departure(dispatching: item.id, in: queue.items, reason: reason.text, at: clock.now)
                departure = orderDeparture ?? ranked
            } catch {
                refusals.append(.order(error))
            }
        }
        let eligibility = await ledger.accountEligibility(for: account)
        let usage = await ledger.state.account(account) ?? AccountUsage(provider: account)
        let handSizing = chosen == nil ? try await store.assessSize(of: item, usage: usage, at: clock.now) : nil
        let budgetRefusal = handSizing.flatMap { $0.fits ? nil : StartRefusal.budget($0) }
        refusals += eligibility.refusals.map(StartRefusal.account)
        if let budgetRefusal { refusals.append(budgetRefusal) }
        if let lease = try await store.liveLease(item: item.id, repository: item.repository) {
            refusals.append(.leaseHeld(lease))
        } else if try await store.parkedItems(item: item.id).contains(where: { $0.reason == FailedApproach.reason }) {
            refusals.append(.worker(FailedApproach.reason))
        }
        let checkout = checkout(item.repository)
        if checkout == nil { refusals.append(.noCheckout(repository: item.repository)) }
        let adapter = adapters[account]
        if adapter == nil { refusals.append(.noAdapter(account)) }
        let writer = BriefWriter(
            settings: try await store.promptSettings(), held: try await store.heldSettings(),
            improvementNotes: try await store.improvementSettings().receiptNotes,
            outcomes: try await store.outcomeSettings())
        var traps = ""
        if let checkout { traps = try await store.previousTraps(repository: checkout.path) }
        let latest = try await store.outcomes(item: item.id).last {
            $0.repository == nil || $0.repository == item.repository
        }
        if latest?.step == .followingQueue { refusals.append(.followingQueue) }
        let repair = latest?.step == .repair ? latest?.repair : nil
        let template = writer.settings.template(for: item.itemClass)
        if template == nil { refusals.append(.brief(.noTemplate(item.itemClass))) }
        let ciRefusal = overridingRemoteCI ? nil : ciHold?.refusal
        if let ciRefusal { refusals.append(ciRefusal) }
        if !refusals.isEmpty && budgetRefusal == nil && ciRefusal == nil { return .refused(refusals) }
        var candidates = chosen?.candidates ?? []
        if chosen == nil {
            for provider in Provider.allCases {
                let judged = provider == account ? eligibility : await ledger.accountEligibility(for: provider)
                candidates.append(AccountCandidate(
                    provider: provider, eligibility: judged,
                    usage: await ledger.state.account(provider) ?? AccountUsage(provider: provider),
                    sizing: provider == account ? handSizing : nil))
            }
        }
        var inputs = DecisionInputs(
            mode: chosen == nil ? .byHand : .automatic, item: ItemInputs(item, override: override),
            queue: queueRead.map(QueueInputs.init), departure: departure, accounts: candidates.map(AccountInputs.init),
            settings: await settingsRead(order: chosen?.order))
        if budgetRefusal != nil || ciRefusal != nil {
            let details = [budgetRefusal?.description, ciHold?.reason].compactMap { $0 }
            _ = try await log.record(Decision(
                at: clock.now, run: log.run, item: item.id, repository: item.repository, kind: .wait, account: nil,
                reason: ([account.displayName, reason.text] + details).joined(separator: ", "), inputs: inputs))
            return .refused(refusals)
        }
        guard let checkout, let adapter, let template else { return .refused(refusals) }
        let loggedReason = if let handSizing, handSizing.remainingTokens != nil || item.size != nil {
            "\(reason.text), \(handSizing.reason)"
        } else if let orderDeparture {
            "\(reason.text), \(orderDeparture.reason)"
        } else {
            reason.text
        }

        let lease = ItemLease(
            item: item.id, repository: item.repository, account: account, run: log.run, takenAt: clock.now)
        guard let reservation = try await store.reserveLease(lease) else {
            // Another dispatch took it since the check above.
            return .refused(try await store.liveLease(item: item.id, repository: item.repository).map {
                [.leaseHeld($0)]
            } ?? [.sweepingWorktree])
        }
        do {
            // Recheck under the reservation. A manual drop must not skip an inbox park.
            if try await store.parkedItems(item: item.id).contains(where: { $0.reason == FailedApproach.reason }) {
                throw StartRefusal.worker(FailedApproach.reason)
            }
            let prepared = try await PreparedWork.prepare(
                item, in: checkout, manager: worktrees, run: runFolder, source: workSource, queue: queueRead,
                repair: repair, failedLandingBranch: latest?.step == .failedLanding ? latest?.branch : nil)
            let worktree = prepared.worktree
            let canPlan = prepared.owners.isEmpty && prepared.head == worktree.baseCommit
                && worktree.base == LandingCheck.target && latest == nil
            let plan = canPlan ? try await stages(for: item, adapter: adapter, repair: false) : nil
            let failures = try await FailedApproach.history(
                for: item, store: store, git: worktrees.git, worktree: URL(fileURLWithPath: worktree.path))
            let brief = writer.render(
                template, for: item, traps: traps, repair: repair, prepared: prepared, implementing: plan != nil)
                + HandoffBundle.failureNote(failures)
            let number = try await store.leaseCount(item: item.id, repository: item.repository)
            let briefFile = try runFolder.writeBrief(brief, item: item.id, number: number)
            let request = SessionRequest(
                item: item.id, prompt: brief, worktree: URL(fileURLWithPath: worktree.path, isDirectory: true),
                evidence: prepared.evidence)
            let runawaySettings = try await store.runawaySettings()
            let startedAt = clock.now
            let (session, launched) = try await launchSession(
                request, with: adapter, lease: lease, worktree: worktree, startedAt: startedAt, row: item,
                fresh: prepared.owners.isEmpty, decisionInputs: inputs, implementing: plan != nil)
            inputs.worker = launched.worker?.inputs
            let decision: Decision
            do {
                // Replay allowances at selection time. Legacy dispatches still
                // record when launch returned, including time in the adapter.
                let decisionTime = inputs.worker == nil ? clock.now : startedAt
                decision = try await log.record(Decision(
                    at: decisionTime, run: log.run, item: item.id, repository: item.repository, account: account,
                    reason: [loggedReason, launched.worker?.reason, ciHold?.dispatchReason(overriding: overridingRemoteCI)]
                        .compactMap { $0 }.joined(separator: ", "), inputs: inputs))
            } catch {
                await adapter.stop(session)
                throw error
            }
            let recordedDeparture: OrderDeparture?
            if let orderDeparture {
                await workSource?.recordDeparture(orderDeparture)
                recordedDeparture = orderDeparture
            } else {
                recordedDeparture = try? await workSource?.dispatch(item.id, reason: reason.text)
            }
            return .started(Dispatched(
                item: item, account: account, worktree: worktree, brief: brief, briefFile: briefFile, request: launched,
                session: session, runawaySettings: runawaySettings, lease: lease, decision: decision,
                departure: recordedDeparture, plan: plan))
        } catch {
            try await store.releaseRecoveredLease(reservation, at: clock.now)
            if let refusal = error as? StartRefusal { return .refused([refusal]) }
            if let refusal = error as? BriefRefusal { return .refused([.brief(refusal)]) }
            throw error
        }
    }

    /// Dispatch (S-37): sends `item` to the account `AccountChooser` picks under the stored cost
    /// order, logging the pick's reason, or, when no account may take it, logs why and what it waits
    /// for and starts nothing. A parked item is refused.
    public func dispatch(item original: QueueItem) async throws -> DispatchResult {
        try await dispatch(item: original, orderDeparture: nil)
    }

    func dispatch(item original: QueueItem, orderDeparture: OrderDeparture?) async throws -> DispatchResult {
        let override = try await store.itemOverride(item: original.id, repository: original.repository)
        if override.parked { return .refused([.parked]) }
        let item = override.applied(to: original)
        let hold = try await remoteCIHold(for: item)
        if let refusal = hold?.refusal {
            let queue = await workSource?.state
            let inputs = DecisionInputs(
                mode: .automatic, item: ItemInputs(item, override: override), queue: queue.map(QueueInputs.init),
                settings: await settingsRead(order: nil))
            _ = try await log.record(Decision(
                at: clock.now, run: log.run, item: item.id, repository: item.repository, kind: .wait, account: nil,
                reason: refusal.description, inputs: inputs))
            return .refused([refusal])
        }
        let (pick, candidates, order) = try await judge(item)
        guard let account = pick.chosen else {
            let queue = await workSource?.state
            let inputs = DecisionInputs(
                mode: .automatic, item: ItemInputs(item, override: override), queue: queue.map(QueueInputs.init),
                accounts: candidates.map(AccountInputs.init), settings: await settingsRead(order: order))
            let decision = try await log.record(Decision(
                at: clock.now, run: log.run, item: item.id, repository: item.repository, kind: .wait, account: nil,
                reason: [pick.reason, hold?.reason].compactMap { $0 }.joined(separator: ", "), inputs: inputs))
            return .waiting(decision, pick.wait ?? .noKnownReset)
        }
        return try await start(
            item: item, account: account, reason: DispatchReason(pick.reason), chosen: (candidates, order),
            orderDeparture: orderDeparture, ciHold: hold)
    }

    /// The chooser's pick for `item` now, with its tier override applied, under the stored cost order.
    public func choose(for item: QueueItem) async throws -> AccountPick {
        let override = try await store.itemOverride(item: item.id, repository: item.repository)
        return try await judge(override.applied(to: item)).pick
    }

    /// The chooser's pick for `item`, with every account as it judged them and the cost order it read.
    func judge(_ item: QueueItem) async throws -> (pick: AccountPick, candidates: [AccountCandidate], order: AccountOrder) {
        let order = try await store.accountOrder()
        var candidates: [AccountCandidate] = []
        for provider in Provider.allCases {
            let eligibility = await ledger.accountEligibility(for: provider)
            let usage = await ledger.state.account(provider) ?? AccountUsage(provider: provider)
            let sizing = try await store.assessSize(of: item, usage: usage, at: clock.now)
            candidates.append(AccountCandidate(provider: provider, eligibility: eligibility, usage: usage, sizing: sizing))
        }
        let pick = AccountChooser.choose(
            tier: AccountChooser.tier(item.tier), candidates: candidates, order: order, allowsTier: allowsTier,
            logUnknownBudget: item.size != nil, at: clock.now)
        return (pick, candidates, order)
    }

    /// The settings a decision read, for its inputs (S-75): each account's rule as the ledger reads
    /// it (the defaults when the store cannot give them), the cost order (`order` when the chooser
    /// read it; otherwise the stored one, or the standard order when the store cannot give it, so
    /// recording never refuses a drop that reads no order) and the tiers each account takes.
    private func settingsRead(order given: AccountOrder?) async -> SettingsInputs {
        let rules = (try? await store.accountRules()) ?? AccountRules()
        let order: AccountOrder
        if let given { order = given } else { order = (try? await store.accountOrder()) ?? .standard }
        return SettingsInputs(accountRules: rules, accountOrder: order, tierRules: SettingsInputs.tierRules(allowsTier))
    }

    /// The best account now (S-37): the chooser's pick for the first of `items` (the queue's
    /// eligible rows, in order) that is not parked; nil when there is none or no account may take it.
    public func bestAccount(next items: [QueueItem]) async throws -> Provider? {
        for item in items {
            let override = try await store.itemOverride(item: item.id, repository: item.repository)
            guard !override.parked, try await remoteCIHold(for: item)?.refusal == nil else { continue }
            return try await judge(override.applied(to: item)).pick.chosen
        }
        return nil
    }

    /// Changes `item`'s tier by hand to `tier` (1 to 3), stored as an override and logged with the
    /// old and new tier. Returns the decision.
    @discardableResult
    public func setTier(_ item: QueueItem, to tier: Int) async throws -> Decision {
        guard QueueItem.Tier.allowed.contains(tier) else { throw OverrideError.badTier(tier) }
        let override = try await store.itemOverride(item: item.id, repository: item.repository)
        let old = override.applied(to: item).tier
        try await store.setItemOverride(
            ItemOverride(tier: tier, parked: override.parked), item: item.id, repository: item.repository, at: clock.now)
        return try await log.record(Decision(
            at: clock.now, run: log.run, item: item.id, repository: item.repository, kind: .tierChange, account: nil,
            reason: "tier changed by hand from \(old) to tier \(tier)",
            inputs: DecisionInputs(mode: .byHand, item: ItemInputs(override.applied(to: item), override: override))))
    }

    /// Parks or unparks `item` by hand, stored as an override and logged. A parked item is skipped
    /// by Dispatch and refused by a drop until it is unparked. Returns the decision.
    @discardableResult
    public func setParked(_ item: QueueItem, _ parked: Bool) async throws -> Decision {
        let override = try await store.itemOverride(item: item.id, repository: item.repository)
        try await store.setItemOverride(
            ItemOverride(tier: override.tier, parked: parked), item: item.id, repository: item.repository, at: clock.now)
        return try await log.record(Decision(
            at: clock.now, run: log.run, item: item.id, repository: item.repository, kind: parked ? .park : .unpark,
            account: nil, reason: parked ? "parked by hand" : "unparked by hand",
            inputs: DecisionInputs(mode: .byHand, item: ItemInputs(override.applied(to: item), override: override))))
    }

    /// Releases `item`'s lease, once its session has ended and its outcome is acted on (S-41,
    /// S-42), so it may be dispatched again. False when it held none.
    @discardableResult
    public func release(_ item: QueueItem) async throws -> Bool {
        try await store.releaseLease(item: item.id, repository: item.repository, at: clock.now)
    }
}

// MARK: - Leases

/// The claim a dispatched item holds in Croisquessein's store while it runs (SPEC.md, Work source:
/// claims stay in Croisquessein, never in tracked files). Live until released.
public struct ItemLease: Codable, Equatable, Sendable {
    public var item: String
    /// The repository the item lands in, as the work source names it.
    public var repository: String
    public var account: Provider
    /// The run that took it.
    public var run: String
    public var takenAt: Date
    public var releasedAt: Date?

    public init(
        item: String, repository: String, account: Provider, run: String, takenAt: Date, releasedAt: Date? = nil
    ) {
        self.item = item
        self.repository = repository
        self.account = account
        self.run = run
        self.takenAt = Date(timeIntervalSince1970: takenAt.timeIntervalSince1970.rounded(.down))
        self.releasedAt = releasedAt
    }
}

extension Store {
    /// Takes `lease` unless its item already holds a live one in its repository. True when taken.
    public func takeLease(_ lease: ItemLease) throws -> Bool {
        try reserveLease(lease) != nil
    }

    /// Keep the inserted row identity so a failed preparation cannot release a later reservation.
    fileprivate func reserveLease(_ lease: ItemLease) throws -> Int64? {
        guard !worktreeSweeps.contains(lease.item) else { return nil }
        let rows = try open().query(
            """
            INSERT OR IGNORE INTO leases (item, repository, account, run, taken_at, released_at)
            VALUES (?, ?, ?, ?, ?, NULL) RETURNING id
            """,
            [
                .text(lease.item), .text(lease.repository), .text(lease.account.rawValue), .text(lease.run),
                .integer(Int64(lease.takenAt.timeIntervalSince1970.rounded(.down))),
            ])
        guard case .integer(let id) = rows.first?.first else { return nil }
        return id
    }

    /// Every live lease, oldest first: the work running now in any repository (S-139).
    public func liveLeases() throws -> [ItemLease] {
        try open().query(
            """
            SELECT item, repository, account, run, taken_at, released_at FROM leases
            WHERE released_at IS NULL ORDER BY id
            """
        ).compactMap(Self.lease)
    }

    /// The item's live lease in `repository`, or nil when it holds none.
    public func liveLease(item: String, repository: String) throws -> ItemLease? {
        try open().query(
            """
            SELECT item, repository, account, run, taken_at, released_at FROM leases
            WHERE item = ? AND repository = ? AND released_at IS NULL
            """,
            [.text(item), .text(repository)]
        ).first.flatMap(Self.lease)
    }

    /// Releases the item's live lease. True when it held one.
    @discardableResult
    public func releaseLease(item: String, repository: String, at date: Date) throws -> Bool {
        let connection = try open()
        try connection.query(
            "UPDATE leases SET released_at = ? WHERE item = ? AND repository = ? AND released_at IS NULL",
            [.integer(Int64(date.timeIntervalSince1970.rounded(.down))), .text(item), .text(repository)])
        guard case .integer(let changes) = try connection.query("SELECT changes()").first?.first else { return false }
        return changes == 1
    }

    /// How many leases the item has taken in `repository`, released ones included.
    public func leaseCount(item: String, repository: String) throws -> Int {
        guard case .integer(let count) = try open().query(
            "SELECT COUNT(*) FROM leases WHERE item = ? AND repository = ?", [.text(item), .text(repository)]
        ).first?.first else { return 0 }
        return Int(count)
    }

    private static func lease(_ row: [SQLValue]) -> ItemLease? {
        guard row.count == 6, case .text(let item) = row[0], case .text(let repository) = row[1],
              case .text(let name) = row[2], let account = Provider(rawValue: name), case .text(let run) = row[3],
              case .integer(let taken) = row[4] else { return nil }
        var released: Date?
        if case .integer(let seconds) = row[5] { released = Date(timeIntervalSince1970: TimeInterval(seconds)) }
        return ItemLease(
            item: item, repository: repository, account: account, run: run,
            takenAt: Date(timeIntervalSince1970: TimeInterval(taken)), releasedAt: released)
    }
}

// MARK: - Overrides

/// What the user changed about a queue row by hand (S-37), kept in Croisquessein's store.
public struct ItemOverride: Codable, Equatable, Sendable {
    /// The tier set by hand, or nil to keep the work source's.
    public var tier: Int?
    public var parked: Bool

    public init(tier: Int? = nil, parked: Bool = false) {
        self.tier = tier
        self.parked = parked
    }

    public static let none = ItemOverride()

    /// `item` with the tier set by hand, if any.
    public func applied(to item: QueueItem) -> QueueItem {
        guard let tier else { return item }
        var changed = item
        changed.tier = .tier(tier)
        return changed
    }
}

public enum OverrideError: Error, Equatable, CustomStringConvertible {
    case badTier(Int)

    public var description: String {
        switch self {
        case .badTier(let tier): "\(tier) is not a tier from 1 to 3"
        }
    }
}

extension Store {
    /// The item's overrides in `repository`, or none.
    public func itemOverride(item: String, repository: String) throws -> ItemOverride {
        guard let row = try open().query(
            "SELECT tier, parked FROM item_overrides WHERE repository = ? AND item = ?", [.text(repository), .text(item)]
        ).first, row.count == 2 else { return .none }
        var tier: Int?
        if case .integer(let value) = row[0] { tier = Int(value) }
        var parked = false
        if case .integer(let value) = row[1] { parked = value != 0 }
        return ItemOverride(tier: tier, parked: parked)
    }

    /// Stores the item's overrides, replacing any it had.
    public func setItemOverride(_ override: ItemOverride, item: String, repository: String, at date: Date) throws {
        try open().query(
            """
            INSERT INTO item_overrides (repository, item, tier, parked, updated_at) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT (repository, item) DO UPDATE SET tier = excluded.tier, parked = excluded.parked,
                updated_at = excluded.updated_at
            """,
            [
                .text(repository), .text(item), override.tier.map { .integer(Int64($0)) } ?? .null,
                .integer(override.parked ? 1 : 0), .integer(Int64(date.timeIntervalSince1970.rounded(.down))),
            ])
    }
}
