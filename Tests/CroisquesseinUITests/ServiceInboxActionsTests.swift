@testable import CroisquesseinKit
import CroisquesseinTestSupport
@testable import CroisquesseinUI
import Foundation
import Testing

@MainActor @Suite struct ServiceInboxActionsTests {
    @Test func inboxActionsRequeueParkedItemAndSurfaceRefusalCleanly() async throws {
        let folder = scratchFolder()
        let home = scratchFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: home)
        }
        let clock = ManualClock()
        let queueJSON = try String(contentsOf: Repository.fixture("queues/unattended.json"), encoding: .utf8)
        let runner = FakeProcessRunner { request in
            if request.executable.lastPathComponent == "sh", request.arguments == ["-c", "fixture-queue"] {
                return .exits(0, lines: [queueJSON])
            }
            return .exits(127)
        }
        let service = RunService(folder: folder, clock: clock, home: home, processRunner: runner, keepAwake: { {} })
        let store = try Store(folder: folder)
        try await store.park(ParkedItem(
            item: "S-901", reason: "repetition", detail: "Repeated tool call", parkedAt: clock.now))
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "fixture-queue")))
        await service.start()
        await service.liveState().settled()

        let window = MainWindowModel(client: client, clock: clock)
        #expect(window.inboxActions == nil)
        await window.reload()
        let actions = try #require(window.inboxActions)
        #expect(window.snapshot.inbox.entries.contains { $0.id == "item:S-901" })

        let status = try await actions.handler(.requeue, "item:S-901")
        #expect(status == nil)
        #expect(window.snapshot.inbox.entries.contains { $0.id == "item:S-901" } == false)
        #expect(window.snapshot.queue.order?.eligible.contains("S-901") == true)

        // A stale entry surfaces the clean refusal reason without the connection wrapper.
        do {
            _ = try await actions.handler(.requeue, "item:S-901")
            Issue.record("expected refusal for stale entry")
        } catch let error as ServiceInboxActions.Refusal {
            #expect(error.description == InboxActionError.staleEntry.description)
        }
        await service.stop()
    }

    @Test func mainWindowModelAnswersOpenGateAndClearsCheckpoint() async throws {
        let folder = scratchFolder()
        let home = scratchFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: home)
        }
        let clock = ManualClock()
        let queueJSON = try String(contentsOf: Repository.fixture("queues/unattended.json"), encoding: .utf8)
        let runner = FakeProcessRunner { request in
            if request.executable.lastPathComponent == "sh", request.arguments == ["-c", "fixture-queue"] {
                return .exits(0, lines: [queueJSON])
            }
            return .exits(127)
        }
        let service = RunService(folder: folder, clock: clock, home: home, processRunner: runner, keepAwake: { {} })
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        try await client.send(.setCLISearchPath(CLISearchPath(folders: [])))
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "fixture-queue")))
        await service.start()
        await service.liveState().settled()

        let runControl = RunControlModel(client: client, clock: clock)
        let window = MainWindowModel(client: client, clock: clock, runControl: runControl)
        await window.reload()
        runControl.mode = .attended
        runControl.itemCount = 1
        await runControl.startSelected()

        for _ in 0..<200 {
            await window.reload()
            if window.snapshot.runCheckpoint != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let gate = try #require(window.snapshot.runCheckpoint)
        #expect(gate.number == 1)

        await window.answerCheckpoint(.stop)
        #expect(window.checkpointActionFailure == nil)
        #expect(window.snapshot.runCheckpoint == nil)

        for _ in 0..<200 {
            await window.reload()
            if window.snapshot.hostedRun?.running == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(window.snapshot.hostedRun?.stop?.kind == .maintainer)
        await service.stop()
    }

    private func scratchFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-actions-\(UUID())", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
