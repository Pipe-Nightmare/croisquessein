import Foundation

/// Runaway detection's repetition rule (SPEC.md, Safety → Runaway detection): the same tool call,
/// name and arguments alike, more than `limit` times in a row stops the session. Only tool calls
/// count towards a row; messages, results and token reports between them leave it as it is, and
/// a call with any other name or argument starts a new row.
public struct RepetitionRule: Sendable {
    /// The name the rule is logged and parked under.
    public static let name = "repetition"
    /// SPEC.md: more than five times in a row.
    public static let defaultLimit = 5

    /// The most times one call may repeat in a row; one more stops the session.
    public let limit: Int
    private var last: (name: String, arguments: String)?
    /// How many times `last` has come in a row.
    public private(set) var count = 0

    public init(limit: Int = RepetitionRule.defaultLimit) {
        self.limit = max(1, limit)
    }

    /// Takes one event. Returns the stop when this call is one more than `limit` in a row.
    public mutating func observe(_ event: SessionEvent, at time: Date) -> RunawayStop? {
        guard case .toolCall(_, let name, let arguments) = event else { return nil }
        if let last, last.name == name, last.arguments == arguments {
            count += 1
        } else {
            last = (name, arguments)
            count = 1
        }
        guard count == limit + 1 else { return nil }
        return RunawayStop(
            rule: Self.name, at: time,
            detail: "the same tool call \(count) times in a row, more than the \(limit) allowed: \(name) \(arguments)")
    }
}
