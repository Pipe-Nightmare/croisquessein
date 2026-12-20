import Foundation

/// The owed decisions the decisions command printed, and the refused rows with why.
public struct DecisionsReading: Equatable, Sendable {
    public var decisions: [OwedDecision]
    public var refused: [Refusal]
}

/// The decisions adapter: runs the decisions command, which lists every `D-NN` awaiting a ruling,
/// and reads its JSON (`docs/ADAPTERS.md#owed-decisions`).
public struct DecisionsAdapter: Sendable {
    private let command: WorkSourceCommand

    public init(command: WorkSourceCommand) {
        self.command = command
    }

    public func read(_ commandLine: String) async -> Result<DecisionsReading, CommandFailure.Problem> {
        await command.run(commandLine).flatMap(Self.parse)
    }

    /// Reads the decisions command's output, in its own order. A bad row is refused, the rest kept.
    /// Decision numbers are per project, so a row is a repeat only when its repository and id both
    /// repeat an earlier row's (B-29), the same key as `OwedDecision.inboxID`.
    public static func parse(_ output: String) -> Result<DecisionsReading, CommandFailure.Problem> {
        struct Document: Decodable {
            let format: Int
            let decisions: [RowSlot<OwedDecision>]
        }
        return decodeDocument(Document.self, from: output, format: \.format).map { document in
            let (decisions, refused) = RowSlot.split(
                document.decisions, key: { [$0.repository, $0.id] },
                repeated: { "repeats an earlier decision in \($0.repository)" })
            return DecisionsReading(decisions: decisions, refused: refused)
        }
    }
}
