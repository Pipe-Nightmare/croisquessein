import Foundation

/// One account's session limits (SPEC.md, Usage ledger and session rules → Maximum session
/// length; Safety → child agents). SPEC gives no defaults and defers tuning, so each starts unset,
/// never fires while unset and reads "not set". S-57 sets them from the account's card.
public struct SessionLimits: Codable, Equatable, Sendable {
    /// The longest a session may run, in minutes of wall clock, time waiting on a build lease or
    /// UI gate not counted.
    public var maxMinutes: Double?
    /// The most turns a session may take.
    public var maxTurns: Int?
    /// The most agent CLIs a session may have running below it.
    public var maxChildAgents: Int?

    public init(maxMinutes: Double? = nil, maxTurns: Int? = nil, maxChildAgents: Int? = nil) {
        self.maxMinutes = maxMinutes
        self.maxTurns = maxTurns
        self.maxChildAgents = maxChildAgents
    }
}

/// The maximum-session-length rule (SPEC.md, Usage ledger and session rules): a session past its
/// account's wall-clock maximum, once time waiting on a build lease or UI gate is subtracted, or
/// past its turn maximum, is stopped. A turn is one tool call the agent makes: the step both
/// CLIs' streams show alike.
public struct SessionCeilingRule: Sendable {
    /// The names the rule is logged and parked under.
    public static let lengthName = "maximum length"
    public static let turnsName = "maximum turns"

    public let maxMinutes: Double?
    public let maxTurns: Int?

    public init(limits: SessionLimits) {
        maxMinutes = limits.maxMinutes.map { max(0, $0) }
        maxTurns = limits.maxTurns.map { max(0, $0) }
    }

    /// How the wall-clock limit reads wherever rules are shown.
    public var lengthStatus: String {
        guard let maxMinutes else { return "not set" }
        return "\(BurnRateRule.format(maxMinutes)) minutes, lease waits not counted"
    }

    /// How the turn limit reads wherever rules are shown.
    public var turnsStatus: String {
        guard let maxTurns else { return "not set" }
        return "\(maxTurns) turns"
    }

    /// Takes one check: `elapsed` seconds since the session started, `leaseWaiting` of them spent
    /// waiting on a lease. Returns the stop when what is left is past the maximum.
    public func check(at now: Date, elapsed: TimeInterval, leaseWaiting: TimeInterval) -> RunawayStop? {
        guard let maxMinutes else { return nil }
        let active = max(0, elapsed - leaseWaiting)
        guard active > maxMinutes * 60 else { return nil }
        return RunawayStop(
            rule: Self.lengthName, at: now,
            detail: "\(BurnRateRule.format(active / 60)) minutes running, past the \(BurnRateRule.format(maxMinutes)) "
                + "allowed, with \(BurnRateRule.format(leaseWaiting / 60)) minutes waiting on a lease not counted")
    }

    /// Takes the session's turn count after a tool call. Returns the stop when it is past the maximum.
    public func check(at now: Date, turns: Int) -> RunawayStop? {
        guard let maxTurns, turns > maxTurns else { return nil }
        return RunawayStop(
            rule: Self.turnsName, at: now, detail: "\(turns) turns, past the \(maxTurns) allowed")
    }
}
