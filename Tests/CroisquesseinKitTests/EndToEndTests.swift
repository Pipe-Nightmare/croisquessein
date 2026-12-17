import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite(.timeLimit(.minutes(1))) struct EndToEndTests {
    @Test func theAgentWorksThreeItemsWithoutAClient() async throws {
        let repo = try await TempRepo.make()
        let folder = repo.folder.appendingPathComponent("store")
        let home = repo.folder.appendingPathComponent("home")
        let bin = home.appendingPathComponent("bin")
        let files = FileManager.default
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["claude", "codex"] {
            try files.copyItem(at: Repository.fixture("bin/end-to-end"), to: bin.appendingPathComponent(name))
        }
        try files.copyItem(at: Repository.fixture("bin"), to: repo.folder.appendingPathComponent("fixture-bin"))
        try files.copyItem(at: Repository.fixture("streams"), to: repo.folder.appendingPathComponent("streams"))
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let service = RunService(folder: folder, clock: clock, fileEvents: FSEventsFileEvents(), home: home)
        await service.start()
        do {
            try await exercise(service, repo: repo, clock: clock, folder: folder)
        } catch {
            await service.stop()
            throw error
        }
        await service.stop()
    }

    private func exercise(_ service: RunService, repo: TempRepo, clock: ManualClock, folder: URL) async throws {
        let connector = InProcessServiceConnector(service: service)
        let client = ServiceClient(connector: connector)
        try await client.send(.setCLISearchPath(CLISearchPath(folders: ["~/bin"])))
        let source = repo.folder.appendingPathComponent("source")
        try FileManager.default.copyItem(at: Repository.fixture("source"), to: source)
        try await client.send(.setConfigSettings(ConfigSettings(sourceFolder: source.path, codexOverrideFile: "CODEX.md")))
        try await client.send(.renderConfig)
        let checked = try await client.send(.runCanaries)
        try #require(checked.config.tools.map(\.status) == [.configured, .configured])
        try await client.send(.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path)))
        try await client.send(.setCheckout(repository: EngineBench.repository, folder: repo.clone.path))
        try await client.send(.setPromptSettings(PromptSettings(templates: [.slice: "Work on {id}: {title}."])))
        try await client.send(.setAccountRules(AccountRules(codex: AccountRule(reservePercent: 17))))
        let ci = shellCommand([Repository.fixture("bin/ci-queue"), Repository.fixture("forge/ci-idle.json")])
        try await client.send(.setRemoteCISettings(RemoteCISettings(command: ci)))
        let command = shellCommand([
            Repository.fixture("bin/end-to-end-queue"), Repository.fixture("queues/end-to-end.json"), repo.origin,
        ])
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: command)))
        await service.liveState().settled()

        let request = RunRequest(mode: .unattended, bound: .items(3))
        let reset = RunReset(provider: .codex, at: clock.now.addingTimeInterval(1))
        try await client.send(.runControl(.schedule(request, at: reset), requestID: UUID()))
        await client.disconnect()
        #expect(connector.connections.allSatisfy { $0.isInvalidated })
        clock.advance(to: reset.at)
        await service.waitForRun()

        let reader = ServiceClient(connector: connector)
        let snapshot = try await reader.snapshot()
        let run = try #require(snapshot.hostedRun)
        let ids = ["S-901", "S-902", "S-903"]
        #expect(!run.running)
        #expect(run.problem == nil)
        #expect(run.stop?.kind == .bound)
        #expect(run.stop?.taken == 3)
        #expect(run.items.map(\.item) == ids)
        #expect(run.items.map(\.step) == ["closed", "closed", "closed"])
        #expect(run.items.first?.accounts == [.codex, .claudeCode])
        let runID = try #require(run.run)
        let log = try DecisionLog.read(runFolder: folder.appendingPathComponent("Runs/\(runID)"))
        #expect(snapshot.decisions == DecisionsState(log))
        #expect(log.map(\.kind) == [.dispatch, .resume, .outcome, .dispatch, .outcome, .dispatch, .outcome, .stop])
        #expect(log.allSatisfy { !$0.reason.isEmpty })
        #expect(log.filter { $0.kind == .dispatch }.map(\.item) == ids)
        #expect(log.filter { $0.kind == .outcome }.map(\.item) == ids)
        for outcome in log where outcome.kind == .outcome {
            #expect(outcome.reason.contains("origin/master..HEAD counts 0 after a fetch"))
        }
        #expect(log.contains { $0.kind == .resume && $0.account == .claudeCode && $0.reason.contains("blocks S-902") })
        #expect(log.last?.reason == run.stop?.reason)

        let store = try Store(folder: folder)
        let sessions = try await store.sessions(item: "S-901")
        #expect(sessions.map(\.exit.name) == ["limit reached", "completed"])
        let trees = try await store.worktrees()
        #expect(trees.map(\.item).sorted() == ids)
        for tree in trees {
            #expect(try await store.liveLease(item: tree.item, repository: EngineBench.repository) == nil)
            #expect(tree.removedAt != nil)
            #expect(!FileManager.default.fileExists(atPath: tree.path))
        }
        await store.close()
        #expect(try await repo.git.run(["rev-list", "--count", "master"], in: repo.origin) == ["4"])
        checkSnapshot(snapshot, at: clock.now)
        await reader.disconnect()
    }

    private func shellCommand(_ arguments: [URL]) -> String {
        arguments.map { "'" + $0.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }.joined(separator: " ")
    }

    private func checkSnapshot(_ state: CroisquesseinSnapshot, at now: Date) {
        // Adding a field requires an assertion here, even if the correct final value is empty.
        let fields = Set(Mirror(reflecting: state).children.compactMap(\.label))
        #expect(fields == [
            "version", "accounts", "queue", "now", "config", "decisions", "ledger", "remoteCI", "sessions",
            "rules", "metrics", "improvements", "runCheckpoint", "inbox", "runControl", "hostedRun", "journeys",
            "outcomeTimes", "results", "landing",
        ])
        #expect(state.version == CroisquesseinSnapshot.currentVersion)
        #expect(state.now == now)
        #expect(state.accounts.accounts.count == 2)
        #expect(state.queue.queueRead.status == .fresh)
        #expect(state.config.tools.map(\.status) == [.configured, .configured])
        #expect(state.ledger.accounts.count == 2)
        #expect(state.remoteCI.read.status == .fresh)
        #expect(state.remoteCI.runnerKind("macos-latest", at: now).running == 1)
        #expect(state.sessions.running.isEmpty)
        #expect(state.rules.usage == AccountRules(codex: AccountRule(reservePercent: 17)))
        #expect(state.metrics.accounts.count == 2)
        #expect(state.improvements != nil)
        #expect(state.runControl == RunControlState(mode: .unattended, itemCount: 3))
        #expect(state.runCheckpoint == nil)
        #expect(state.inbox.entries.contains { $0.kind == .gateDigest && $0.subject == state.hostedRun?.run })
        #expect(state.journeys == nil) // direct pushes, no merge queue
        // Each landed item's latest outcome time, for the remote Board's recent outcomes (S-101).
        #expect(Set(state.outcomeTimes?.keys ?? [:].keys) == ["S-901", "S-902", "S-903"])
        #expect(state.outcomeTimes?.values.allSatisfy { $0 <= now } == true)
        // Every attempt stays reachable after its item leaves the queue (S-137): S-901's limit-reached
        // attempt and its completed one, and each other item's, all landed by the outcome handler.
        let results = state.results?.results ?? []
        #expect(state.results?.failure == nil)
        #expect(results.map(\.item).sorted() == ["S-901", "S-901", "S-902", "S-903"])
        #expect(results.filter { $0.exit == "completed" }.allSatisfy { $0.reported == .landed })
        // Each pushed landing is followed to master and confirmed by the remote's check (S-138).
        let follows = state.landing?.follows ?? []
        #expect(follows.map(\.item) == ["S-901", "S-902", "S-903"])
        #expect(follows.allSatisfy { $0.route == .direct && $0.evidence == .confirmed && $0.ahead == 0 })
    }
}
