import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// S-10: the run service is the long-lived owner of engine state, with or without clients.
@Suite struct RunServiceTests {
    @Test func theServiceAdvancesOnTheClockWithNoClientConnected() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder() // S-78: a started service reads the usage sources in its home
        let clock = ManualClock()
        let service = RunService(folder: folder.url, clock: clock, home: home.url)
        await service.start()
        await service.start() // a second start adds no second heartbeat
        let started = clock.now
        for beat in 1...3 {
            await clock.waitForSleepers()
            #expect(clock.sleeperCount == 1)
            clock.advance(by: RunService.heartbeatInterval)
            await clock.waitForSleepers()
            let state = await service.state()
            #expect(state.heartbeats == beat)
            #expect(state.lastHeartbeat == clock.now)
        }
        let state = await service.state()
        #expect(state.engine.startedAt == started)
        #expect(state.lastHeartbeat == started.addingTimeInterval(3 * RunService.heartbeatInterval.timeInterval))
        await service.stop()
    }

    @Test func aPausedAccountReadsPausedBeforeAndAfterEveryClientDisconnects() async throws {
        let folder = try TemporaryFolder()
        let service = RunService(folder: folder.url, clock: ManualClock())
        let connector = InProcessServiceConnector(service: service)
        let first = ServiceClient(connector: connector)
        let second = ServiceClient(connector: connector)
        let paused = [Account(provider: .claudeCode, paused: false), Account(provider: .codex, paused: true)]
        #expect(try await first.send(.setPaused(.codex, paused: true)).accounts.accounts == paused)
        #expect(try await second.state().accounts.accounts == paused)

        await first.disconnect()
        await second.disconnect()
        connector.invalidateAll()
        #expect(connector.connections.allSatisfy { $0.isInvalidated })
        #expect(await service.state().accounts.accounts == paused)

        let later = ServiceClient(connector: connector)
        #expect(try await later.state().accounts.accounts == paused)
    }

    @Test func aNewerDatabaseIsReportedAndNoRequestWritesIt() async throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent(Store.fileName)
        let store = try Store(folder: folder.url, migrations: Schema.migrations + [Migration("future") { _ in }])
        await store.close()
        let before = try Data(contentsOf: file)
        let service = RunService(folder: folder.url, clock: ManualClock())
        let answer = await service.handle(.setPaused(.codex, paused: true))
        let expected = AccountsState(store: .newerDatabase(
            found: Schema.migrations.count + 1, supported: Schema.migrations.count))
        guard case .state(let state) = answer else {
            Issue.record("expected a state, got \(answer)")
            return
        }
        #expect(state.accounts == expected)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func anUnreadableRequestIsRefusedWithoutChangingAnything() async throws {
        let folder = try TemporaryFolder()
        let service = RunService(folder: folder.url, clock: ManualClock())
        let before = await service.state()
        let answer = try ServiceWire.decode(
            ServiceResponse.self, from: await service.handle(wire: Data(#"{"launch":{}}"#.utf8)))
        guard case .refused(let reason) = answer else {
            Issue.record("expected a refusal, got \(answer)")
            return
        }
        #expect(reason.hasPrefix("unreadable request"))
        #expect(await service.state() == before)
    }
}

/// A temporary folder removed when the value goes away.
final class TemporaryFolder: @unchecked Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-service-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

private struct ConfigServiceBench {
    let folder: TemporaryFolder
    let home: URL
    let source: URL
    let clock = ManualClock()
    let events = FakeFileEvents()
    let runner: FakeProcessRunner
    let service: RunService
    let client: ServiceClient
    let binaries = Repository.fixture("bin").standardizedFileURL

    init(wrong: Provider? = nil) throws {
        let manager = FileManager.default
        let folder = try TemporaryFolder()
        self.folder = folder
        let home = folder.url.appendingPathComponent("home", isDirectory: true)
        self.home = home
        source = folder.url.appendingPathComponent("source", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        try manager.copyItem(at: Repository.fixture("source"), to: source)

        let fixtures = binaries
        runner = FakeProcessRunner { request in
            let name = request.executable.lastPathComponent
            guard request.executable == fixtures.appendingPathComponent(name),
                  let tool = Provider.allCases.first(where: { $0.executableName == name }) else {
                return .exits(64)
            }
            if request.arguments == ["--version"] { return .exits(0, lines: ["1.0-fixture"]) }
            let rules = tool == .claudeCode ? ".claude/croisquessein-canary.md" : ".codex/AGENTS.md"
            let text = try? String(contentsOf: home.appendingPathComponent(rules), encoding: .utf8)
            let token = text.flatMap { rules in
                rules.range(of: #"cq-[0-9a-f]{24}"#, options: .regularExpression).map { String(rules[$0]) }
            }
            let answer = tool == wrong ? "the wrong answer" : token ?? "no rendered canary"
            if tool == .claudeCode {
                return .exits(0, lines: [
                    #"{"type":"result","subtype":"success","is_error":false,"result":"\#(answer)"}"#,
                ])
            }
            return .exits(0, lines: [
                #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"\#(answer)"}}"#,
                #"{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":0,"output_tokens":5}}"#,
            ])
        }
        service = RunService(
            folder: folder.url.appendingPathComponent("store"), clock: clock, fileEvents: events, home: home,
            processRunner: runner)
        client = ServiceClient(connector: InProcessServiceConnector(service: service))
    }

    var canaryRequests: [ProcessRequest] {
        runner.requests.filter { $0.arguments.last == Canary.question }
    }

    func start(searchFolders: [String]? = nil) async throws {
        await service.start()
        _ = try await client.send(.setCLISearchPath(CLISearchPath(folders: searchFolders ?? [binaries.path])))
        _ = try await client.send(.setConfigSettings(ConfigSettings(sourceFolder: source.path)))
    }

    func edit(_ message: String, in relative: String = "AGENTS.md") async throws {
        let file = source.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(message.utf8).write(to: file)
        await events.emit([file.path])
    }
}

extension RunServiceTests {
    @Test func manualRenderAndCanariesReplyWithTheNewConfiguration() async throws {
        let bench = try ConfigServiceBench()
        try await bench.start()
        let rendered = try await bench.client.send(.renderConfig)
        #expect(rendered.config.tools.map(\.status) == [.due, .due])
        #expect(rendered.config.tools.allSatisfy { $0.target?.written == true })
        #expect(bench.canaryRequests.isEmpty)
        let checked = try await bench.client.send(.runCanaries)
        #expect(checked.config.tools.map(\.status) == [.configured, .configured])
        #expect(bench.canaryRequests.count == 2)
        let runs = bench.runner.requests
        #expect(try await bench.client.send(.runCanaries).config == checked.config)
        #expect(bench.runner.requests == runs)
        await bench.service.stop()
    }

    @Test func aWrongReplyOrMissingCLIOnlyBlocksTheAffectedTool() async throws {
        let wrong = try ConfigServiceBench(wrong: .codex)
        try await wrong.start()
        _ = try await wrong.client.send(.renderConfig)
        let wrongReply = try await wrong.client.send(.runCanaries).config
        #expect(wrongReply.tool(.claudeCode)?.status == .configured)
        #expect(wrongReply.tool(.codex)?.status == .unconfigured)
        #expect(wrongReply.tool(.codex)?.reason?.contains("answered the wrong answer") == true)
        await wrong.service.stop()

        let missing = try ConfigServiceBench()
        try await missing.start(searchFolders: [])
        _ = try await missing.client.send(.renderConfig)
        let absent = try await missing.client.send(.runCanaries).config
        #expect(missing.canaryRequests.isEmpty)
        #expect(absent.tool(.claudeCode)?.reason == "claude was not found on the CLI search path")
        #expect(absent.tool(.codex)?.reason == "codex was not found on the CLI search path")

        _ = try await missing.client.send(.setCLISearchPath(CLISearchPath(folders: [missing.binaries.path])))
        missing.clock.advance(by: .seconds(Canary.interval))
        let repaired = try await missing.client.send(.runCanaries).config
        #expect(repaired.tools.map(\.status) == [.configured, .configured])
        #expect(missing.canaryRequests.count == 2)
        await missing.service.stop()
    }

    @Test(.timeLimit(.minutes(1))) func aSettledEditRunsDueCanariesOnceWithinTheLimit() async throws {
        let bench = try ConfigServiceBench()
        try await bench.start()
        let pipeline = try #require(await bench.service.configPipeline())
        try await bench.edit("First settled rule")
        await pipeline.settled()
        #expect(bench.canaryRequests.isEmpty)
        bench.clock.advance(by: .seconds(pipeline.settleTime))
        await pipeline.settled()
        let firstCanaries = bench.clock.now
        #expect(bench.canaryRequests.count == 2)
        #expect(try await bench.client.snapshot().config.tools.map(\.status) == [.configured, .configured])

        try await bench.edit("Second settled rule")
        await pipeline.settled()
        bench.clock.advance(by: .seconds(pipeline.settleTime))
        await pipeline.settled()
        #expect(bench.canaryRequests.count == 2)
        #expect(try await bench.client.snapshot().config.tools.map(\.status) == [.due, .due])
        let rules = try String(contentsOf: bench.home.appendingPathComponent(".codex/AGENTS.md"), encoding: .utf8)
        #expect(rules.contains("Second settled rule"))

        // B-21: nothing asked again after the floor, so both tools stayed due, and refused every
        // dispatch, until some later render. Now each due canary runs when its floor ends.
        let floor = firstCanaries.addingTimeInterval(Canary.interval)
        bench.clock.advance(to: floor.addingTimeInterval(-1))
        await Task.yield()
        #expect(bench.canaryRequests.count == 2)
        bench.clock.advance(to: floor)
        for provider in Provider.allCases { await bench.service.heldCanaryFinished(provider) }
        #expect(bench.canaryRequests.count == 4)
        #expect(try await bench.client.snapshot().config.tools.map(\.status) == [.configured, .configured])
        await bench.service.stop()
    }

    /// B-21: a memory note or a skill is not rules, so its edit keeps the proven canary and the tools
    /// keep taking work. A memory note is not read by a render at all, so it renders nothing (B-09).
    @Test(.timeLimit(.minutes(1))) func aSettledEditOutsideTheRulesRunsNoCanaryAndLeavesBothToolsConfigured() async throws {
        let bench = try ConfigServiceBench()
        try await bench.start()
        let pipeline = try #require(await bench.service.configPipeline())
        try await bench.edit("A settled rule")
        await pipeline.settled()
        bench.clock.advance(by: .seconds(pipeline.settleTime))
        await pipeline.settled()
        #expect(bench.canaryRequests.count == 2)

        for relative in ["projects/memory/notes.md", "skills/check-links/SKILL.md"] {
            try await bench.edit("An edit outside the rules", in: relative)
            await pipeline.settled()
            bench.clock.advance(by: .seconds(pipeline.settleTime))
            await pipeline.settled()
        }
        #expect(await pipeline.renders.count == 2)
        #expect(bench.canaryRequests.count == 2)
        #expect(try await bench.client.snapshot().config.tools.map(\.status) == [.configured, .configured])
        for provider in Provider.allCases { #expect(!(await bench.service.heldCanaryWaiting(provider))) }
        await bench.service.stop()
    }
}
