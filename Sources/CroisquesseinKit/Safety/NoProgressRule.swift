import Foundation

/// Runaway detection's no-progress rule (SPEC.md, Safety → Runaway detection): the worktree's
/// content unchanged for `quiet` (15 minutes) while tokens are being spent, and no build lease or
/// UI gate held or waited on, stops the session. Lease waits can rightly last hours, so a check
/// that finds a lease held or waited on starts the quiet period again, as a content change does.
///
/// The content is the worktree's snapshot tree (S-20): what git does not ignore, untracked files
/// included. "Tokens being spent" means the session's running total has risen since the quiet
/// period began; a session that spends nothing is waiting, not looping.
public struct NoProgressRule: Sendable {
    /// The name the rule is logged and parked under.
    public static let name = "no progress"
    /// SPEC.md: 15 minutes.
    public static let defaultQuiet: TimeInterval = 15 * 60

    public let quiet: TimeInterval
    /// When the current quiet period began: the start, the last content change or the last check
    /// that found a lease in use.
    public private(set) var since: Date
    private var content: String?
    private var tokensAtSince: Int

    /// Starts watching at `start`, when the worktree held `content` and the session had spent
    /// `tokens`.
    public init(quiet: TimeInterval = NoProgressRule.defaultQuiet, start: Date, content: String?, tokens: Int = 0) {
        self.quiet = max(0, quiet)
        since = start
        self.content = content
        tokensAtSince = tokens
    }

    /// Takes one check: the worktree's content now (nil when it could not be read), the session's
    /// token total and the lease status. Returns the stop when the rule fires.
    public mutating func check(at now: Date, content: String?, tokens: Int, lease: LeaseStatus) -> RunawayStop? {
        if let content, content != self.content {
            restart(at: now, tokens: tokens)
            self.content = content
            return nil
        }
        if lease.inUse {
            restart(at: now, tokens: tokens)
            return nil
        }
        // Content that cannot be read, or a lease command that failed, is never taken as no
        // progress. With no command set there is no lease to wait on (D-40).
        if case .failed = lease { return nil }
        guard content != nil, quietFor(at: now) >= quiet else { return nil }
        let spent = tokens - tokensAtSince
        guard spent > 0 else { return nil }
        return RunawayStop(
            rule: Self.name, at: now,
            detail: "the worktree unchanged for \(Self.minutes(quietFor(at: now))) minutes while \(spent) tokens were "
                + "spent, with no build lease or UI gate held or waited on")
    }

    /// Seconds since the quiet period began.
    public func quietFor(at now: Date) -> TimeInterval { now.timeIntervalSince(since) }

    private mutating func restart(at now: Date, tokens: Int) {
        since = now
        tokensAtSince = tokens
    }

    private static func minutes(_ seconds: TimeInterval) -> String {
        let minutes = seconds / 60
        return minutes.rounded() == minutes ? String(Int(minutes)) : String(format: "%.1f", minutes)
    }
}
