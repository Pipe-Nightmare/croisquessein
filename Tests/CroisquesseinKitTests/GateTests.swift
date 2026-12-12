import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite(.serialized) struct GateTests {
    @Test func theAttendedScenarioWaitsForThePlanAndFiveItemDigestThenContinues() async throws {
        let result = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/attended-gate.json"))
        let run = try #require(result.unattended?.first)
        let answers = try #require(run.checkpoints)
        try #require(answers.count == 3)
        let start = answers[0]
        guard case .gate(let gate) = start.checkpoint.content else {
            Issue.record("expected an up-front gate")
            return
        }
        #expect(gate.decisions.map(\.id) == ["D-90", "D-04"])
        #expect(gate.maintainerRows.map(\.id) == ["B-91"])
        #expect(gate.plan.map(\.id) == ["S-901", "S-902", "S-903", "S-904", "S-905", "S-906"])
        #expect(gate.bound == .items(6))
        #expect(answers.map(\.takenBeforeAnswer) == [0, 5, 6])
        #expect(answers.map { $0.waitedForAnswer } == [true, true, true])
        #expect(answers[1].checkpoint.answers == [.proceed, .replan, .stop])
        guard case .digest(let milestone) = answers[1].checkpoint.content else {
            Issue.record("expected the five-item digest")
            return
        }
        #expect(milestone.intervalReached)
        #expect(milestone.sinceGate == 5)
        #expect(milestone.decisions == gate.decisions)
        #expect(milestone.imminentStop == nil)
        #expect(run.items.last?.item == "S-906")
        #expect(run.stop.kind == .bound)
    }

    @Test func theAttendedRunStopsAfterTheFiveItemDigestWhenAsked() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/gate.json")
        let run = try await bench.loop(.items(6), mode: .attended)
        let gate = try await checkpoint(in: run)
        #expect(await run.answer(.proceed, at: gate.number))
        for index in 1...5 {
            guard case .took(let item) = try await run.next() else {
                Issue.record("expected item \(index)")
                return
            }
            #expect(item.number == index)
        }
        let review = try await checkpoint(in: run)
        #expect(try await run.next() == .checkpoint(review))
        #expect(!(await run.answer(.stop, at: gate.number)))
        #expect(await run.answer(.stop, at: review.number))
        let stop = try await run.run()
        #expect(stop.kind == .maintainer)
        #expect(stop.taken == 5)
        #expect(await run.items.last?.item == "S-905")
        #expect(try await bench.store.liveLease(item: "S-906", repository: "example/alpha") == nil)
    }

    @Test func theUnattendedScenarioWritesTheSameMilestoneAndContinues() async throws {
        let result = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/unattended-digest.json"))
        let run = try #require(result.unattended?.first)
        #expect(run.checkpoints == nil)
        #expect(run.items.last?.item == "S-906")
        #expect(run.files.contains(RunFolder.digestFile))
        let digests = try #require(run.digests)
        try #require(digests.count == 2)
        #expect(digests.map(\.taken) == [5, 6])
        #expect(digests.map(\.intervalReached) == [true, false])
        #expect(digests[0].decisions.map(\.id) == ["D-90", "D-04"])
        #expect(digests[1].imminentStop?.kind == .bound)
    }

    @Test func anEmptyVersionPromptsBeforeFiveAndReplanReadsTheFreshQueue() async throws {
        let bench = try await RunLoopBench.make()
        try bench.writeQueue(["S-901"])
        let run = try await bench.loop(.items(3), mode: .attended)
        let start = try await checkpoint(in: run)
        #expect(await run.answer(.proceed, at: start.number))
        guard case .took = try await run.next() else {
            Issue.record("expected the only slice in the version")
            return
        }
        try bench.writeQueue(["S-60"], from: "queues/order-emptied.json")
        let review = try await checkpoint(in: run)
        guard case .digest(let digest) = review.content else {
            Issue.record("expected the emptied-version digest")
            return
        }
        #expect(digest.emptiedVersion == "v1.0.0")
        #expect(!digest.intervalReached)
        #expect(digest.taken == 1)
        #expect(digest.imminentStop?.kind == .nothingEligible)
        try bench.writeQueue(["S-60", "S-902"], from: "queues/unattended.json")
        #expect(await run.answer(.replan, at: review.number))
        let replanned = try await checkpoint(in: run)
        guard case .gate(let gate) = replanned.content else {
            Issue.record("expected a fresh plan")
            return
        }
        #expect(gate.plan.map(\.id) == ["S-902"])
        #expect(await run.answer(.proceed, at: replanned.number))
        guard case .took(let second) = try await run.next() else {
            Issue.record("expected the new row in the approved plan")
            return
        }
        #expect(second.item == "S-902")
        let stopReview = try await checkpoint(in: run)
        guard case .digest(let terminal) = stopReview.content else {
            Issue.record("expected the final stop digest")
            return
        }
        #expect(terminal.emptiedVersion == nil)
        #expect(await run.answer(.proceed, at: stopReview.number))
        #expect(try await run.run().kind == .nothingEligible)
    }

    @Test func aCustomIntervalReportsBuiltItemsAwaitingAcceptance() async throws {
        let bench = try await RunLoopBench.make()
        try await bench.store.setMilestoneSettings(MilestoneSettings(itemInterval: 1))
        try await bench.store.recordOutcomes([
            OutcomeAction(item: "S-903", outcome: .built, step: .heldForAcceptance,
                          reason: "inspect its comparison", at: bench.clock.now),
        ])
        let run = try await bench.loop(.items(2), mode: .attended)
        let start = try await checkpoint(in: run)
        guard case .gate(let gate) = start.content else {
            Issue.record("expected the up-front gate")
            return
        }
        #expect(gate.maintainerRows.map(\.id) == ["S-903"])
        #expect(gate.plan.map(\.id) == ["S-901", "S-902"])
        #expect(await run.answer(.proceed, at: start.number))
        guard case .took = try await run.next() else {
            Issue.record("expected one item")
            return
        }
        let review = try await checkpoint(in: run)
        guard case .digest(let digest) = review.content else {
            Issue.record("expected the one-item digest")
            return
        }
        #expect(digest.intervalReached)
        #expect(digest.awaitingAcceptance.map(\.id) == ["S-903"])
        #expect(digest.awaitingAcceptance.first?.nextAction == "inspect its comparison")
    }

    @Test func remoteRulingReleasesTheRowOnceBothCommandsReflectIt() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/gate.json")
        let decisions = bench.repo.folder.appendingPathComponent("decisions.json")
        let command = Repository.fixture("bin/decisions").path
        try FileManager.default.copyItem(at: Repository.fixture("queues/decisions.json"), to: decisions)
        let run = try await bench.loop(.items(3), decisionsCommand: "'\(command)' '\(decisions.path)'")
        let dispatcher = await run.dispatcher
        let source = try #require(dispatcher.workSource)
        try bench.writeQueue(["S-901", "S-902", "S-907"], from: "queues/gate.json")
        guard case .took(let first) = try await run.next() else {
            Issue.record("expected an independent row")
            return
        }
        #expect(first.item == "S-901")
        #expect(await source.state.decisions.map(\.id) == ["D-90", "D-04"])

        // The decisions command picked up the ruling first. D-17 keeps the queue's declared wait.
        try Data(#"{"format":1,"decisions":[]}"#.utf8).write(to: decisions, options: .atomic)
        guard case .took(let second) = try await run.next() else {
            Issue.record("expected the other independent row")
            return
        }
        #expect(second.item == "S-902")
        #expect(await source.state.decisions.isEmpty)
        #expect(await source.state.order?.skip("S-907")?.reasons == [SkipReason(.waitsOnDecisions, ["D-90"])])

        var refreshed = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: bench.queueFile)) as? [String: Any])
        var rows = try #require(refreshed["items"] as? [[String: Any]])
        let waiting = try #require(rows.firstIndex(where: { $0["id"] as? String == "S-907" }))
        rows[waiting].removeValue(forKey: "waitsOnDecisions")
        refreshed["items"] = rows
        try JSONSerialization.data(withJSONObject: refreshed).write(to: bench.queueFile, options: .atomic)
        guard case .took(let released) = try await run.next() else {
            Issue.record("expected the row released by the queue command")
            return
        }
        #expect(released.item == "S-907")
    }

    private func checkpoint(in run: UnattendedRun) async throws -> RunCheckpoint {
        let step = try await run.next()
        let question: RunCheckpoint?
        if case .checkpoint(let pending) = step {
            question = pending
        } else {
            question = nil
        }
        return try #require(question)
    }
}
