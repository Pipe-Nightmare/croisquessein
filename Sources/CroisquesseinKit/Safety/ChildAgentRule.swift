import Foundation

/// Runaway detection's child-agent rule (SPEC.md, Safety → Runaway detection): a session whose
/// process group has more agent CLIs below it than its account allows is stopped. An agent CLI is
/// a descendant (`ProcessTree`) known by the name of a CLI an adapter runs, `claude` or `codex`.
/// SPEC gives no default, so with no maximum set the rule never fires and reads "not set".
public struct ChildAgentRule: Sendable {
    /// The name the rule is logged and parked under.
    public static let name = "child agents"
    /// The executable names an adapter runs, which a child agent is known by.
    public static let agentNames = Set(Provider.allCases.map(\.executableName))

    /// The most child agents allowed; nil when none is set.
    public let maximum: Int?

    public init(maximum: Int?) {
        self.maximum = maximum.map { max(0, $0) }
    }

    /// How the rule reads wherever rules are shown.
    public var status: String {
        guard let maximum else { return "not set" }
        return "at most \(maximum)"
    }

    /// The agent CLIs among `descendants`.
    public static func agents(in descendants: [ProcessEntry]) -> [ProcessEntry] {
        descendants.filter { $0.isAgent(agentNames) }
    }

    /// Takes one check of the session's child agents. Returns the stop when there are more than
    /// the maximum.
    public func check(at now: Date, agents: [ProcessEntry]) -> RunawayStop? {
        guard let maximum, agents.count > maximum else { return nil }
        let named = agents.map { "\($0.names.first ?? "?") (\($0.pid))" }.joined(separator: ", ")
        return RunawayStop(
            rule: Self.name, at: now,
            detail: "\(agents.count) child agents, more than the \(maximum) allowed: \(named)")
    }
}
