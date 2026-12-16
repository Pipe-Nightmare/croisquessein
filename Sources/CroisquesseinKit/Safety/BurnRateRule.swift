import Foundation

/// Runaway detection's burn-rate rule (SPEC.md, Safety → Runaway detection): a session spending
/// tokens faster than `multiple` times its account's normal rate is stopped. The normal rate is
/// the median tokens a minute of the account's recent completed sessions (S-21's records); with
/// fewer than `minimumHistory` of them the rule is learning and never fires.
///
/// A session's start-up minute does not count (B-23, Greg's ruling of 2026-12-16): a Claude Code
/// session reads about half a million cached tokens in its first 40 seconds, which alone came to
/// 4.4 times its account's normal rate and stopped every dispatched session at its first check.
/// The rule takes no reading until a check falls at or after `startUp`; that check's time and
/// token total are its `mark`. From then on a session's rate is the tokens spent since the mark
/// over the minutes since it, once a minute has passed: with one-minute checks the first reading
/// is at two minutes, so a session spending fast from its start is still stopped a minute after
/// its start-up ends. The multiple and the normal rate are unchanged.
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
    /// The start-up a session's rate is not judged over (B-23).
    public static let startUp: TimeInterval = 60

    /// Where a session's rate is measured from: the first check at or after its start-up, and the
    /// session's token total at that check.
    public struct Mark: Equatable, Sendable {
        public var at: Date
        public var tokens: Int

        public init(at: Date, tokens: Int) {
            self.at = at
            self.tokens = tokens
        }
    }

    /// What the rule judges against.
    public enum Baseline: Equatable, Sendable {
        /// Too few completed sessions to know the normal rate: `sessions` of `minimumHistory`.
        case learning(sessions: Int)
        /// The median tokens a minute of `sessions` recent completed sessions.
        case normal(tokensPerMinute: Double, sessions: Int)
    }

    public let baseline: Baseline
    public let multiple: Double
    /// Set by the first check at or after the start-up; nil until then.
    public private(set) var mark: Mark?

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
    /// before it has run a minute. The whole session's average, as a check records it.
    public static func rate(at now: Date, start: Date, tokens: Int) -> Double? {
        let minutes = now.timeIntervalSince(start) / 60
        guard minutes >= 1 else { return nil }
        return Double(tokens) / minutes
    }

    /// The session's tokens a minute at `now` since `mark`, having spent `tokens` in all; nil
    /// before a minute has passed since the mark.
    public static func rate(at now: Date, since mark: Mark, tokens: Int) -> Double? {
        let minutes = now.timeIntervalSince(mark.at) / 60
        guard minutes >= 1 else { return nil }
        return Double(max(0, tokens - mark.tokens)) / minutes
    }

    /// Takes one check of a session that started at `start` and has spent `tokens` in all. The
    /// first check at or after the start-up sets the mark and judges nothing. Returns the stop when
    /// the rate since the mark is above `multiple` times normal.
    public mutating func check(at now: Date, start: Date, tokens: Int) -> RunawayStop? {
        guard let mark else {
            if now.timeIntervalSince(start) >= Self.startUp { mark = Mark(at: now, tokens: tokens) }
            return nil
        }
        guard case .normal(let normal, _) = baseline, normal > 0,
              let rate = Self.rate(at: now, since: mark, tokens: tokens), rate > normal * multiple
        else { return nil }
        return RunawayStop(
            rule: Self.name, at: now,
            detail: "\(Self.format(rate)) tokens a minute after the start-up minute, "
                + "\(String(format: "%.1f", rate / normal)) times the account's normal \(Self.format(normal)), "
                + "more than the \(Self.format(multiple)) times allowed")
    }

    static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}
