import Foundation
import os

/// The log's lines for the card's actions, in English like the engine's own log, and where they
/// go: the unified log, subsystem `com.pipe-nightmare.croisquessein`, category `accounts`, as the
/// menu's Pause all ([D-41](DECISIONS.md)).
public enum AccountLog {
    /// "Codex paused from its card; running sessions carry on", "Codex resumed from its card".
    public static func paused(_ paused: Bool, _ provider: Provider) -> String {
        paused
            ? "\(provider.displayName) paused from its card; running sessions carry on"
            : "\(provider.displayName) resumed from its card"
    }

    /// "Codex rules set from its card: reserve 85% → 70%, maximum length not set → 90 minutes;
    /// they apply from the next eligibility decision", or "…: unchanged".
    public static func rules(
        _ provider: Provider, from before: (AccountRule, SessionLimits), to after: (AccountRule, SessionLimits)
    ) -> String {
        func text<Value: Equatable>(_ name: String, _ old: Value, _ new: Value, _ show: (Value) -> String) -> String? {
            old == new ? nil : "\(name) \(show(old)) → \(show(new))"
        }
        func guess(_ tokens: Int?) -> String { tokens.map { "\($0) tokens" } ?? "not set" }
        func minutes(_ value: Double) -> String {
            value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
        }
        let changes = [
            text("reserve", before.0.reservePercent, after.0.reservePercent) { "\($0)%" },
            text("weekly pacing", before.0.weeklyPacing, after.0.weeklyPacing) { $0 ? "on" : "off" },
            text("five-hour capacity guess", before.0.fiveHourCapacityGuess, after.0.fiveHourCapacityGuess, guess),
            text("weekly capacity guess", before.0.weeklyCapacityGuess, after.0.weeklyCapacityGuess, guess),
            text("maximum length", before.1.maxMinutes, after.1.maxMinutes) {
                $0.map { "\(minutes($0)) minutes" } ?? "not set"
            },
            text("maximum turns", before.1.maxTurns, after.1.maxTurns) { $0.map { "\($0) turns" } ?? "not set" },
            text("child agents", before.1.maxChildAgents, after.1.maxChildAgents) {
                $0.map { "at most \($0)" } ?? "not set"
            },
        ].compactMap { $0 }
        let name = provider.displayName
        guard !changes.isEmpty else { return "\(name) rules set from its card: unchanged" }
        return "\(name) rules set from its card: \(changes.joined(separator: ", ")); "
            + "they apply from the next eligibility decision"
    }

    /// "Codex canary from its card: passed", or "…: not run, the last one started under 30 minutes ago".
    public static func canary(_ provider: Provider, _ check: CanaryCheck) -> String {
        let outcome = switch check {
        case .ran(let result): result.passed ? "passed" : "failed: \(result.reason ?? "no reason given")"
        case .reused: "not run, the last one started under 30 minutes ago"
        case .notRendered: "not run, no canary has been rendered"
        }
        return "\(provider.displayName) canary from its card: \(outcome)"
    }

    /// "Could not pause Codex from its card: <error>".
    public static func failed(_ action: String, _ provider: Provider, _ error: any Error) -> String {
        "Could not \(action) \(provider.displayName) from its card: \(error)"
    }

    /// "Could not set the account order from Accounts: <error>" (S-153).
    public static func failedRules(_ action: String, _ error: any Error) -> String {
        "Could not \(action) from Accounts: \(error)"
    }

    /// Writes `line` to the unified log.
    public static func log(_ line: String) {
        logger.notice("\(line, privacy: .public)")
    }

    private static let logger = Logger(subsystem: "com.pipe-nightmare.croisquessein", category: "accounts")
}
