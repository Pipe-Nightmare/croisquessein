import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private struct AnswerBench {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-answer-\(UUID())")
    let clock = ManualClock()
    let store: Store
    let runner: FakeProcessRunner
    let actions: InboxActions
    let decision = OwedDecision(id: "D-52", title: "A fixture decision", repository: "fixtures/tool")
    let settings = WorkSourceSettings(decisionToolCommand: "decision-resolve {repository} {decision} {ruling}")

    init(ending: FakeProcessRunner.Script.Ending = .exits(ProcessExit(.exited(0)))) throws {
        store = try Store(folder: folder)
        runner = FakeProcessRunner { _ in .init(ending: ending) }
        actions = InboxActions(
            inbox: Inbox(store: store),
            tool: DecisionToolAdapter(command: WorkSourceCommand(runner: runner, clock: clock, home: folder)),
            clock: clock)
    }

    func close() { try? FileManager.default.removeItem(at: folder) }

    func makeActions(store: Store) -> InboxActions {
        InboxActions(inbox: Inbox(store: store),
                     tool: DecisionToolAdapter(command: WorkSourceCommand(runner: runner, clock: clock, home: folder)),
                     clock: clock)
    }

    var entryID: String { "decision:\(decision.repository):\(decision.id)" }
    var queue: QueueState {
        QueueState(decisions: [decision], decisionsRead: CommandRead(isSet: true, readAt: clock.now))
    }

    var item: QueueItem {
        QueueItem(id: "S-52", title: "Fixture item", repository: decision.repository, itemClass: .slice,
                  version: "v1", lane: "REPORTING", landing: "origin/master")
    }
}

@Suite struct InboxActionTests {
    @Test func fixtureScenarioRecordsLiteralArgumentsAndWaitsForSource() async throws {
        let file = Repository.fixture("scenarios/inbox-answer.json")
        let scenario = try await ScenarioRunner().run(scenarioAt: file)
        let export = try #require(scenario.inboxAnswers?.first)
        let ruling = "Keep the human's wording: \"short retry\".\nKeep $HOME and {decision} literal."
        let args = ["fixtures/retry policy", "D-52", ruling]
        let id = try #require(export.before.entries.first?.id)
        #expect(export.refusedArguments == args)
        #expect(export.toolArguments == args)
        #expect(export.refusal == "exited 7: The fixture decision tool refused this ruling.")
        #expect(export.afterRefusal.entries.map(\.id) == [id])
        #expect(export.afterRefusal.actionStatus[id] == .refused("exited 7: The fixture decision tool refused this ruling."))
        #expect(export.duplicate == InboxActionError.alreadySubmitted.description)
        #expect(export.whileOwed.entries.map(\.id) == [id])
        #expect(export.whileOwed.actionStatus[id] == .waitingForDecisionSource)
        #expect(export.afterSourceConfirmed.entries.isEmpty)
        #expect(export.dropped == ItemOverride(tier: 2, parked: true))
        #expect(export.requeued == ItemOverride(tier: 2, parked: false))
        #expect(export.afterRequeue.entries.isEmpty)
        #expect(export.actions.map(\.kind) == [.outcome, .outcome, .tierChange, .park, .unpark])
        #expect(export.actions.allSatisfy { $0.reason.contains("by the person at the Mac") })
        #expect(export.trackerUnchanged)
    }

    @Test func oneClaimAcrossConcurrentActionsAndReopenedStores() async throws {
        let bench = try AnswerBench()
        defer { bench.close() }
        let secondStore = try Store(folder: bench.folder)
        let second = bench.makeActions(store: secondStore)
        let results = await withTaskGroup(of: Bool.self, returning: [Bool].self) { tasks in
            for actions in [bench.actions, second] {
                tasks.addTask {
                    do {
                        try await actions.perform(.answer("Yes"), entryID: bench.entryID,
                                                  queue: bench.queue, settings: bench.settings)
                        return true
                    } catch {
                        #expect(error as? InboxActionError == .alreadySubmitted)
                        return false
                    }
                }
            }
            var results: [Bool] = []
            for await result in tasks { results.append(result) }
            return results
        }
        #expect(results.filter { $0 }.count == 1)
        #expect(bench.runner.requests.count == 1)
        #expect(try await second.state(queue: bench.queue).actionStatus[bench.entryID] == .waitingForDecisionSource)
    }

    @Test func sourceFailureUnreadRowsAndOlderReadDoNotConfirmAbsence() async throws {
        let bench = try AnswerBench()
        defer { bench.close() }
        let queue = bench.queue
        try await bench.actions.perform(.answer("Yes"), entryID: bench.entryID, queue: queue, settings: bench.settings)
        var reading = QueueState(decisionsRead: CommandRead(isSet: true, readAt: bench.clock.now.addingTimeInterval(-1)))
        #expect(try await bench.actions.state(queue: reading).entries.count == 1)
        reading.decisionsRead.readAt = bench.clock.now
        reading.decisionsRead.failure = CommandFailure(at: bench.clock.now, problem: .unreadable("bad output"))
        #expect(try await bench.actions.state(queue: reading).entries.count == 1)
        reading.decisionsRead.failure = nil
        reading.refusedDecisions = [Refusal(index: 0, id: nil, reason: "malformed")]
        #expect(try await bench.actions.state(queue: reading).entries.count == 1)
        reading.refusedDecisions = [Refusal(index: 0, id: "D-99", reason: "another row")]
        #expect(try await bench.actions.state(queue: reading).entries.isEmpty)
        #expect(try await bench.actions.state(queue: queue).actionStatus[bench.entryID] == .waitingForDecisionSource)
    }

    @Test func equalDecisionNumbersInTwoProjectsAreBothOpenAndEachConfirmedAlone() async throws {
        // B-29: example/alpha and example/beta both owe a D-04, read through the decisions adapter.
        let bench = try AnswerBench()
        defer { bench.close() }
        func read(_ repositories: [String]) throws -> QueueState {
            let rows = repositories.map { #"{"id": "D-04", "title": "Which licence?", "repository": "\#($0)"}"# }
            let reading = try DecisionsAdapter.parse(#"{"format": 1, "decisions": ["# + rows.joined(separator: ", ") + "]}").get()
            return QueueState(decisions: reading.decisions, refusedDecisions: reading.refused,
                              decisionsRead: CommandRead(isSet: true, readAt: bench.clock.now))
        }
        let alpha = "decision:example/alpha:D-04", beta = "decision:example/beta:D-04"
        let both = try read(["example/alpha", "example/beta"])
        #expect(try await bench.actions.state(queue: both).entries.map(\.id) == [alpha, beta])
        try await bench.actions.perform(.answer("MIT"), entryID: alpha, queue: both, settings: bench.settings)
        #expect(bench.runner.requests.last?.arguments.suffix(3) == ["example/alpha", "D-04", "MIT"])
        // The next read still owes beta's D-04: alpha's answer is confirmed, beta's question stays open.
        let betaOnly = try read(["example/beta"])
        let afterAlpha = try await bench.actions.state(queue: betaOnly)
        #expect(afterAlpha.entries.map(\.id) == [beta])
        #expect(afterAlpha.actionStatus[beta] == nil)
        #expect(afterAlpha.answered.map(\.entry.id) == [alpha])
        try await bench.actions.perform(.answer("Apache-2.0"), entryID: beta, queue: betaOnly, settings: bench.settings)
        #expect(bench.runner.requests.last?.arguments.suffix(3) == ["example/beta", "D-04", "Apache-2.0"])
        let afterBeta = try await bench.actions.state(queue: try read([]))
        #expect(afterBeta.entries.isEmpty)
        #expect(Set(afterBeta.answered.map(\.entry.id)) == [alpha, beta])
    }
    @Test func invalidActionsRefuseWithoutExecutingAnything() async throws {
        let bench = try AnswerBench()
        defer { bench.close() }
        await #expect(throws: InboxActionError.missingRuling) {
            try await bench.actions.perform(.answer(" \n"), entryID: bench.entryID, queue: bench.queue, settings: bench.settings)
        }
        await #expect(throws: InboxActionError.staleEntry) {
            try await bench.actions.perform(.answer("Yes"), entryID: "decision:other:D-52", queue: bench.queue, settings: bench.settings)
        }
        await #expect(throws: InboxActionError.decisionToolNotSet) {
            try await bench.actions.perform(.answer("Yes"), entryID: bench.entryID, queue: bench.queue, settings: WorkSourceSettings())
        }
        for template in ["decision-resolve {decision}", "decision-resolve {repository} {decision} '{ruling}'"] {
            await #expect(throws: InboxActionError.invalidDecisionTool) {
                try await bench.actions.perform(.answer("Yes"), entryID: bench.entryID, queue: bench.queue,
                                                settings: WorkSourceSettings(decisionToolCommand: template))
            }
        }
        #expect(bench.runner.requests.isEmpty)
        #expect(try await bench.store.decisions().isEmpty)
    }

    @Test func anInterruptedToolWaitsForSourceWithoutResubmitting() async throws {
        let bench = try AnswerBench(ending: .hangs)
        defer { bench.close() }
        let queue = bench.queue
        let answer = Task {
            try await bench.actions.perform(.answer("Yes"), entryID: bench.entryID, queue: queue, settings: bench.settings)
        }
        await bench.clock.waitForSleepers()
        #expect(try await bench.actions.state(queue: queue).actionStatus[bench.entryID] == .answering)
        bench.clock.advance(by: WorkSourceCommand.timeLimit)
        await #expect(throws: InboxActionError.command(CommandFailure(at: bench.clock.now, problem: .timedOut))) {
            try await answer.value
        }
        #expect(try await bench.actions.state(queue: queue).actionStatus[bench.entryID] == .uncertain("timed out"))
        await #expect(throws: InboxActionError.alreadySubmitted) {
            try await bench.actions.perform(.answer("Yes"), entryID: bench.entryID, queue: bench.queue, settings: bench.settings)
        }
        #expect(bench.runner.requests.count == 1)
        let confirmed = QueueState(decisionsRead: CommandRead(isSet: true, readAt: bench.clock.now))
        #expect(try await bench.actions.state(queue: confirmed).entries.isEmpty)
    }

    @Test func settingRoundTripsAndOlderDataRemainsUnset() async throws {
        let bench = try AnswerBench()
        defer { bench.close() }
        try await bench.store.setWorkSourceSettings(bench.settings)
        #expect(try await bench.store.workSourceSettings() == bench.settings)
        let older = try JSONDecoder().decode(
            WorkSourceSettings.self, from: Data(#"{"decisionsCommand":"fixture-decisions"}"#.utf8))
        #expect(older == WorkSourceSettings(decisionsCommand: "fixture-decisions"))
    }

    @Test func requeueClearsAHandoffParkWithoutErasingItsHistory() async throws {
        let bench = try AnswerBench()
        defer { bench.close() }
        let item = bench.item
        let park = OutcomeAction(item: item.id, outcome: nil, step: .parked, reason: "hand-off limit: three used",
                                 repository: item.repository, at: bench.clock.now)
        try await bench.store.recordOutcomes([park])
        let queue = QueueState(items: [item])
        let entry = try #require(try await bench.actions.state(queue: queue).entries.first)
        try await bench.actions.perform(.requeue, entryID: entry.id, queue: queue, settings: bench.settings)
        let outcomes = try await bench.store.outcomes(item: item.id)
        #expect(outcomes.map(\.step) == [.parked, .requeued])
        #expect(try await bench.actions.state(queue: queue).entries.isEmpty)
        #expect(UnattendedRun.retries(try #require(outcomes.last)))
    }
}
