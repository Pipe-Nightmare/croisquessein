import CryptoKit
import Foundation

/// What Work this item would do, read before anything starts (S-139): the exact row, whether the
/// order counts it eligible and why not, the account the dispatcher would use or every reason none
/// can, what is running and could collide, the worker limit, the stopping rule and the worker's
/// model, effort, cost and fallback. Reading it takes no lease, writes no decision and creates no
/// worktree, so cancelling a review leaves nothing behind. `review` digests what a start depends
/// on; a confirmation that reads a different digest starts nothing.
public struct DispatchPreview: Codable, Equatable, Sendable {
    /// The row exactly as reviewed: its queue key, the number its project shows and its repository.
    public struct Target: Codable, Equatable, Sendable {
        /// The queue key, which is what reaches the worker.
        public var item: String
        /// The project's own number, which two projects may share.
        public var number: String
        public var title: String
        public var repository: String
        public var landing: String
        /// The source's revision of the row, when it gives one.
        public var revision: String?

        public init(_ item: QueueItem) {
            self.item = item.id
            number = item.shownID
            title = item.title
            repository = item.repository
            landing = item.landing.trimmingCharacters(in: .whitespacesAndNewlines)
            revision = item.sourceRevision
        }
    }

    /// Who picks the account: the dispatcher's own choice, or one the user named (a drop on it).
    public enum Choice: Codable, Equatable, Sendable {
        case automatic
        case explicit(Provider)

        public var account: Provider? {
            if case .explicit(let provider) = self { return provider }
            return nil
        }
    }

    /// One account as the review judged it.
    public struct Account: Codable, Equatable, Sendable {
        public var provider: Provider
        /// The account the start would use.
        public var chosen: Bool
        /// It may not take this item now: paused, cooling, unconfigured, its tier not allowed or
        /// its budget too small.
        public var excluded: Bool
        /// The dispatcher's own words for it, such as `paused` or `later in the cost order`; nil
        /// for the chosen account.
        public var note: String?

        public init(provider: Provider, chosen: Bool, excluded: Bool, note: String?) {
            self.provider = provider
            self.chosen = chosen
            self.excluded = excluded
            self.note = note
        }
    }

    /// The worker the account's routing would launch, as the launch itself would choose it.
    public struct Worker: Codable, Equatable, Sendable {
        /// The account has no routing settings: its CLI's own default model and effort.
        public var cliDefault: Bool
        public var model: String?
        public var effort: String?
        /// The estimated cost in ordinary units.
        public var units: Double?
        /// The dated allowance's factor; 1 without one.
        public var factor: Double
        /// Why that model: `capable`, `lowerCost`, `pinned` and the rest.
        public var route: String?
        /// The configured effort is unsupported, so the CLI's default is used.
        public var effortFallback: Bool
        /// The configured price per token of the model, when one is set.
        public var price: WorkerPolicy.Price?
        /// The CLI version the choice was made against.
        public var cliVersion: String?

        public init(
            cliDefault: Bool, model: String? = nil, effort: String? = nil, units: Double? = nil, factor: Double = 1,
            route: String? = nil, effortFallback: Bool = false, price: WorkerPolicy.Price? = nil,
            cliVersion: String? = nil
        ) {
            self.cliDefault = cliDefault
            self.model = model
            self.effort = effort
            self.units = units
            self.factor = factor
            self.route = route
            self.effortFallback = effortFallback
            self.price = price
            self.cliVersion = cliVersion
        }
    }

    /// A single local start stops after its one item.
    public static let itemLimit = 1

    public var target: Target
    public var choice: Choice
    /// The account the start would use; nil when none may take it.
    public var account: Provider?
    /// Every account, in `Provider.allCases` order.
    public var accounts: [Account]
    /// Every reason the start would refuse now, in the dispatcher's words.
    public var refusals: [String]
    /// Why the order passes the row over; a start by hand goes ahead and logs the departure.
    public var skipped: [String]
    /// The order's own next row, when it is another one.
    public var orderNext: String?
    /// What a dispatch with no account waits for.
    public var wait: String?
    /// Running work this item could collide with, each with its reason.
    public var collisions: [String]
    /// Workers running now.
    public var running: Int
    /// How many workers a run allows at once.
    public var workerLimit: Int
    /// The tier the item is judged at, after any tier set by hand.
    public var tier: Int
    /// The tier set by hand, when one is.
    public var tierOverride: Int?
    /// A saturated runner a start on the named account may be confirmed past, with its reason.
    public var remoteCIOverride: String?
    public var worker: Worker?
    /// The digest a confirmation must read again.
    public var review: String

    /// Nothing refuses the start and an account would take it.
    public var ready: Bool { refusals.isEmpty && account != nil }

    /// The planned first item: this row's own number.
    public var firstItem: String { target.number }

    public init(
        target: Target, choice: Choice, account: Provider?, accounts: [Account], refusals: [String] = [],
        skipped: [String] = [], orderNext: String? = nil, wait: String? = nil, collisions: [String] = [],
        running: Int = 0, workerLimit: Int = 2, tier: Int = 2, tierOverride: Int? = nil,
        remoteCIOverride: String? = nil, worker: Worker? = nil, review: String = ""
    ) {
        self.target = target
        self.choice = choice
        self.account = account
        self.accounts = accounts
        self.refusals = refusals
        self.skipped = skipped
        self.orderNext = orderNext
        self.wait = wait
        self.collisions = collisions
        self.running = running
        self.workerLimit = workerLimit
        self.tier = tier
        self.tierOverride = tierOverride
        self.remoteCIOverride = remoteCIOverride
        self.worker = worker
        self.review = review
    }

    /// What a start depends on, hashed: the row as read (any change to it is a new revision), who
    /// chooses, the account, every refusal, the worker and the tier set by hand. Another account's
    /// passing figures are left out, so a usage reading alone never invalidates a review.
    static func digest(_ preview: DispatchPreview, item: QueueItem?) -> String {
        struct Basis: Encodable {
            let target: Target
            let item: QueueItem?
            let choice: Choice
            let account: Provider?
            let refusals: [String]
            let remoteCI: Bool
            let model: String?
            let effort: String?
            let tierOverride: Int?
        }
        let basis = Basis(
            target: preview.target, item: item, choice: preview.choice, account: preview.account,
            refusals: preview.refusals, remoteCI: preview.remoteCIOverride != nil, model: preview.worker?.model,
            effort: preview.worker?.effort, tierOverride: preview.tierOverride)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(basis)) ?? Data()
        return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: Start blockers (S-171)

/// S-171: a setting a start needs and does not have, named so a view can lead to the one field
/// that supplies it. A preview refuses with exactly `refusal`, and the snapshot's setup shows the
/// same gap before any preview is read, so the item can name it without asking the service.
public enum StartBlocker: Hashable, Sendable {
    /// No main checkout of the item's repository.
    case noCheckout(repository: String)
    /// No prompt template for the item's class.
    case noPrompt(QueueItem.ItemClass)

    /// The dispatcher's own refusal for it, as a preview lists it.
    public var refusal: String {
        switch self {
        case .noCheckout(let repository): StartRefusal.noCheckout(repository: repository).description
        case .noPrompt(let itemClass): StartRefusal.brief(.noTemplate(itemClass)).description
        }
    }

    /// What the snapshot's setup says stands before a start of `item`, in the order a preview
    /// lists them: the checkout, then the prompt. Nil when the snapshot carries no setup, so
    /// neither is known; an empty list only says these two settings are present.
    public static func setup(for item: QueueItem, in setup: ConfigSetup?) -> [StartBlocker]? {
        guard let setup else { return nil }
        var blockers: [StartBlocker] = []
        if !setup.checkouts.contains(where: { $0.repository == item.repository && $0.isSet }) {
            blockers.append(.noCheckout(repository: item.repository))
        }
        if setup.prompts.template(for: item.itemClass) == nil { blockers.append(.noPrompt(item.itemClass)) }
        return blockers
    }
}

extension DispatchPreview {
    /// S-171: the missing setting behind one of this preview's refusals, or nil for a refusal of
    /// any other kind, which keeps the dispatcher's words.
    public func blocker(for refusal: String) -> StartBlocker? {
        let checkout = StartBlocker.noCheckout(repository: target.repository)
        if refusal == checkout.refusal { return checkout }
        return QueueItem.ItemClass.allCases.lazy.map(StartBlocker.noPrompt).first { $0.refusal == refusal }
    }

    /// S-171: every refusal that is a missing setting, in the preview's order.
    public var blockers: [StartBlocker] { refusals.compactMap(blocker(for:)) }
}

extension Dispatcher {
    /// Reviews a start of `original` without starting it (S-139): the same checks a dispatch makes,
    /// read through this dispatcher's store, ledger, work source and adapters, and nothing written.
    /// `account` names one by hand, as a drop does; nil lets `AccountChooser` pick, as Dispatch does.
    /// `tiers` is the tier rule a start by hand is held to.
    public func preview(item original: QueueItem, account named: Provider?, tiers: AccountTiers? = nil) async throws
        -> DispatchPreview
    {
        let override = try await store.itemOverride(item: original.id, repository: original.repository)
        let item = override.applied(to: original)
        let tier = AccountChooser.tier(item.tier)
        var refusals: [String] = override.parked ? [StartRefusal.parked.description] : []
        var skipped: [String] = []
        var orderNext: String?
        var queueItems: [QueueItem] = []
        if let workSource {
            let queue = await workSource.state
            queueItems = queue.items
            if queue.items.contains(where: { $0.id == item.id && $0.repository == item.repository }) {
                let order = queue.order ?? Order.decide(queue.items, currentVersion: queue.currentVersion)
                do {
                    _ = try order.departure(dispatching: item.id, in: queue.items, reason: "", at: clock.now)
                } catch {
                    refusals.append(StartRefusal.order(error).description)
                }
                skipped = order.skip(item.id)?.reasons.map(\.description) ?? []
                if let next = order.next?.id, next != item.id {
                    orderNext = queue.items.first { $0.id == next }?.shownID ?? next
                }
            } else {
                refusals.append(StartRefusal.order(.notInQueue(item.id)).description)
            }
        }
        let hold = try await remoteCIHold(for: item)
        var account: Provider?
        var accounts: [DispatchPreview.Account] = []
        var wait: String?
        var remoteCIOverride: String?
        if let named {
            account = named
            let eligibility = await ledger.accountEligibility(for: named)
            refusals += eligibility.refusals.map { StartRefusal.account($0).description }
            if let tiers, !tiers.allows(named, tier) {
                refusals.append(TierRefusal(account: named, tier: tier, allowed: tiers.tiers(named).sorted()).description)
            }
            let usage = await ledger.state.account(named) ?? AccountUsage(provider: named)
            let sizing = try await store.assessSize(of: item, usage: usage, at: clock.now)
            if !sizing.fits { refusals.append(StartRefusal.budget(sizing).description) }
            if let refusal = hold?.refusal {
                refusals.append(refusal.description)
                remoteCIOverride = hold?.reason
            }
            for provider in Provider.allCases {
                let judged = await ledger.accountEligibility(for: provider)
                accounts.append(DispatchPreview.Account(
                    provider: provider, chosen: provider == named, excluded: !judged.mayTakeWork,
                    note: judged.mayTakeWork ? nil : judged.description))
            }
        } else {
            if let refusal = hold?.refusal { refusals.append(refusal.description) }
            let (pick, candidates, _) = try await judge(item)
            account = pick.chosen
            if pick.chosen == nil { wait = pick.wait?.description ?? ItemWait.noKnownReset.description }
            for candidate in candidates {
                let passed = pick.passedOver.first { $0.provider == candidate.provider }
                let excluded = !allowsTier(candidate.provider, tier) || !candidate.eligibility.mayTakeWork
                    || candidate.sizing?.fits == false
                accounts.append(DispatchPreview.Account(
                    provider: candidate.provider, chosen: candidate.provider == pick.chosen, excluded: excluded,
                    note: passed?.reason))
            }
        }
        if let lease = try await store.liveLease(item: item.id, repository: item.repository) {
            refusals.append(StartRefusal.leaseHeld(lease).description)
        } else if try await store.parkedItems(item: item.id).contains(where: { $0.reason == FailedApproach.reason }) {
            refusals.append(FailedApproach.reason)
        }
        let latest = try await store.outcomes(item: item.id).last {
            $0.repository == nil || $0.repository == item.repository
        }
        if latest?.step == .followingQueue { refusals.append(StartRefusal.followingQueue.description) }
        if checkout(item.repository) == nil {
            refusals.append(StartRefusal.noCheckout(repository: item.repository).description)
        }
        if try await store.promptSettings().template(for: item.itemClass) == nil {
            refusals.append(StartRefusal.brief(.noTemplate(item.itemClass)).description)
        }
        var worker: DispatchPreview.Worker?
        if let account {
            if let adapter = adapters[account] {
                worker = try await plannedWorker(for: item, on: adapter)
                if let worker, !worker.cliDefault, worker.model == nil, let reason = worker.route {
                    refusals.append(reason)
                }
            } else {
                refusals.append(StartRefusal.noAdapter(account).description)
            }
        }
        var collisions: [String] = []
        let running = try await store.liveLeases().filter { !($0.item == item.id && $0.repository == item.repository) }
        for lease in running {
            let number = queueItems.first { $0.id == lease.item && $0.repository == lease.repository }
            guard let other = number else {
                collisions.append("\(lease.item): its queue row is not available to compare")
                continue
            }
            if let reason = CollisionTest.reason(item, against: other) { collisions.append("\(other.shownID): \(reason)") }
        }
        let limit = try await store.workerPoolSettings().limit
        var preview = DispatchPreview(
            target: DispatchPreview.Target(item), choice: named.map(DispatchPreview.Choice.explicit) ?? .automatic,
            account: account, accounts: accounts, refusals: refusals, skipped: skipped, orderNext: orderNext,
            wait: wait, collisions: collisions, running: running.count, workerLimit: limit, tier: tier,
            tierOverride: override.tier, remoteCIOverride: remoteCIOverride, worker: worker, review: "-")
        preview.review = DispatchPreview.digest(preview, item: item)
        return preview
    }

    /// Starts the item a review showed, once the review still holds (S-139): the row is read again
    /// with its revision, the policy judged again, and any difference from `review` starts nothing.
    /// Then the start is the dispatcher's own, by hand on the named account or chosen by Dispatch.
    /// A start already under way holds the item's lease, so a repeated confirmation starts nothing.
    public func confirm(
        item: QueueItem, account: Provider?, review: String, tiers: AccountTiers? = nil,
        overridingRemoteCI: Bool = false
    ) async throws -> DispatchResult {
        let current = try await preview(item: item, account: account, tiers: tiers)
        guard current.review == review else { return .refused([.changedSinceReview]) }
        guard let account else { return try await dispatch(item: item) }
        if let tiers {
            switch try await Tiers.dispatchByHand(
                item, to: account, through: self, tiers: tiers, overridingRemoteCI: overridingRemoteCI
            ) {
            case .asked(let result): return result
            case .refused(let refusal): return .refused([.worker(refusal.description)])
            }
        }
        return try await dispatch(item: item, account: account, reason: .byHand, overridingRemoteCI: overridingRemoteCI)
    }

    /// The worker the account's routing would launch for `item`, exactly as a launch chooses it;
    /// `cliDefault` when the account has no routing settings and nothing locks the item's default.
    func plannedWorker(for item: QueueItem, on adapter: any AgentAdapter) async throws -> DispatchPreview.Worker {
        guard let launch = try await workerLaunch(
            provider: adapter.provider, version: adapter.cliVersion, item: item.id, repository: item.repository,
            row: item, fresh: true, at: clock.now)
        else { return DispatchPreview.Worker(cliDefault: true, cliVersion: adapter.cliVersion) }
        let choice = launch.inputs.choice
        return DispatchPreview.Worker(
            cliDefault: false, model: choice.model, effort: choice.effort, units: choice.units, factor: choice.factor,
            route: choice.model == nil ? launch.reason : choice.reason.rawValue, effortFallback: choice.effortFallback,
            price: choice.model.flatMap { launch.inputs.policy.prices?[$0] }, cliVersion: adapter.cliVersion)
    }

    /// The routing a launch on `provider` applies, or nil when it keeps the CLI's own default:
    /// accounts with no routing settings, unless the item's default is locked or it is a repair.
    func workerLaunch(
        provider: Provider, version: String?, item: String, repository: String, row: QueueItem?, fresh: Bool,
        at date: Date, finishing: Bool = false
    ) async throws -> WorkerLaunch? {
        let settings = try await store.workerSettings()
        let locked = try await store.lockedDefault(repository: repository, item: item)
        let history = try await store.outcomes(item: item)
        let repair = history.contains {
            ($0.repository == repository || $0.repository == nil) && ($0.step == .repair || $0.step == .failedLanding)
        }
        // Legacy accounts without routing settings keep the CLI's own default.
        // Never let removing settings or switching providers bypass a failed attempt.
        guard locked || settings.accounts[provider.rawValue] != nil || (repair && !settings.accounts.isEmpty) else {
            return nil
        }
        return WorkerLaunch(
            provider: provider, version: version, policy: settings[provider].policy, item: row,
            locked: locked || repair, fresh: fresh, at: date, finishing: finishing)
    }
}
