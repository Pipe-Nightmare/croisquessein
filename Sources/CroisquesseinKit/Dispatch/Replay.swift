import Foundation

/// Changes are relative to each decision's settings. An omitted account, rule field or tier
/// rule keeps the recorded value. Sizing stays as recorded because the session history and
/// capacity profiles that produced the assessment are not part of the decision log.
///
/// Encodable since S-151, so Activity can send the same changes to the background service; a
/// reserve outside 0 to 100 is refused when built (`reserve(_:for:)`) or read.
public struct ReplaySettings: Codable, Equatable, Sendable {
    /// Why an alternative cannot be replayed: it is refused rather than compared.
    public enum Invalid: Error, Equatable, CustomStringConvertible {
        case reserve(Int)

        public var description: String {
            switch self {
            case .reserve(let percent): "reserve must be between 0 and 100, not \(percent)"
            }
        }
    }

    private struct UsageChange: Codable, Equatable, Sendable {
        var reservePercent: Int?
        var weeklyPacing: Bool?

        private enum CodingKeys: String, CodingKey { case reservePercent, weeklyPacing }

        init(reservePercent: Int? = nil, weeklyPacing: Bool? = nil) {
            self.reservePercent = reservePercent
            self.weeklyPacing = weeklyPacing
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            reservePercent = try values.decodeIfPresent(Int.self, forKey: .reservePercent)
            weeklyPacing = try values.decodeIfPresent(Bool.self, forKey: .weeklyPacing)
            if let reservePercent, !(0...100).contains(reservePercent) {
                throw DecodingError.dataCorruptedError(
                    forKey: .reservePercent, in: values, debugDescription: "reserve must be between 0 and 100")
            }
        }
    }

    private var accountRules: [String: UsageChange]?
    private var accountOrder: AccountOrder?
    private var tierRules: [TierRule]?
    fileprivate var removeAllowance: [Provider]?

    /// No change: every decision is judged again under its own recorded settings.
    public init() {}

    /// Only `provider`'s reserve changed, to `percent`; everything else as recorded (S-151).
    public static func reserve(_ percent: Int, for provider: Provider) throws -> ReplaySettings {
        guard (0...100).contains(percent) else { throw Invalid.reserve(percent) }
        var settings = ReplaySettings()
        settings.accountRules = [provider.rawValue: UsageChange(reservePercent: percent)]
        return settings
    }

    /// Whether nothing is changed, so a replay reproduces the recorded choices.
    public var isRecorded: Bool { self == ReplaySettings() }

    private enum CodingKeys: String, CodingKey { case accountRules, accountOrder, tierRules, removeAllowance }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        accountRules = try values.decodeIfPresent([String: UsageChange].self, forKey: .accountRules)
        accountOrder = try values.decodeIfPresent(AccountOrder.self, forKey: .accountOrder)
        tierRules = try values.decodeIfPresent([TierRule].self, forKey: .tierRules)
        removeAllowance = try values.decodeIfPresent([Provider].self, forKey: .removeAllowance)
        if let accountRules, accountRules.keys.contains(where: { Provider(rawValue: $0) == nil }) {
            throw DecodingError.dataCorruptedError(
                forKey: .accountRules, in: values, debugDescription: "account rules must name claude-code or codex")
        }
        if let accountOrder, accountOrder.places.values.contains(where: { $0 < 1 || $0 == Int.max }) {
            throw DecodingError.dataCorruptedError(
                forKey: .accountOrder, in: values, debugDescription: "cost places must be positive and below Int.max")
        }
        if let tierRules, Set(tierRules.map(\.provider)).count != tierRules.count
            || tierRules.contains(where: { $0.tiers.contains { !QueueItem.Tier.allowed.contains($0) } }) {
            throw DecodingError.dataCorruptedError(
                forKey: .tierRules, in: values, debugDescription: "give one rule per account, with tiers from 1 to 3")
        }
    }

    fileprivate func applying(to original: SettingsInputs) -> SettingsInputs {
        var settings = original
        for provider in Provider.allCases {
            if let change = accountRules?[provider.rawValue] {
                var rule = settings.accountRules[provider]
                rule.reservePercent = change.reservePercent ?? rule.reservePercent
                rule.weeklyPacing = change.weeklyPacing ?? rule.weeklyPacing
                settings.accountRules[provider] = rule
            }
        }
        settings.accountOrder = accountOrder ?? original.accountOrder
        settings.tierRules = original.tierRules.map { recorded in
            tierRules?.first { $0.provider == recorded.provider } ?? recorded
        }
        return settings
    }
}

/// Decodable since S-151: the background service answers Activity's replay with it.
public struct ReplayReport: Codable, Equatable, Sendable {
    public let header: String
    public let decisions: [ReplayEntry]

    public init(header: String, decisions: [ReplayEntry]) {
        self.header = header
        self.decisions = decisions
    }
}

public struct ReplayEntry: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case unchanged
        case changed
        case notReplayable = "not replayable"
    }

    public struct Choice: Codable, Equatable, Sendable {
        public let kind: Decision.Kind
        public let account: Provider?
        public let reason: String
        public fileprivate(set) var worker: WorkerPolicy.Choice?
    }

    /// The original choice, reason and inputs, including the recorded queue order.
    public let recorded: Decision
    public let status: Status
    public let replayed: Choice?
    public let detail: String?

    public var line: String {
        if let worker = replayed?.worker, let original = recorded.inputs?.worker {
            return "\(recorded.item): worker changed at policy revision \(original.policy.revision)\n  Old: \(original.choice.summary)\n  New: \(worker.summary)"
        }
        return switch status {
        case .unchanged: "\(recorded.item): unchanged"
        case .changed:
            "\(recorded.item): changed from \(recorded.account?.displayName ?? "wait") to "
                + "\(replayed?.account?.displayName ?? "wait")\n  Old: \(recorded.reason)\n  New: \(replayed?.reason ?? "")"
        case .notReplayable: "\(recorded.item): not replayable (\(detail ?? ""))"
        }
    }
}

/// Replays account choices with no store, clock, queue source or process runner.
public enum Replay {
    /// A saved run directory (S-42), or a JSON export containing its `decisions` array.
    public static func readRun(at url: URL) throws -> [Decision] {
        if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            return try DecisionLog.read(runFolder: url)
        }
        struct SavedRun: Decodable { let decisions: [Decision] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SavedRun.self, from: Data(contentsOf: url)).decisions
    }

    public static func compare(_ decisions: [Decision], settings: ReplaySettings = ReplaySettings()) -> ReplayReport {
        ReplayReport(
            header: "Each decision uses its own recorded inputs, including queue order and sizing. "
                + "Changes are not carried forward to later decisions. Replay launches nothing.",
            decisions: decisions.map { compare($0, settings: settings) })
    }

    public static func encode(_ report: ReplayReport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(report)
    }

    private static func compare(_ decision: Decision, settings: ReplaySettings) -> ReplayEntry {
        func unavailable(_ reason: String) -> ReplayEntry {
            ReplayEntry(recorded: decision, status: .notReplayable, replayed: nil, detail: reason)
        }

        guard let inputs = decision.inputs else { return unavailable(DecisionInputs.notRecorded) }
        guard inputs.version == DecisionInputs.currentVersion else {
            return unavailable("input version \(inputs.version) is unsupported")
        }
        guard decision.kind == .dispatch || decision.kind == .wait, inputs.mode == .automatic else {
            return unavailable("not an automatic account choice")
        }
        guard let original = inputs.settings else { return unavailable("account settings not recorded") }
        let providers = Set(Provider.allCases)
        guard inputs.accounts.count == providers.count, Set(inputs.accounts.map(\.provider)) == providers,
              original.tierRules.count == providers.count, Set(original.tierRules.map(\.provider)) == providers else {
            return unavailable("accounts or tier rules incompletely recorded")
        }

        let unchanged = ReplayEntry(recorded: decision, status: .unchanged, replayed: nil, detail: nil)
        let changedSettings = settings.applying(to: original)
        let removeAllowance = decision.account.map { settings.removeAllowance?.contains($0) == true } ?? false
        guard changedSettings != original || removeAllowance else { return unchanged }

        let oldPick = pick(at: decision.at, inputs: inputs, original: original, settings: original)
        guard oldPick.chosen == decision.account else {
            return unavailable("saved inputs do not reproduce the recorded account choice")
        }
        let newPick = pick(at: decision.at, inputs: inputs, original: original, settings: changedSettings)
        if newPick.chosen == oldPick.chosen && newPick.wait == oldPick.wait {
            guard removeAllowance else { return unchanged }
            guard let worker = inputs.worker else { return unavailable("worker policy not recorded") }
            guard worker.policy.resolve(worker.request, at: decision.at) == worker.choice else {
                return unavailable("saved inputs do not reproduce the worker choice")
            }
            var policy = worker.policy
            policy.allowance = nil
            let result = policy.resolve(worker.request, at: decision.at)
            guard result != worker.choice else { return unchanged }
            let choice = ReplayEntry.Choice(kind: decision.kind, account: decision.account,
                                            reason: result.summary, worker: result)
            return ReplayEntry(recorded: decision, status: .changed, replayed: choice, detail: nil)
        }

        let choice = ReplayEntry.Choice(
            kind: newPick.chosen == nil ? .wait : .dispatch, account: newPick.chosen, reason: newPick.reason)
        return ReplayEntry(recorded: decision, status: .changed, replayed: choice, detail: nil)
    }

    private static func pick(
        at date: Date, inputs: DecisionInputs, original: SettingsInputs, settings: SettingsInputs
    ) -> AccountPick {
        let candidates = inputs.accounts.map { account in
            let windows = account.windows.compactMap { reading in
                reading.usedPercent.map {
                    UsageWindow(kind: reading.kind, usedPercent: $0, resetsAt: reading.resetsAt)
                }
            }
            // Eligibility and cost ranking use the figures and reset times. The original readings
            // (including sources and observation times) remain intact in the report.
            let usage = AccountUsage(
                provider: account.provider,
                snapshot: UsageSnapshot(provider: account.provider, source: .reported, observedAt: date, windows: windows),
                cooldown: account.cooldown, nextReset: account.nextReset)
            let eligibility = adjustedEligibility(
                account, usage: usage, original: original.accountRules[account.provider],
                changed: settings.accountRules[account.provider], at: date)
            return AccountCandidate(provider: account.provider, eligibility: eligibility, usage: usage, sizing: account.sizing)
        }
        let tier = inputs.item.tier.map(QueueItem.Tier.tier) ?? .untiered
        return AccountChooser.choose(
            tier: AccountChooser.tier(tier), candidates: candidates, order: settings.accountOrder,
            allowsTier: { provider, tier in
                settings.tierRules.first { $0.provider == provider }?.tiers.contains(tier) == true
            },
            logUnknownBudget: inputs.item.size != nil, at: date)
    }

    private static func adjustedEligibility(
        _ account: AccountInputs, usage: AccountUsage, original: AccountRule, changed: AccountRule, at date: Date
    ) -> Eligibility {
        guard changed != original else { return account.eligibility }

        func isReserve(_ refusal: WorkRefusal) -> Bool {
            if case .reserve = refusal { return true }
            return false
        }
        func isPacing(_ refusal: WorkRefusal) -> Bool {
            if case .pacing = refusal { return true }
            return false
        }
        let fixed = account.refusals.filter { !isReserve($0) && !isPacing($0) }
        let updated = Eligibility.usage(usage, rule: changed, at: date).refusals
        let reserve = changed.reservePercent == original.reservePercent ? account.refusals : updated
        let pacing = changed.weeklyPacing == original.weeklyPacing ? account.refusals : updated
        return Eligibility(fixed + reserve.filter(isReserve) + pacing.filter(isPacing))
    }
}
