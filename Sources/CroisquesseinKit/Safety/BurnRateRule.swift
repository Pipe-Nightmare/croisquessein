import Foundation

/// Runaway detection's burn-rate rule (SPEC.md, Safety → Runaway detection): a session spending
/// tokens faster than `multiple` times its account's normal rate is stopped. The normal rate is
/// the median tokens a minute of the account's recent completed sessions (S-21's records); with
/// fewer than `minimumHistory` of them the rule is learning and never fires.
///
/// A session's rate is its running token total over the minutes since it started, so the rule
/// compares like with like: a whole session's average against whole sessions' averages.
public struct BurnRateRule: Sendable {
    /// The name the rule is logged and parked under.
    public static let name = "burn rate"
    /// SPEC.md: more than three times the account's normal rate.
    public static let defaultMultiple: Double = 3
    /// The fewest completed sessions the normal rate is taken from.
    public static let minimumHistory = 5
    /// The most recent completed sessions the normal rate is taken from.
    public static let historyLimit = 20
    /// The shortest session counted towards the normal rate: one check interval.
    public static let shortestSession: TimeInterval = 60

    /// What the rule judges against.
    public enum Baseline: Equatable, Sendable {
        /// Too few completed sessions to know the normal rate: `sessions` of `minimumHistory`.
        case learning(sessions: Int)
        /// The median tokens a minute of `sessions` recent completed sessions.
        case normal(tokensPerMinute: Double, sessions: Int)
    }

    public let baseline: Baseline
    public let multiple: Double

    public init(baseline: Baseline, multiple: Double = BurnRateRule.defaultMultiple) {
        self.baseline = baseline
        self.multiple = max(1, multiple)
    }

    /// The baseline from `records`, the account's sessions oldest first: the median rate of its
    /// last `historyLimit` completed sessions that ran at least a minute and spent tokens.
    public static func baseline(from records: [SessionRecord]) -> Baseline {
        let rates = records
            .filter { $0.exit == .completed && $0.duration >= shortestSession && $0.tokens.total > 0 }
            .suffix(historyLimit)
            .map { Double($0.tokens.total) / ($0.duration / 60) }
        guard rates.count >= minimumHistory else { return .learning(sessions: rates.count) }
        let sorted = rates.sorted()
        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        return .normal(tokensPerMinute: median, sessions: rates.count)
    }

    /// How the rule reads wherever rules are shown.
    public var status: String {
        switch baseline {
        case .learning(let sessions):
            "learning: \(sessions) of \(Self.minimumHistory) completed sessions"
        case .normal(let rate, let sessions):
            "normal \(Self.format(rate)) tokens a minute over \(sessions) sessions; stops above "
                + "\(Self.format(rate * multiple))"
        }
    }

    /// The session's tokens a minute at `now`, having started at `start` and spent `tokens`; nil
    /// before it has run a minute.
    public static func rate(at now: Date, start: Date, tokens: Int) -> Double? {
        let minutes = now.timeIntervalSince(start) / 60
        guard minutes >= 1 else { return nil }
        return Double(tokens) / minutes
    }

    /// Takes one check. Returns the stop when the session's rate is above `multiple` times normal.
    public func check(at now: Date, start: Date, tokens: Int) -> RunawayStop? {
        guard case .normal(let normal, _) = baseline, normal > 0,
              let rate = Self.rate(at: now, start: start, tokens: tokens), rate > normal * multiple
        else { return nil }
        return RunawayStop(
            rule: Self.name, at: now,
            detail: "\(Self.format(rate)) tokens a minute, \(String(format: "%.1f", rate / normal)) times the "
                + "account's normal \(Self.format(normal)), more than the \(Self.format(multiple)) times allowed")
    }

    static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}
