import Foundation

/// Runaway detection's burn-rate rule (SPEC.md, Safety → Runaway detection): a session spending
/// tokens faster than `multiple` times its account's normal rate is stopped. The normal rate is
/// the median working rate of the account's recent completed sessions (S-21's records); with
/// fewer than `minimumHistory` of them the rule is learning and never fires.
///
/// A session's working rate is how fast it spent while it was working (B-25, Greg's ruling of
/// 2026-12-16 on D-64): the tokens it spent between its runaway checks, over only the minutes in
/// which it spent any, from its start-up mark on. Whole-session averages counted the minutes a
/// session sat waiting on a build, so the normal rate came to a fifth of a working minute's and
/// the three-times limit stopped every working session at two minutes. A record captured before
/// its checks were kept has no working rate and does not count.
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
        /// The median working rate, tokens a minute, of `sessions` recent completed sessions.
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

    /// The baseline from `records`, the account's sessions oldest first: the median working rate of
    /// its last `historyLimit` completed sessions that ran at least a minute, spent tokens and have a
    /// working rate.
    public static func baseline(from records: [SessionRecord]) -> Baseline {
        let rates = records
            .filter { $0.exit == .completed && $0.duration >= shortestSession && $0.tokens.total > 0 }
            .compactMap(workingRate(of:))
            .suffix(historyLimit)
        guard rates.count >= minimumHistory else { return .learning(sessions: rates.count) }
        let sorted = rates.sorted()
        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        return .normal(tokensPerMinute: median, sessions: rates.count)
    }

    /// `record`'s working rate (B-25): the tokens it spent between consecutive runaway checks, over
    /// the length of those intervals, counting only intervals that begin at or after its start-up
    /// (as the live rule's mark does) and in which it spent tokens. Nil when it has no checks or no
    /// such interval: a record from before checks were kept, or one that never worked past its
    /// start-up.
    public static func workingRate(of record: SessionRecord) -> Double? {
        guard let checks = record.tokenChecks else { return nil }
        var previous = TokenCheck(at: record.startedAt, tokens: 0)
        var spent = 0
        var seconds: TimeInterval = 0
        for check in checks {
            let tokens = check.tokens - previous.tokens
            let length = check.at.timeIntervalSince(previous.at)
            if previous.at.timeIntervalSince(record.startedAt) >= startUp, tokens > 0, length > 0 {
                spent += tokens
                seconds += length
            }
            previous = check
        }
        guard seconds > 0 else { return nil }
        return Double(spent) / (seconds / 60)
    }

    /// How the rule reads wherever rules are shown.
    public var status: String {
        switch baseline {
        case .learning(let sessions):
            "learning: \(sessions) of \(Self.minimumHistory) completed sessions with working minutes"
        case .normal(let rate, let sessions):
            "normal \(Self.format(rate)) tokens a working minute over \(sessions) sessions; stops above "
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
                + "\(String(format: "%.1f", rate / normal)) times the account's normal working rate \(Self.format(normal)), "
                + "more than the \(Self.format(multiple)) times allowed")
    }

    static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}
