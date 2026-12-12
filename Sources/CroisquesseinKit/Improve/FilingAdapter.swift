import Foundation

/// The entire filing request goes to standard input, including the original multiline evidence.
public struct FilingRequest: Codable, Equatable, Sendable {
    public let category: ImprovementCategory
    public let target: String
    public let repository: String?
    public let proposal: String
    public let sightings: [ImprovementSighting]

    public init(_ candidate: ImprovementCandidate) {
        category = candidate.fingerprint.category
        target = candidate.fingerprint.target
        repository = candidate.sightings.reversed().compactMap(\.repository).first
        proposal = candidate.sightings.reversed().compactMap { sighting in
            if case .note(let note) = sighting.evidence, !note.proposal.isEmpty { return note.proposal }
            return nil
        }.first ?? ""
        sightings = candidate.sightings
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(category, forKey: .category)
        try container.encode(target, forKey: .target)
        try container.encode(repository, forKey: .repository)
        try container.encode(proposal, forKey: .proposal)
        try container.encode(sightings, forKey: .sightings)
    }

    private enum CodingKeys: String, CodingKey {
        case category, target, repository, proposal, sightings
    }
}

public protocol FilingAdapter: Sendable {
    func file(_ request: FilingRequest, command: String) async -> Result<String, CommandFailure.Problem>
}

public struct CommandFilingAdapter: FilingAdapter {
    private let command: WorkSourceCommand

    public init(command: WorkSourceCommand) {
        self.command = command
    }

    public func file(_ request: FilingRequest, command: String) async -> Result<String, CommandFailure.Problem> {
        let input: Data
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            input = try encoder.encode(request)
        } catch {
            return .failure(.couldNotStart(String(describing: error)))
        }
        return await self.command.run(command, standardInput: input).flatMap { output in
            let result = output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = result.split(whereSeparator: \.isNewline).last?
                .trimmingCharacters(in: .whitespaces), !id.isEmpty, !id.contains(where: \.isWhitespace) else {
                return .failure(.unreadable("the filing command did not print a row ID"))
            }
            return .success(id)
        }
    }
}
