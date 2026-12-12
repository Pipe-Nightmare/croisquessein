import Foundation

/// The user's decision command. The template supplies the executable and fixed arguments;
/// each placeholder expands a quoted positional parameter, with the data passed outside the shell program.
public struct DecisionToolAdapter: Sendable {
    private let command: WorkSourceCommand

    public init(command: WorkSourceCommand) {
        self.command = command
    }

    public func invocation(
        template: String, repository: String, decision: String, ruling: String
    ) throws -> (line: String, arguments: [String]) {
        let placeholders = ["{repository}": 1, "{decision}": 2, "{ruling}": 3]
        let arguments = [repository, decision, ruling]
        guard !template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw InboxActionError.decisionToolNotSet
        }
        let pattern = #/\{(?:repository|decision|ruling)\}/#
        let matches = template.matches(of: pattern)
        guard matches.count == 3, Set(matches.map { String($0.output) }) == Set(placeholders.keys),
              !arguments.contains(where: { $0.utf8.contains(0) }) else {
            throw InboxActionError.invalidDecisionTool
        }

        var result = ""
        var cursor = template.startIndex
        for match in matches {
            result += template[cursor..<match.range.lowerBound]
            guard match.range.lowerBound != template.startIndex,
                  template[template.index(before: match.range.lowerBound)].isWhitespace,
                  match.range.upperBound == template.endIndex || template[match.range.upperBound].isWhitespace,
                  let position = placeholders[String(match.output)] else {
                throw InboxActionError.invalidDecisionTool
            }
            result += "\"$\(position)\""
            cursor = match.range.upperBound
        }
        result += template[cursor...]
        return (result, arguments)
    }

    func run(_ invocation: (line: String, arguments: [String])) async -> Result<String, CommandFailure.Problem> {
        await command.run(invocation.line, arguments: ["croisquessein-decision"] + invocation.arguments)
    }
}
