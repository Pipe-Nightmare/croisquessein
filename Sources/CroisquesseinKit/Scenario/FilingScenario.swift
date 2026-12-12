import Foundation

struct FilingScenario: Codable, Equatable, Sendable {
    let repository: String
    let acceptTarget: String
    let dropTarget: String
    let proposal: String
    let evidence: [String]
    let dropReason: String

    func run(bin: URL, scratch: URL, clock: ScenarioClock, runner: any ProcessRunner) async throws -> FilingScenarioExport {
        let store = try Store(folder: scratch.appendingPathComponent("filing-store"))
        let shell = WorkSourceCommand(runner: runner, clock: clock, home: scratch)
        let inbox = InboxActions(inbox: Inbox(store: store), tool: DecisionToolAdapter(command: shell), clock: clock)
        let queue = QueueState()
        let tool = CommandVerificationAdapter.quoted(bin.appendingPathComponent("file-improvement").path)
        let captured = scratch.appendingPathComponent("filing-input.json")
        let output = CommandVerificationAdapter.quoted(captured.path)
        let template = "\(tool) \(output)"
        var settings = ImprovementSettings(noteSightings: evidence.count, filingCommand: "\(template) '#fail'", muteDays: 1)
        try await store.setImprovementSettings(settings)
        try await recordSightings(evidence, prefix: "S-91", target: acceptTarget, store: store, clock: clock)
        let before = try await inbox.state(queue: queue)
        guard let entry = before.entries.first else { throw InboxActionError.staleEntry }
        do {
            try await inbox.perform(.acceptCandidate, entryID: entry.id, queue: queue, settings: WorkSourceSettings())
        } catch InboxActionError.command {
            // The refusal must be present in the current Inbox snapshot too.
        }
        let afterRefusal = try await inbox.state(queue: queue)
        let filedAfterRefusal = try await store.filedImprovements()
        settings.filingCommand = template
        try await store.setImprovementSettings(settings)
        try await inbox.perform(.acceptCandidate, entryID: entry.id, queue: queue, settings: WorkSourceSettings())
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let request = try decoder.decode(FilingRequest.self, from: Data(contentsOf: captured))
        let afterAccept = try await inbox.state(queue: queue)

        try await recordSightings(evidence, prefix: "S-92", target: dropTarget, store: store, clock: clock)
        let beforeDrop = try await inbox.state(queue: queue)
        guard let drop = beforeDrop.entries.first else { throw InboxActionError.staleEntry }
        try await inbox.perform(.dropCandidate(dropReason), entryID: drop.id, queue: queue, settings: WorkSourceSettings())
        let afterDrop = try await inbox.state(queue: queue)
        try await recordSightings(evidence, prefix: "S-93", target: dropTarget, store: store, clock: clock)
        let duringMute = try await inbox.state(queue: queue)
        clock.advance(by: 86_401)
        try await store.refreshImprovementCandidates(at: clock.now)
        let afterExpiry = try await inbox.state(queue: queue)
        try await recordSightings(evidence, prefix: "S-94", target: dropTarget, store: store, clock: clock)
        let reopened = try await store.improvementCandidates()

        return try await FilingScenarioExport(
            before: before, afterRefusal: afterRefusal, filedAfterRefusal: filedAfterRefusal, request: request,
            filed: store.filedImprovements(), afterAccept: afterAccept, afterDrop: afterDrop,
            duringMute: duringMute, afterExpiry: afterExpiry, reopened: reopened, actions: store.decisions())
    }

    func recordSightings(
        _ evidence: [String], prefix: String, target: String, store: Store, clock: ScenarioClock
    ) async throws {
        for (index, detail) in evidence.enumerated() {
            let item = "\(prefix)\(index)"
            let receipt = """
                ## Improvements
                - Category: code-health
                  Observation: The same helper needed investigation.
                  Evidence: \(detail)
                  Proposal: \(proposal)
                  Target: \(target)
                """
            let row = QueueItem(id: item, title: "Fixture", repository: repository, itemClass: .slice,
                                version: "v1", lane: "IMPROVE", landing: "origin/master")
            try await store.recordSession(SessionRecord(
                item: item, account: .codex, startedAt: clock.now, endedAt: clock.now,
                exit: .completed, receipt: receipt, worktree: "/fixture"), sizingItem: row)
            clock.advance(by: 1)
        }
    }
}

public struct FilingScenarioExport: Codable, Equatable, Sendable {
    public let before: InboxState
    public let afterRefusal: InboxState
    public let filedAfterRefusal: [FiledImprovement]
    public let request: FilingRequest
    public let filed: [FiledImprovement]
    public let afterAccept: InboxState
    public let afterDrop: InboxState
    public let duringMute: InboxState
    public let afterExpiry: InboxState
    public let reopened: [ImprovementCandidate]
    public let actions: [Decision]
}
