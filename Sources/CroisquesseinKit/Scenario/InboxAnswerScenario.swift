import Foundation

struct InboxAnswerScenario: Codable, Equatable, Sendable {
    let repository: String
    let decision: String
    let ruling: String
    let item: String

    func run(bin: URL, scratch: URL, clock: ScenarioClock, runner: any ProcessRunner) async throws -> InboxAnswerScenarioExport {
        let fakeRepository = scratch.appendingPathComponent("fixture-repository", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeRepository, withIntermediateDirectories: true)
        let tracker = fakeRepository.appendingPathComponent("DECISIONS.md")
        let trackerText = Data("Fixture tracker\n".utf8)
        try trackerText.write(to: tracker)
        let fixture = scratch.appendingPathComponent("decisions.json")
        let success = scratch.appendingPathComponent("decision-arguments")
        let refusal = scratch.appendingPathComponent("refused-arguments")
        let owed = OwedDecision(id: decision, title: "Choose the fixture policy", repository: repository, citedBy: [item])
        try JSONEncoder().encode(DecisionsFixture(decisions: [owed])).write(to: fixture)
        func quoted(_ url: URL) -> String { CommandVerificationAdapter.quoted(url.path) }
        func template(_ mode: String, _ log: URL) -> String {
            "\(quoted(bin.appendingPathComponent("decision-resolve"))) \(mode) \(quoted(log)) {repository} {decision} {ruling}"
        }
        var settings = WorkSourceSettings(
            decisionsCommand: "\(quoted(bin.appendingPathComponent("decisions"))) \(quoted(fixture))",
            decisionToolCommand: template("refuse", refusal))
        let source = WorkSource(settings: settings, runner: runner, clock: clock, home: scratch)
        let store = try Store(folder: scratch.appendingPathComponent("inbox-store"))
        let command = WorkSourceCommand(runner: runner, clock: clock, home: scratch)
        let inbox = InboxActions(inbox: Inbox(store: store), tool: DecisionToolAdapter(command: command), clock: clock)
        var queue = await source.refresh()
        let before = try await inbox.state(queue: queue)
        guard let entry = before.entries.first else { throw InboxActionError.staleEntry }

        var refused: String?
        do {
            try await inbox.perform(.answer(ruling), entryID: entry.id, queue: queue, settings: settings)
        } catch let error as InboxActionError {
            refused = error.description
        }
        let stillOwed = try await inbox.state(queue: queue)
        let afterRefusal = InboxState(
            entries: stillOwed.entries,
            actionStatus: refused.map { [entry.id: .refused($0)] } ?? [:])

        settings.decisionToolCommand = template("accept", success)
        try await inbox.perform(.answer(ruling), entryID: entry.id, queue: queue, settings: settings)
        var duplicate: String?
        do {
            try await inbox.perform(.answer(ruling), entryID: entry.id, queue: queue, settings: settings)
        } catch let error as InboxActionError {
            duplicate = error.description
        }
        queue = await source.refresh()
        let whileOwed = try await inbox.state(queue: queue)
        try JSONEncoder().encode(DecisionsFixture(decisions: [])).write(to: fixture)
        queue = await source.refresh()
        let afterSourceConfirmed = try await inbox.state(queue: queue)

        let row = QueueItem(id: item, title: "Fixture item", repository: repository, itemClass: .slice,
                            version: "v1", lane: "REPORTING", landing: "origin/master")
        queue.items = [row]
        try await store.park(ParkedItem(item: item, reason: "fixture safety stop", detail: "Fixture only", parkedAt: clock.now))
        let parkedInbox = try await inbox.state(queue: queue)
        guard let parked = parkedInbox.entries.first else { throw InboxActionError.staleEntry }
        try await inbox.perform(.retier(2), entryID: parked.id, queue: queue, settings: settings)
        try await inbox.perform(.drop, entryID: parked.id, queue: queue, settings: settings)
        let dropped = try await store.itemOverride(item: item, repository: repository)
        try await inbox.perform(.requeue, entryID: parked.id, queue: queue, settings: settings)
        let requeued = try await store.itemOverride(item: item, repository: repository)

        return try await InboxAnswerScenarioExport(
            before: before, refusal: refused, afterRefusal: afterRefusal,
            refusedArguments: Self.arguments(in: refusal), toolArguments: Self.arguments(in: success),
            duplicate: duplicate, whileOwed: whileOwed, afterSourceConfirmed: afterSourceConfirmed,
            parkedInbox: parkedInbox, dropped: dropped, requeued: requeued,
            afterRequeue: inbox.state(queue: queue), actions: store.decisions(),
            trackerUnchanged: Data(contentsOf: tracker) == trackerText
                && FileManager.default.contentsOfDirectory(atPath: fakeRepository.path) == ["DECISIONS.md"])
    }

    private struct DecisionsFixture: Encodable {
        let format = 1
        let decisions: [OwedDecision]
    }

    private static func arguments(in file: URL) throws -> [String] {
        try Data(contentsOf: file).split(separator: 0, omittingEmptySubsequences: false).dropLast().map {
            String(decoding: $0, as: UTF8.self)
        }
    }
}

public struct InboxAnswerScenarioExport: Codable, Equatable, Sendable {
    public let before: InboxState
    public let refusal: String?
    public let afterRefusal: InboxState
    public let refusedArguments: [String]
    public let toolArguments: [String]
    public let duplicate: String?
    public let whileOwed: InboxState
    public let afterSourceConfirmed: InboxState
    public let parkedInbox: InboxState
    public let dropped: ItemOverride
    public let requeued: ItemOverride
    public let afterRequeue: InboxState
    public let actions: [Decision]
    public let trackerUnchanged: Bool
}
