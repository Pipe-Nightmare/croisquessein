import Foundation

/// Settings → Account order: each account's place in the cost order, 1 the cheapest ([D-08](DECISIONS.md)).
/// Two accounts may share a place; the tie goes to the one with more of its tightest window left.
/// Stored as JSON under `dispatch.accountOrder`, keyed by provider.
public struct AccountOrder: Codable, Equatable, Sendable {
    /// The `settings` key the order is stored under.
    public static let settingKey = "dispatch.accountOrder"

    /// Each account's place, from 1. An account with none is last.
    public var places: [Provider: Int]

    /// Codex first and Claude Code second, as SPEC's example spends Codex on tier-1 work and keeps
    /// Claude Code for tier 3, until the user sets an order.
    public static let standard = AccountOrder(places: [.codex: 1, .claudeCode: 2])

    public init(places: [Provider: Int]) {
        self.places = places
    }

    /// `provider`'s place, or one after the last place when it has none.
    public func place(_ provider: Provider) -> Int {
        places[provider] ?? (places.values.max() ?? 0) + 1
    }

    public subscript(provider: Provider) -> Int {
        get { place(provider) }
        set { places[provider] = max(1, newValue) }
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ provider: Provider) { stringValue = provider.rawValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// `{"claude-code": 2, "codex": 1}`; an unknown provider is ignored.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        var places: [Provider: Int] = [:]
        for provider in Provider.allCases {
            if let place = try container.decodeIfPresent(Int.self, forKey: Key(provider)) { places[provider] = place }
        }
        self.places = places
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for provider in Provider.allCases {
            if let place = places[provider] { try container.encode(place, forKey: Key(provider)) }
        }
    }
}

/// One account as the chooser judges it: every reason it may not take new work (S-28) and its usage.
public struct AccountCandidate: Equatable, Sendable {
    public var provider: Provider
    public var eligibility: Eligibility
    public var usage: AccountUsage
    public var sizing: SizeAssessment?

    public init(provider: Provider, eligibility: Eligibility, usage: AccountUsage, sizing: SizeAssessment? = nil) {
        self.provider = provider
        self.eligibility = eligibility
        self.usage = usage
        self.sizing = sizing
    }
}

/// An account the chooser did not pick, and why.
public struct PassedOver: Equatable, Sendable, CustomStringConvertible {
    public var provider: Provider
    public var reason: String

    public var description: String { "\(provider.displayName) passed over: \(reason)" }
}

/// The chooser's answer for one item: the account it goes to, or what it waits for, with every
/// other account's reason, ready for the decision log.
public struct AccountPick: Equatable, Sendable {
    /// The tier judged: the item's, or 2 when it has none.
    public var tier: Int
    /// The account picked; nil when none may take the item.
    public var chosen: Provider?
    /// Every other account, in `Provider.allCases` order, with why it was not picked.
    public var passedOver: [PassedOver]
    /// What the item waits for when no account may take it (S-30); nil when one was picked.
    public var wait: ItemWait?
    var sizingReason: String?

    /// The decision's reason, like SPEC's example: `tier 1, cheapest eligible in the cost order;
    /// Claude Code passed over: later in the cost order`, or, with no account, `tier 2, no account
    /// may take it; …; held until <time> for codex`.
    public var reason: String {
        let head = chosen == nil ? "tier \(tier), no account may take it" : "tier \(tier), cheapest eligible in the cost order"
        let tail = wait.map { ["\($0)"] } ?? []
        return ([head] + passedOver.map(\.description) + [sizingReason].compactMap { $0 } + tail).joined(separator: "; ")
    }
}

/// Picks the account an item goes to (SPEC.md, Unattended dispatch; [D-08](DECISIONS.md)): among
/// the accounts that may take new work (S-28), allow the item's tier and fit its size (S-49), the first in the user's
/// cost order; a tie in the order goes to the account with the larger share of its tightest window
/// left. With none, the item waits for the earliest reset that frees an account (S-30). The tier
/// rule is the caller's: `Tiers.rule` over each account's `AccountTiers` (S-48), and every tier on
/// every account when none is given. An account that does not allow the tier is passed over with
/// "tier n not allowed" and is not waited for.
public enum AccountChooser {
    /// The tier an item is judged at: its own, or 2 when it has none (SPEC.md, Complexity tiers).
    public static func tier(_ tier: QueueItem.Tier) -> Int {
        if case .tier(let number) = tier { return number }
        return 2
    }

    /// The share of the account's tightest window left, in percent, among the windows with a figure
    /// whose reset is still ahead (or unknown); 100 when none has one, since nothing known is used.
    public static func remaining(_ usage: AccountUsage, at now: Date) -> Double {
        let used = usage.windows.filter { reading in
            reading.hasData && (reading.resetsAt.map { $0 > now } ?? true)
        }.compactMap(\.usedPercent)
        return max(0, 100 - (used.max() ?? 0))
    }

    public static func choose(
        tier: Int, candidates: [AccountCandidate], order: AccountOrder,
        allowsTier: (Provider, Int) -> Bool = { _, _ in true }, logUnknownBudget: Bool = false, at now: Date
    ) -> AccountPick {
        let allowed = candidates.filter { allowsTier($0.provider, tier) }
        let eligible = allowed.filter { $0.eligibility.mayTakeWork && $0.sizing?.fits != false }
        let ranked = eligible.sorted { lhs, rhs in
            let left = (order.place(lhs.provider), -remaining(lhs.usage, at: now), index(lhs.provider))
            let right = (order.place(rhs.provider), -remaining(rhs.usage, at: now), index(rhs.provider))
            return left < right
        }
        let chosen = ranked.first
        var passedOver: [PassedOver] = []
        for candidate in candidates where candidate.provider != chosen?.provider {
            let reason: String
            if !allowsTier(candidate.provider, tier) {
                reason = "tier \(tier) not allowed"
            } else if !candidate.eligibility.mayTakeWork {
                reason = candidate.eligibility.description
            } else if let sizing = candidate.sizing, !sizing.fits {
                reason = "budget does not fit: \(sizing.reason)"
            } else if let chosen, order.place(candidate.provider) == order.place(chosen.provider) {
                reason = "tied in the cost order with \(Ledger.percent(remaining(candidate.usage, at: now))) of its "
                    + "tightest window left, against \(Ledger.percent(remaining(chosen.usage, at: now)))"
            } else {
                reason = "later in the cost order"
            }
            passedOver.append(PassedOver(provider: candidate.provider, reason: reason))
        }
        let wait = chosen == nil ? nextWait(allowed, at: now) : nil
        let sizingReason = chosen?.sizing.flatMap { sizing in
            sizing.remainingTokens != nil || logUnknownBudget ? sizing.reason : nil
        }
        return AccountPick(
            tier: tier, chosen: chosen?.provider, passedOver: passedOver, wait: wait, sizingReason: sizingReason)
    }

    private static func nextWait(_ candidates: [AccountCandidate], at now: Date) -> ItemWait {
        var earliest: (until: Date, account: Provider)?
        for candidate in candidates {
            guard var until = ResetSchedule.release(candidate.eligibility, usage: candidate.usage, at: now) else {
                continue
            }
            if let sizing = candidate.sizing, !sizing.fits {
                guard let reset = sizing.resetsAt else { continue }
                until = max(until, reset)
            }
            if earliest.map({ until < $0.until }) ?? true {
                earliest = (until, candidate.provider)
            }
        }
        guard let earliest else { return .noKnownReset }
        return .held(until: earliest.until, account: earliest.account)
    }

    private static func index(_ provider: Provider) -> Int {
        Provider.allCases.firstIndex(of: provider) ?? Provider.allCases.count
    }
}

// MARK: - Store

extension Store {
    /// Settings → Account order, or `AccountOrder.standard` until the user sets one.
    public func accountOrder() throws -> AccountOrder {
        guard let text = try setting(AccountOrder.settingKey) else { return .standard }
        return try JSONDecoder().decode(AccountOrder.self, from: Data(text.utf8))
    }

    public func setAccountOrder(_ order: AccountOrder) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(order), as: UTF8.self), for: AccountOrder.settingKey)
    }
}
