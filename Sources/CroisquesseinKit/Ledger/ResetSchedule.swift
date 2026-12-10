import Foundation

/// Reset-aware scheduling (SPEC.md, Usage ledger and session rules): each account's next reset,
/// and how long a ready item no account can take waits. It waits for the earliest moment an
/// account that could take it would be let take it again, never going to an ineligible account.
public enum ResetSchedule {
    /// The earliest reset still ahead among the account's windows, the cooled window's included;
    /// nil when no window has a reset after `now`.
    public static func nextReset(_ account: AccountUsage, at now: Date) -> Date? {
        account.windows.compactMap(\.resetsAt).filter { $0 > now }.min()
    }

    /// When every one of `eligibility`'s refusals would have cleared, judged as S-28 judges them:
    /// a cooldown at its end, a window over its reserve at that window's reset, and pacing once
    /// the week's share gone reaches the share used (at the latest, the weekly reset). `now` when
    /// nothing refuses. Nil when a refusal no reset clears (paused, unconfigured, canary due,
    /// unreadable) or a blocking window has no reset ahead. A reset of a window that blocks
    /// nothing counts for nothing.
    public static func release(_ eligibility: Eligibility, usage: AccountUsage, at now: Date) -> Date? {
        var latest = now
        for refusal in eligibility.refusals {
            let clears: Date?
            switch refusal {
            case .paused, .unconfigured, .canaryDue, .unreadable:
                clears = nil
            case .cooling(let until):
                clears = until
            case .reserve(let window, _, _):
                clears = usage.window(window).resetsAt
            case .pacing(let used, _):
                clears = usage.window(.weekly).resetsAt.map { reset in
                    let length = UsageWindowKind.weekly.length
                    return min(reset - length + length * min(max(used, 0), 100) / 100, reset)
                }
            }
            guard let clears, clears >= now else { return nil }
            latest = max(latest, clears)
        }
        return UsageUnits.rounded(latest)
    }

    /// What a ready item waits for, given each account that could take it, in the caller's order:
    /// the accounts it may go to now, or the earliest release among them, or no known reset.
    public static func wait(
        _ accounts: [(provider: Provider, eligibility: Eligibility, usage: AccountUsage)], at now: Date
    ) -> ItemWait {
        let ready = accounts.filter { $0.eligibility.mayTakeWork }.map(\.provider)
        if !ready.isEmpty { return .eligible(ready) }
        var earliest: (until: Date, account: Provider)?
        for account in accounts {
            guard let until = release(account.eligibility, usage: account.usage, at: now) else { continue }
            if earliest.map({ until < $0.until }) ?? true { earliest = (until, account.provider) }
        }
        guard let earliest else { return .noKnownReset }
        return .held(until: earliest.until, account: earliest.account)
    }
}

/// What a ready item waits for before it may start.
public enum ItemWait: Equatable, Sendable, CustomStringConvertible {
    /// These accounts may take it now, in the order asked. Choosing between them is S-37's.
    case eligible([Provider])
    /// No account may take it now; `account` is the first let take it again, at `until`.
    case held(until: Date, account: Provider)
    /// No account may take it, and no known reset would change that.
    case noKnownReset

    public var description: String {
        switch self {
        case .eligible(let accounts): "eligible on \(accounts.map(\.rawValue).joined(separator: ", "))"
        case .held(let until, let account): "held until \(ISO8601Text.text(until)) for \(account.rawValue)"
        case .noKnownReset: "held: no known reset"
        }
    }
}
