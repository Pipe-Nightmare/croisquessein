import Foundation

public struct WorkerInputs: Codable, Equatable, Sendable {
    public let policy: WorkerPolicy
    public let request: WorkerPolicy.Request
    public let choice: WorkerPolicy.Choice

    public init(policy: WorkerPolicy, request: WorkerPolicy.Request, at date: Date) {
        self.policy = policy
        self.request = request
        self.choice = policy.resolve(request, at: date)
    }
}

/// What one decision was made from (S-75; SPEC.md, Metrics and config versioning → Replay): the
/// queue's order with each row's eligibility and skip reasons (S-40), each account's eligibility
/// with every reason and the ledger figures behind it (S-28), and the value of every setting the
/// decision read: each account's reserve and pacing, the cost order (S-37) and the tiers each
/// account takes. The values themselves, never a digest, so a replay (S-76) can judge the decision
/// again under changed settings. Recording them changes nothing about how a decision is made.
///
/// `version` lets a later change still read records written now: a field added later decodes as
/// absent from an older record, and the version says which fields a record could hold.
public struct DecisionInputs: Codable, Equatable, Sendable {
    /// The version records are written at now.
    public static let currentVersion = 1
    /// What a decision stored without inputs reads: one logged before S-75.
    public static let notRecorded = "inputs not recorded"

    /// Who chose: Dispatch's chooser, or the user (a drop on an account, a tier change, a park).
    public enum Mode: String, Codable, Sendable {
        case automatic
        case byHand = "by hand"
    }

    public var version: Int
    public var mode: Mode
    public var item: ItemInputs
    /// The queue as the decision read it; nil when it read none (no work source was given).
    public var queue: QueueInputs?
    /// The departure from the order the dispatch made, with its logged reason; nil when the item
    /// was the order's own next row, or no order was read.
    public var departure: OrderDeparture?
    /// Every account as the decision judged it, in `Provider.allCases` order. Empty for a change by
    /// hand to the item itself, which reads no account.
    public var accounts: [AccountInputs]
    /// The settings the decision read; nil for a change by hand to the item itself, which reads none.
    public var settings: SettingsInputs?
    /// Uses the enclosing decision's account and instant. Older decisions have no model evidence.
    public var worker: WorkerInputs?

    public init(
        version: Int = DecisionInputs.currentVersion, mode: Mode, item: ItemInputs, queue: QueueInputs? = nil,
        departure: OrderDeparture? = nil, accounts: [AccountInputs] = [], settings: SettingsInputs? = nil
    ) {
        self.version = version
        self.mode = mode
        self.item = item
        self.queue = queue
        self.departure = departure
        self.accounts = accounts
        self.settings = settings
    }

    /// `provider`'s inputs, or nil when the decision judged no account.
    public func account(_ provider: Provider) -> AccountInputs? {
        accounts.first { $0.provider == provider }
    }

    private enum CodingKeys: String, CodingKey {
        case version, mode, item, queue, departure, accounts, settings
        case worker
    }

    /// A record without a version is version 1's; a missing list reads empty.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        mode = try container.decode(Mode.self, forKey: .mode)
        item = try container.decode(ItemInputs.self, forKey: .item)
        queue = try container.decodeIfPresent(QueueInputs.self, forKey: .queue)
        departure = try container.decodeIfPresent(OrderDeparture.self, forKey: .departure)
        accounts = try container.decodeIfPresent([AccountInputs].self, forKey: .accounts) ?? []
        settings = try container.decodeIfPresent(SettingsInputs.self, forKey: .settings)
        worker = try container.decodeIfPresent(WorkerInputs.self, forKey: .worker)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(mode, forKey: .mode)
        try container.encode(item, forKey: .item)
        try container.encodeIfPresent(queue, forKey: .queue)
        try container.encodeIfPresent(departure, forKey: .departure)
        try container.encode(accounts, forKey: .accounts)
        try container.encodeIfPresent(settings, forKey: .settings)
        try container.encodeIfPresent(worker, forKey: .worker)
    }

    /// The inputs as stored: sorted keys, ISO 8601 times.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decoded(_ data: Data) throws -> DecisionInputs {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DecisionInputs.self, from: data)
    }
}

/// The item a decision was about, as it was judged.
public struct ItemInputs: Codable, Equatable, Sendable {
    public var id: String
    /// Its tier, with any tier set by hand applied; nil when untiered.
    public var tier: Int?
    /// The tier set by hand (S-37), or nil when the work source's stands.
    public var tierByHand: Int?
    /// Whether it was parked by hand (S-37).
    public var parked: Bool
    /// Its class as the work source gave it, which S-60 compares sessions by; nil in a record
    /// written before S-60, or for a decision that read no queue row.
    public var itemClass: QueueItem.ItemClass?
    public var size: QueueItem.Size?

    public init(
        id: String, tier: Int?, tierByHand: Int? = nil, parked: Bool = false, itemClass: QueueItem.ItemClass? = nil,
        size: QueueItem.Size? = nil
    ) {
        self.id = id
        self.tier = tier
        self.tierByHand = tierByHand
        self.parked = parked
        self.itemClass = itemClass
        self.size = size
    }

    /// `item` (as judged, its override applied) with its `override`.
    public init(_ item: QueueItem, override: ItemOverride) {
        self.init(
            id: item.id, tier: ItemInputs.number(item.tier), tierByHand: override.tier, parked: override.parked,
            itemClass: item.itemClass, size: item.size)
    }

    static func number(_ tier: QueueItem.Tier) -> Int? {
        if case .tier(let number) = tier { return number }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, tier, tierByHand, parked, size
        case itemClass = "class"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        tier = try container.decodeIfPresent(Int.self, forKey: .tier)
        tierByHand = try container.decodeIfPresent(Int.self, forKey: .tierByHand)
        parked = try container.decodeIfPresent(Bool.self, forKey: .parked) ?? false
        itemClass = try container.decodeIfPresent(QueueItem.ItemClass.self, forKey: .itemClass)
        size = try container.decodeIfPresent(QueueItem.Size.self, forKey: .size)
    }
}

/// The queue's order as a decision read it (S-40): every row in rank order, each eligible or with
/// every reason it was skipped, and the row the order gave next.
public struct QueueInputs: Codable, Equatable, Sendable {
    /// The slice version the queue named as current, or nil when it named none.
    public var currentVersion: String?
    /// The row the order gave next, or nil when none was eligible.
    public var next: String?
    public var rows: [QueueRowInputs]

    public init(currentVersion: String?, next: String?, rows: [QueueRowInputs]) {
        self.currentVersion = currentVersion
        self.next = next
        self.rows = rows
    }

    /// The queue `state` as read, under the order it holds or, before one is decided, the order over
    /// its rows, as the dispatcher checks a dispatch against.
    public init(_ state: QueueState) {
        let order = state.order ?? Order.decide(state.items, currentVersion: state.currentVersion)
        self.init(
            currentVersion: state.currentVersion, next: order.next?.id,
            rows: QueueItem.ranked(state.items).map { item in
                QueueRowInputs(
                    id: item.id, tier: ItemInputs.number(item.tier), eligible: order.eligible.contains(item.id),
                    skipReasons: order.skip(item.id)?.reasons ?? [])
            })
    }

    private enum CodingKeys: String, CodingKey {
        case currentVersion, next, rows
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        currentVersion = try container.decodeIfPresent(String.self, forKey: .currentVersion)
        next = try container.decodeIfPresent(String.self, forKey: .next)
        rows = try container.decodeIfPresent([QueueRowInputs].self, forKey: .rows) ?? []
    }
}

/// One queue row as the order judged it.
public struct QueueRowInputs: Codable, Equatable, Sendable {
    public var id: String
    /// Its tier as the work source gave it; nil when untiered.
    public var tier: Int?
    public var eligible: Bool
    /// Every reason it was skipped; empty when eligible.
    public var skipReasons: [SkipReason]

    public init(id: String, tier: Int?, eligible: Bool, skipReasons: [SkipReason] = []) {
        self.id = id
        self.tier = tier
        self.eligible = eligible
        self.skipReasons = skipReasons
    }

    private enum CodingKeys: String, CodingKey {
        case id, tier, eligible, skipReasons
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        tier = try container.decodeIfPresent(Int.self, forKey: .tier)
        eligible = try container.decode(Bool.self, forKey: .eligible)
        skipReasons = try container.decodeIfPresent([SkipReason].self, forKey: .skipReasons) ?? []
    }
}

/// One account as a decision judged it: every reason it may not take new work (S-28: its pause,
/// canary, cooldown, reserve and pacing), and the ledger figures those were judged from.
public struct AccountInputs: Codable, Equatable, Sendable {
    public var provider: Provider
    /// Every reason it may not take new work; empty when it may.
    public var refusals: [WorkRefusal]
    /// Each window's figure, with its source, reset and time seen, or "no data".
    public var windows: [UsageWindowReading]
    /// Its cooldown after a limit error (S-27), or nil.
    public var cooldown: Cooldown?
    /// The earliest reset ahead among its windows (S-30), or nil when none is known.
    public var nextReset: Date?
    public var sizing: SizeAssessment?

    public init(
        provider: Provider, refusals: [WorkRefusal], windows: [UsageWindowReading], cooldown: Cooldown? = nil,
        nextReset: Date? = nil, sizing: SizeAssessment? = nil
    ) {
        self.provider = provider
        self.refusals = refusals
        self.windows = windows
        self.cooldown = cooldown
        self.nextReset = nextReset
        self.sizing = sizing
    }

    /// The account the chooser judged.
    public init(_ candidate: AccountCandidate) {
        self.init(
            provider: candidate.provider, refusals: candidate.eligibility.refusals, windows: candidate.usage.windows,
            cooldown: candidate.usage.cooldown, nextReset: candidate.usage.nextReset, sizing: candidate.sizing)
    }

    public var eligibility: Eligibility { Eligibility(refusals) }

    private enum CodingKeys: String, CodingKey {
        case provider, eligibility, refusals, windows, cooldown, nextReset, sizing
    }

    /// `eligibility` is written for a reader of the record and never read: it comes from `refusals`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try container.decode(Provider.self, forKey: .provider)
        refusals = try container.decodeIfPresent([WorkRefusal].self, forKey: .refusals) ?? []
        windows = try container.decodeIfPresent([UsageWindowReading].self, forKey: .windows) ?? []
        cooldown = try container.decodeIfPresent(Cooldown.self, forKey: .cooldown)
        nextReset = try container.decodeIfPresent(String.self, forKey: .nextReset).map {
            try ISO8601Text.date($0, key: CodingKeys.nextReset, in: container)
        }
        sizing = try container.decodeIfPresent(SizeAssessment.self, forKey: .sizing)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(provider, forKey: .provider)
        try container.encode(eligibility.description, forKey: .eligibility)
        try container.encode(refusals, forKey: .refusals)
        try container.encode(windows, forKey: .windows)
        try container.encodeIfPresent(cooldown, forKey: .cooldown)
        try container.encodeIfPresent(nextReset.map(ISO8601Text.text), forKey: .nextReset)
        try container.encodeIfPresent(sizing, forKey: .sizing)
    }
}

/// The value of every setting a decision read: each account's rule (its reserve and weekly pacing,
/// S-28), the cost order (S-37) and the tiers each account takes.
public struct SettingsInputs: Codable, Equatable, Sendable {
    public var accountRules: AccountRules
    public var accountOrder: AccountOrder
    /// Each account's allowed tiers, in `Provider.allCases` order.
    public var tierRules: [TierRule]

    public init(accountRules: AccountRules, accountOrder: AccountOrder, tierRules: [TierRule]) {
        self.accountRules = accountRules
        self.accountOrder = accountOrder
        self.tierRules = tierRules
    }

    /// The tier rules `allowsTier` gives, for every tier from 1 to 3.
    public static func tierRules(_ allowsTier: (Provider, Int) -> Bool) -> [TierRule] {
        Provider.allCases.map { provider in
            TierRule(provider: provider, tiers: QueueItem.Tier.allowed.filter { allowsTier(provider, $0) })
        }
    }

    private enum CodingKeys: String, CodingKey {
        case accountRules, accountOrder, tierRules
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accountRules = try container.decodeIfPresent(AccountRules.self, forKey: .accountRules) ?? AccountRules()
        accountOrder = try container.decodeIfPresent(AccountOrder.self, forKey: .accountOrder) ?? .standard
        tierRules = try container.decodeIfPresent([TierRule].self, forKey: .tierRules) ?? []
    }
}

/// The tiers one account takes.
public struct TierRule: Codable, Equatable, Sendable {
    public var provider: Provider
    public var tiers: [Int]

    public init(provider: Provider, tiers: [Int]) {
        self.provider = provider
        self.tiers = tiers
    }
}
