import Foundation

/// One failure of an item at a tier, as the store keeps it (S-48).
public struct TierFailure: Equatable, Sendable {
    public var item: String
    public var repository: String
    public var tier: Int
    public var reason: String
    public var at: Date

    public init(item: String, repository: String, tier: Int, reason: String, at: Date) {
        self.item = item
        self.repository = repository
        self.tier = tier
        self.reason = reason
        self.at = Date(timeIntervalSince1970: at.timeIntervalSince1970.rounded(.down))
    }
}

/// What a second failure at one tier did (S-48).
public enum Escalation: Equatable, Sendable {
    /// The item moved up a tier, stored as its tier override; `decision` is the logged tier change.
    case movedUp(from: Int, to: Int, decision: Decision)
    /// At tier 3 it cannot move up: it is parked for the inbox (S-51) with S-23's parks.
    case parked(ParkedItem, decision: Decision)
}

/// Why a dispatch by hand did not start: the account does not allow the item's tier, and the tier
/// rule was not overridden.
public struct TierRefusal: Error, Equatable, Sendable, CustomStringConvertible {
    public var account: Provider
    public var tier: Int
    /// The tiers the account allows.
    public var allowed: [Int]

    /// `Codex allows tier 1, not tier 2`.
    public var rule: String {
        let allows = allowed.isEmpty ? "no tier" : "tier " + allowed.map(String.init).joined(separator: ", ")
        return "\(account.displayName) allows \(allows), not tier \(tier)"
    }

    public var description: String { "\(rule); dispatching it there overrides the tier rule" }
}

/// What a dispatch by hand under the tier rule did.
public enum HandDispatch: Sendable {
    /// The account does not allow the item's tier; nothing was started or logged.
    case refused(TierRefusal)
    /// The dispatcher was asked, as a drop asks it; its decision names any override.
    case asked(DispatchResult)

    public var result: DispatchResult? {
        if case .asked(let result) = self { return result }
        return nil
    }
}

/// Complexity tiers (SPEC.md, Complexity tiers; S-48): which accounts may take an item, and moving an
/// item up a tier after it fails twice at one. An untiered item is tier 2. Each account's allowed
/// tiers are `AccountTiers`; a tier set by hand (S-37) and an escalation are the same stored
/// override, and each is logged as a tier change.
public enum Tiers {
    /// Failures at one tier that move an item up.
    public static let failuresToMoveUp = 2
    /// The highest tier; an item failing twice there is parked instead.
    public static let highest = QueueItem.Tier.allowed.upperBound
    /// The reason a tier-3 item failing twice is parked with.
    public static let parkReason = "failed twice at tier 3"

    /// The tier `item` is judged at: its own, or 2 when it has none.
    public static func tier(_ item: QueueItem) -> Int {
        AccountChooser.tier(item.tier)
    }

    /// `item` with no tier read as tier 2, so every reader downstream sees the tier it is judged at.
    public static func judged(_ item: QueueItem) -> QueueItem {
        var judged = item
        judged.tier = .tier(tier(item))
        return judged
    }

    /// The chooser's tier rule for a dispatcher (`Dispatcher.allowsTier`).
    public static func rule(_ tiers: AccountTiers) -> @Sendable (Provider, Int) -> Bool {
        { provider, tier in tiers.allows(provider, tier) }
    }

    /// Records that `item` failed, for `reason`, at the tier it ran at (its override applied). At the
    /// second failure at that tier it moves up one, stored as its tier override and logged with both
    /// failures as the reason; at tier 3 it is parked for the inbox instead, and logged. Nil when
    /// this failure moves nothing.
    @discardableResult
    public static func recordFailure(
        _ item: QueueItem, reason: String, store: Store, log: DecisionLog, at date: Date
    ) async throws -> Escalation? {
        let override = try await store.itemOverride(item: item.id, repository: item.repository)
        let tier = tier(override.applied(to: item))
        try await store.recordTierFailure(
            TierFailure(item: item.id, repository: item.repository, tier: tier, reason: reason, at: date))
        let failures = try await store.tierFailures(item: item.id, repository: item.repository, tier: tier)
        guard failures.count >= failuresToMoveUp else { return nil }
        let both = failures.suffix(failuresToMoveUp).enumerated()
            .map { "failure \($0.offset + 1) at tier \(tier): \($0.element.reason)" }
            .joined(separator: "; ")
        if tier < highest {
            try await store.setItemOverride(
                ItemOverride(tier: tier + 1, parked: override.parked), item: item.id, repository: item.repository,
                at: date)
            let decision = try await log.record(Decision(
                at: date, run: log.run, item: item.id, repository: item.repository, kind: .tierChange, account: nil,
                reason: "escalated from tier \(tier) to tier \(tier + 1) after two failures at tier \(tier): \(both)"))
            return .movedUp(from: tier, to: tier + 1, decision: decision)
        }
        let parked = ParkedItem(item: item.id, reason: parkReason, detail: both, parkedAt: date)
        try await store.park(parked)
        let decision = try await log.record(Decision(
            at: date, run: log.run, item: item.id, repository: item.repository, kind: .park, account: nil,
            reason: "parked for the inbox, as tier 3 cannot move up: \(both)"))
        return .parked(parked, decision: decision)
    }

    /// Dispatches `item` by hand to `account` under the tier rule: an account that does not allow the
    /// item's tier (its override applied) refuses it unless `overridingTierRule`, and an overriding
    /// dispatch says so in its logged reason.
    public static func dispatchByHand(
        _ item: QueueItem, to account: Provider, through dispatcher: Dispatcher, tiers: AccountTiers,
        overridingTierRule: Bool = false, overridingRemoteCI: Bool = false
    ) async throws -> HandDispatch {
        let override = try await dispatcher.store.itemOverride(item: item.id, repository: item.repository)
        let tier = tier(override.applied(to: item))
        guard !tiers.allows(account, tier) else {
            return .asked(try await dispatcher.dispatch(
                item: item, account: account, reason: .byHand, overridingRemoteCI: overridingRemoteCI))
        }
        let refusal = TierRefusal(account: account, tier: tier, allowed: tiers.tiers(account).sorted())
        guard overridingTierRule else { return .refused(refusal) }
        let reason = DispatchReason("\(DispatchReason.byHand.text), overriding the tier rule: \(refusal.rule)")
        return .asked(try await dispatcher.dispatch(
            item: item, account: account, reason: reason, overridingRemoteCI: overridingRemoteCI))
    }
}

// MARK: - Store

extension Store {
    /// Each account's allowed tiers, or `AccountTiers.standard` until set.
    public func accountTiers() throws -> AccountTiers {
        guard let text = try setting(AccountTiers.settingKey) else { return .standard }
        return try JSONDecoder().decode(AccountTiers.self, from: Data(text.utf8))
    }

    public func setAccountTiers(_ tiers: AccountTiers) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(tiers), as: UTF8.self), for: AccountTiers.settingKey)
    }

    /// Stores one failure of an item at a tier.
    public func recordTierFailure(_ failure: TierFailure) throws {
        try open().query(
            "INSERT INTO tier_failures (repository, item, tier, reason, at) VALUES (?, ?, ?, ?, ?)",
            [
                .text(failure.repository), .text(failure.item), .integer(Int64(failure.tier)), .text(failure.reason),
                .integer(Int64(failure.at.timeIntervalSince1970.rounded(.down))),
            ])
    }

    /// The item's failures in `repository`, oldest first, at `tier` or at every tier.
    public func tierFailures(item: String, repository: String, tier: Int? = nil) throws -> [TierFailure] {
        let select = "SELECT item, repository, tier, reason, at FROM tier_failures WHERE repository = ? AND item = ?"
        let rows = if let tier {
            try open().query(select + " AND tier = ? ORDER BY id", [.text(repository), .text(item), .integer(Int64(tier))])
        } else {
            try open().query(select + " ORDER BY id", [.text(repository), .text(item)])
        }
        return rows.compactMap { row in
            guard row.count == 5, case .text(let item) = row[0], case .text(let repository) = row[1],
                  case .integer(let tier) = row[2], case .text(let reason) = row[3], case .integer(let at) = row[4]
            else { return nil }
            return TierFailure(
                item: item, repository: repository, tier: Int(tier), reason: reason,
                at: Date(timeIntervalSince1970: TimeInterval(at)))
        }
    }
}
