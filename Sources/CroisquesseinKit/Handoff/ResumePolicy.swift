import Foundation

/// Settings → Runs, the resume part (S-50): how long a stopped item nothing depends on waits for
/// its own account's reset, and how many hand-offs an item may take before it is parked.
public struct ResumeSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under, as JSON.
    public static let settingKey = "runs.resume"
    /// SPEC.md names no wait limit; Croisquessein's own choice, one five-hour window (D-45).
    public static let defaultWaitLimitMinutes = 300
    /// SPEC.md's "after three hand-offs".
    public static let defaultHandoffLimit = 3

    /// The longest an item nothing depends on waits for its own account, in minutes, counted from
    /// when its session stopped.
    public var waitLimitMinutes: Int
    /// The hand-offs an item may take; the one after the last is refused and the item parked.
    public var handoffLimit: Int

    public init(
        waitLimitMinutes: Int = ResumeSettings.defaultWaitLimitMinutes, handoffLimit: Int = ResumeSettings.defaultHandoffLimit
    ) {
        self.waitLimitMinutes = waitLimitMinutes
        self.handoffLimit = handoffLimit
    }

    private enum CodingKeys: String, CodingKey {
        case waitLimitMinutes, handoffLimit
    }

    /// Settings stored before a field existed read it as its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        waitLimitMinutes = try container.decodeIfPresent(Int.self, forKey: .waitLimitMinutes) ?? Self.defaultWaitLimitMinutes
        handoffLimit = try container.decodeIfPresent(Int.self, forKey: .handoffLimit) ?? Self.defaultHandoffLimit
    }

    /// The wait limit, never below zero.
    public var waitLimit: TimeInterval { TimeInterval(max(0, waitLimitMinutes) * 60) }
    /// The hand-off limit, never below zero.
    public var handoffs: Int { max(0, handoffLimit) }
}

/// One account as the resume policy weighs it: whether it may take work now, and its usage, from
/// which `ResetSchedule.release` reads when it may again.
public struct ResumeAccount: Equatable, Sendable {
    public var provider: Provider
    public var eligibility: Eligibility
    public var usage: AccountUsage

    public init(provider: Provider, eligibility: Eligibility, usage: AccountUsage? = nil) {
        self.provider = provider
        self.eligibility = eligibility
        self.usage = usage ?? AccountUsage(provider: provider)
    }

    /// When the account may take work again: now when it may, nil when no known reset clears it.
    func release(at now: Date) -> Date? {
        eligibility.mayTakeWork ? now : ResetSchedule.release(eligibility, usage: usage, at: now)
    }
}

/// What the resume policy decided for a stopped item: resume it now on an account, wait, or park it.
public struct ResumeDecision: Codable, Equatable, Sendable, CustomStringConvertible {
    public enum Kind: String, Codable, Sendable {
        /// Hand it off now, on `account`.
        case resume
        /// Ask again at `until`; `account` is the account it waits for, nil for whichever is eligible then.
        case wait
        /// Refused: parked, keeping its worktree, snapshot and branch, until a human acts.
        case park
    }

    public var item: String
    public var kind: Kind
    public var account: Provider?
    public var until: Date?
    public var reason: String

    public init(item: String, kind: Kind, account: Provider? = nil, until: Date? = nil, reason: String) {
        self.item = item
        self.kind = kind
        self.account = account
        self.until = until
        self.reason = reason
    }

    /// One line for the log, for example `S-14: resume on codex (blocks S-15; claude-code cooling until …)`.
    public var description: String {
        switch kind {
        case .resume: "\(item): resume on \(account?.rawValue ?? "?") (\(reason))"
        case .wait:
            "\(item): wait until \(until.map(ISO8601Text.text) ?? "?") for \(account?.rawValue ?? "any eligible account") (\(reason))"
        case .park: "\(item): parked (\(reason))"
        }
    }
}

/// When and where a stopped item resumes (SPEC.md, Execution → Resume policy). An item that blocks
/// others resumes on any eligible account at once; one nothing depends on waits for its own account
/// (the one it last ran on) to be let take work again, up to the wait limit, then goes to any
/// eligible account; once its hand-offs reach the limit, the next is refused and the item parked.
/// The hand-off itself is S-22's `Resume`. Nothing here removes a worktree, branch or snapshot.
public struct ResumePolicy: Sendable {
    /// The reason a parked item gives.
    public static let handoffLimitReason = "hand-off limit"

    public let store: Store
    public let clock: any CroisquesseinClock
    public let settings: ResumeSettings

    public init(store: Store, clock: any CroisquesseinClock, settings: ResumeSettings) {
        self.store = store
        self.clock = clock
        self.settings = settings
    }

    /// Decides for the item `stopped` left, at the clock's now, from its hand-off count in the store.
    /// A park is stored as the item's state (an `outcomes` row, S-41), so it is not offered again
    /// until a human acts.
    public func decide(_ stopped: SessionRecord, queue: [QueueItem], accounts: [ResumeAccount]) async throws -> ResumeDecision {
        let decision = Self.decide(
            item: stopped.item, lastAccount: stopped.account, stoppedAt: stopped.endedAt,
            handoffs: try await store.handoffCount(item: stopped.item), queue: queue, accounts: accounts,
            settings: settings, now: clock.now)
        if decision.kind == .park {
            try await store.recordOutcomes([OutcomeAction(
                item: stopped.item, outcome: nil, exit: stopped.exit.name, step: .parked, reason: decision.reason,
                at: clock.now)])
        }
        return decision
    }

    /// The decision for `item`, stopped at `stoppedAt` on `lastAccount` after `handoffs` hand-offs.
    /// `queue` says whether any row waits on it; `accounts` are those that could take it, in the
    /// caller's order. Choosing the cheapest of several eligible accounts is S-37's: this takes the
    /// item's own account when it is eligible, else the first eligible.
    public static func decide(
        item: String, lastAccount: Provider, stoppedAt: Date, handoffs: Int, queue: [QueueItem],
        accounts: [ResumeAccount], settings: ResumeSettings, now: Date
    ) -> ResumeDecision {
        if handoffs >= settings.handoffs {
            return ResumeDecision(
                item: item, kind: .park,
                reason: "\(handoffLimitReason): \(handoffs) of \(settings.handoffs) hand-offs taken")
        }
        let blocked = queue.filter { $0.waitsOnItems.contains(item) }.map(\.id)
        if !blocked.isEmpty {
            return anyEligible(item, lastAccount: lastAccount, accounts: accounts, now: now,
                               because: "blocks \(blocked.joined(separator: ", "))")
        }
        let own = accounts.first { $0.provider == lastAccount }
        let deadline = stoppedAt.addingTimeInterval(settings.waitLimit)
        if let release = own?.release(at: now), release <= deadline {
            if release <= now {
                return ResumeDecision(
                    item: item, kind: .resume, account: lastAccount, reason: "nothing depends on it; its own account may take work")
            }
            return ResumeDecision(
                item: item, kind: .wait, account: lastAccount, until: release,
                reason: "nothing depends on it; waits for its own account, \(own?.eligibility.description ?? "")")
        }
        let why = own.map { account in
            account.release(at: now) == nil
                ? "its own account has no known reset (\(account.eligibility))"
                : "its own account's wait would pass the \(settings.waitLimitMinutes)-minute limit (\(account.eligibility))"
        } ?? "its own account is not among those that could take it"
        guard now >= deadline else {
            return ResumeDecision(
                item: item, kind: .wait, until: deadline, reason: "nothing depends on it; \(why), so any eligible account at the limit")
        }
        return anyEligible(item, lastAccount: lastAccount, accounts: accounts, now: now, because: "the wait limit is reached; \(why)")
    }

    /// Resume now on the item's own account if it may take work, else the first eligible; with none,
    /// wait for the first account let take work again.
    private static func anyEligible(
        _ item: String, lastAccount: Provider, accounts: [ResumeAccount], now: Date, because: String
    ) -> ResumeDecision {
        let eligible = accounts.filter(\.eligibility.mayTakeWork)
        if let chosen = eligible.first(where: { $0.provider == lastAccount }) ?? eligible.first {
            let others = accounts.filter { $0.provider != chosen.provider }
                .map { "\($0.provider.rawValue) \($0.eligibility)" }
            let passed = others.isEmpty ? "" : "; " + others.joined(separator: "; ")
            return ResumeDecision(item: item, kind: .resume, account: chosen.provider, reason: because + passed)
        }
        switch ResetSchedule.wait(accounts.map { ($0.provider, $0.eligibility, $0.usage) }, at: now) {
        case .held(let until, let account):
            return ResumeDecision(
                item: item, kind: .wait, account: account, until: until, reason: "\(because); no account may take it yet")
        case .eligible, .noKnownReset:
            return ResumeDecision(
                item: item, kind: .wait, reason: "\(because); no account may take it and no known reset frees one")
        }
    }
}

// MARK: - Store

extension Store {
    /// Settings → Runs' resume settings, or the defaults until the user sets them.
    public func resumeSettings() throws -> ResumeSettings {
        guard let text = try setting(ResumeSettings.settingKey) else { return ResumeSettings() }
        return try JSONDecoder().decode(ResumeSettings.self, from: Data(text.utf8))
    }

    public func setResumeSettings(_ settings: ResumeSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: ResumeSettings.settingKey)
    }
}
