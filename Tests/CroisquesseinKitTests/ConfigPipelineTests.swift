import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// 2026-12-10T12:00:00Z.
private let start = Date(timeIntervalSince1970: 1_796_904_000)

/// A commit reader that never runs git.
private struct FixedCommit: SourceCommitReader {
    func commit(of folder: URL) async -> SourceCommit? { SourceCommit(sha: "0123abcd", dirty: false) }
}

/// A commit reader that edits the source the first time it is asked: an edit landing mid-render.
private final class EditDuringFirstRender: SourceCommitReader, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    let events: FakeFileEvents
    let file: URL

    init(events: FakeFileEvents, file: URL) {
        self.events = events
        self.file = file
    }

    func commit(of folder: URL) async -> SourceCommit? {
        let first = lock.withLock {
            calls += 1
            return calls == 1
        }
        if first { await events.emit([file.path]) }
        return SourceCommit(sha: "0123abcd", dirty: true)
    }
}

/// A copy of the fixture source, a home for the targets, a store, a manual clock and fake file
/// events, in a temporary folder removed afterwards.
private final class Bench: @unchecked Sendable {
    let folder: URL
    let source: URL
    let home: URL
    let clock = ManualClock(now: start)
    let events = FakeFileEvents()
    let store: Store

    init() throws {
        let manager = FileManager.default
        folder = manager.temporaryDirectory
            .appendingPathComponent("croisquessein-pipeline-\(UUID().uuidString)", isDirectory: true)
        source = folder.appendingPathComponent("source", isDirectory: true)
        home = folder.appendingPathComponent("home", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        try manager.copyItem(at: Repository.fixture("source"), to: source)
        store = try Store(folder: folder.appendingPathComponent("store", isDirectory: true))
    }

    var settings: ConfigSettings { ConfigSettings(sourceFolder: source.path) }

    func pipeline(
        _ settings: ConfigSettings? = nil, commits: any SourceCommitReader = FixedCommit()
    ) -> ConfigPipeline {
        ConfigPipeline(
            settings: settings ?? self.settings, home: home, store: store, clock: clock, events: events,
            commits: commits)
    }

    /// Both tools configured with `value`: rendered, and a canary against it passed.
    func configure(with value: CanaryValue, in store: Store? = nil) async throws {
        let store = store ?? self.store
        for provider in Provider.allCases {
            try await store.recordCanaryRender(value, for: provider, at: clock.now)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
    }

    /// A canary against `value` passed for both tools, now.
    func pass(_ value: CanaryValue) async throws {
        for provider in Provider.allCases {
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
    }

    func write(_ text: String, to relative: String) throws {
        let url = source.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Appends a line to `relative` in the source and lets the watcher's render settle.
    func settledEdit(_ relative: String, _ pipeline: ConfigPipeline) async throws {
        let url = source.appendingPathComponent(relative)
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try write(old + "An edit at \(clock.now.timeIntervalSince1970).\n", to: relative)
        await events.emit([url.path])
        await pipeline.settled()
        clock.advance(by: .seconds(pipeline.settleTime))
        await pipeline.settled()
    }

    func contents(_ relative: String) -> String {
        (try? String(contentsOf: home.appendingPathComponent(relative), encoding: .utf8)) ?? ""
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }
}

/// The limit catches a render or watch that never settles. Three minutes, not one: on CI's runner,
/// beside every other suite, the git calls of the commit and scenario tests alone have taken over a
/// minute (B-03), where they take a second on a quiet machine.
@Suite(.timeLimit(.minutes(3))) struct ConfigPipelineTests {
    // MARK: Settling

    @Test func twoEditsTwentySecondsApartGiveOneRenderSixtySecondsAfterTheSecond() async throws {
        let bench = try Bench()
        let pipeline = bench.pipeline()
        try await pipeline.start()

        await bench.events.emit("AGENTS.md", in: bench.source)
        await pipeline.settled()
        bench.clock.advance(by: .seconds(20))
        await pipeline.settled()
        await bench.events.emit("skills/check-links/SKILL.md", in: bench.source)
        bench.clock.advance(by: .seconds(40)) // 60 seconds after the first edit
        await pipeline.settled()
        #expect(await pipeline.renders.isEmpty)
        bench.clock.advance(by: .seconds(19))
        await pipeline.settled()
        #expect(await pipeline.renders.isEmpty)
        bench.clock.advance(by: .seconds(1)) // 60 seconds after the second
        await pipeline.settled()

        let renders = await pipeline.renders
        #expect(renders.count == 1)
        #expect(renders.first?.renderedAt == start.addingTimeInterval(80))
        bench.clock.advance(by: .seconds(600))
        await pipeline.settled()
        #expect(await pipeline.renders.count == 1)
        #expect(bench.clock.sleeperCount == 0)
        await pipeline.stop()
    }

    @Test func anEditDuringARenderGivesOneMoreRenderAfterTheSettleTime() async throws {
        let bench = try Bench()
        let edited = bench.source.appendingPathComponent("AGENTS.md")
        let pipeline = bench.pipeline(commits: EditDuringFirstRender(events: bench.events, file: edited))
        try await pipeline.start()

        await bench.events.emit([edited.path])
        await pipeline.settled()
        bench.clock.advance(by: .seconds(60))
        await pipeline.settled()
        #expect(await pipeline.renders.map(\.renderedAt) == [start.addingTimeInterval(60)])
        bench.clock.advance(by: .seconds(59))
        await pipeline.settled()
        #expect(await pipeline.renders.count == 1)
        bench.clock.advance(by: .seconds(1))
        await pipeline.settled()
        #expect(await pipeline.renders.map(\.renderedAt) == [start.addingTimeInterval(60), start.addingTimeInterval(120)])
        bench.clock.advance(by: .seconds(600))
        await pipeline.settled()
        #expect(await pipeline.renders.count == 2)
        await pipeline.stop()
    }

    @Test func gitBookkeepingFindersFilesAndCroisquesseinsOwnTargetsDoNotRender() async throws {
        let bench = try Bench()
        // A Claude canary file inside the source, as a careless setting might put it.
        var settings = bench.settings
        settings.claudeCanaryFile = bench.source.appendingPathComponent("croisquessein-canary.md").path
        let pipeline = bench.pipeline(settings)
        try await pipeline.start()

        for path in [".git/index", ".git/objects/ab/cdef", ".git/logs/HEAD", ".DS_Store", "skills/.DS_Store",
                     "croisquessein-canary.md"] {
            await bench.events.emit(path, in: bench.source)
        }
        await bench.events.emit([bench.folder.appendingPathComponent("elsewhere.md").path])
        await pipeline.settled()
        #expect(bench.clock.sleeperCount == 0)
        bench.clock.advance(by: .seconds(600))
        await pipeline.settled()
        #expect(await pipeline.renders.isEmpty)

        let watcher = SourceWatcher(events: bench.events, source: try #require(bench.settings.source()), home: bench.home)
        for path in [".git/HEAD", ".git/refs/heads/master", ".git/packed-refs", "AGENTS.md", "skills/new/SKILL.md"] {
            #expect(watcher.isRelevant(bench.source.appendingPathComponent(path).path), "\(path)")
        }
        // FSEvents reports real paths: /private/var for a temporary folder's /var.
        let real = FilePaths.real(bench.source.path) + "/AGENTS.md"
        #expect(watcher.isRelevant(real))
        await pipeline.stop()
    }

    @Test func stoppingDropsTheRenderWaitingToSettleAndEndsTheWatch() async throws {
        let bench = try Bench()
        let pipeline = bench.pipeline()
        try await pipeline.start()
        #expect(bench.events.activeWatches == 1)
        #expect(bench.events.watchedFolders.map(\.path) == [bench.source.path])

        await bench.events.emit("AGENTS.md", in: bench.source)
        await pipeline.settled()
        await pipeline.stop()
        #expect(bench.events.activeWatches == 0)
        bench.clock.advance(by: .seconds(600))
        await pipeline.settled()
        #expect(await pipeline.renders.isEmpty)
    }

    // MARK: Rendering

    @Test func everyRenderChangesTheCanaryAndMarksBothToolsDue() async throws {
        let bench = try Bench()
        let old = CanaryValue("cq-0123456789abcdef01234567")
        try await bench.configure(with: old)
        #expect(try await bench.store.configState().tools.map(\.status) == [.configured, .configured])
        let pipeline = bench.pipeline()

        let first = try #require(await pipeline.render())
        #expect(first.canary != old)
        let state = try await bench.store.configState()
        #expect(state.tools.map(\.status) == [.due, .due])
        for provider in Provider.allCases {
            #expect(try await bench.store.canaryRecord(provider).expected == first.canary)
            #expect(try await bench.store.canaryRecord(provider).eligibility == .due)
        }
        #expect(bench.contents(".claude/croisquessein-canary.md").contains(first.canary.value))
        #expect(bench.contents(".codex/AGENTS.md").contains(first.canary.value))

        let second = try #require(await pipeline.render())
        #expect(second.canary != first.canary)
        #expect(try await bench.store.canaryRecord(.codex).expected == second.canary)
        #expect(bench.contents(".codex/AGENTS.md").contains(second.canary.value))
    }

    /// B-21: every commit or memory note in the source re-rendered and rotated the canary, so each
    /// one made a tool due and held its work until a canary could run again.
    @Test func aSettledEditOutsideTheRulesKeepsTheProvenCanaryAndARulesEditRotatesIt() async throws {
        let bench = try Bench()
        let pipeline = bench.pipeline()
        let first = try #require(await pipeline.render())
        try await bench.pass(first.canary)
        try await pipeline.start()

        // A memory note is not read by a render (B-09); a skill is, and is not rules.
        try await bench.settledEdit("projects/memory/notes.md", pipeline)
        try await bench.settledEdit("skills/check-links/SKILL.md", pipeline)
        let kept = await pipeline.renders
        #expect(kept.count == 2)
        #expect(kept.allSatisfy { $0.canary == first.canary })
        #expect(try await bench.store.configState().tools.map(\.status) == [.configured, .configured])
        #expect(bench.contents(".claude/croisquessein-canary.md").contains(first.canary.value))
        #expect(bench.contents(".codex/AGENTS.md").contains(first.canary.value))

        try await bench.settledEdit("AGENTS.md", pipeline)
        let rotated = try #require(await pipeline.renders.last)
        #expect(rotated.canary != first.canary)
        #expect(try await bench.store.configState().tools.map(\.status) == [.due, .due])
        #expect(bench.contents(".claude/croisquessein-canary.md").contains(rotated.canary.value))
        #expect(bench.contents(".codex/AGENTS.md").contains(rotated.canary.value))
        await pipeline.stop()
    }

    @Test func anEditToAFileClaudeCodeImportsTwoLevelsDownRotatesTheCanary() async throws {
        let bench = try Bench()
        try bench.write("@AGENTS.md\n@more/claude-only.md\n@~/.claude/croisquessein-canary.md\n", to: "CLAUDE.md")
        try bench.write("Claude-only rule.\n@deeper.md\n", to: "more/claude-only.md")
        try bench.write("A deeper rule.\n", to: "more/deeper.md")
        let pipeline = bench.pipeline()
        let first = try #require(await pipeline.render())
        try await bench.pass(first.canary)
        try await pipeline.start()

        try await bench.settledEdit("more/unimported.md", pipeline)
        #expect(await pipeline.renders.last?.canary == first.canary)
        try await bench.settledEdit("more/deeper.md", pipeline)
        let rotated = try #require(await pipeline.renders.last)
        #expect(rotated.canary != first.canary)
        #expect(try await bench.store.configState().tools.map(\.status) == [.due, .due])
        await pipeline.stop()
    }

    @Test func aSettledRenderDrawsANewValueAfterAFailedCanaryAndKeepsADueOne() async throws {
        let bench = try Bench()
        let pipeline = bench.pipeline()
        let first = try #require(await pipeline.render())
        try await pipeline.start()
        // Due and not yet run: the same rules keep the same value, still due.
        try await bench.settledEdit("skills/check-links/SKILL.md", pipeline)
        #expect(await pipeline.renders.last?.canary == first.canary)
        #expect(try await bench.store.configState().tools.map(\.status) == [.due, .due])

        try await bench.store.recordCanaryResult(
            CanaryResult(ranAt: bench.clock.now, asked: first.canary.value, answer: "no", passed: false, reason: "wrong"),
            for: .claudeCode)
        try await bench.settledEdit("skills/check-links/SKILL.md", pipeline)
        let rotated = try #require(await pipeline.renders.last)
        #expect(rotated.canary != first.canary)
        #expect(try await bench.store.canaryRecord(.codex).expected == rotated.canary)
        await pipeline.stop()
    }

    @Test func aValueDrawnBeforeRulesDigestsIsRedrawnOnceWhenThePipelineStarts() async throws {
        let bench = try Bench()
        let pipeline = bench.pipeline()
        _ = try #require(await pipeline.render())
        // As a store from before B-21 holds it: a passed value and no rules digest.
        let old = CanaryValue("cq-0123456789abcdef01234567")
        try await bench.configure(with: old)
        #expect(try await bench.store.canaryRecord(.claudeCode).rulesDigest == nil)

        await pipeline.renderIfUndigested()
        let redrawn = try #require(await pipeline.renders.last)
        #expect(await pipeline.renders.count == 2)
        #expect(redrawn.canary != old)
        for provider in Provider.allCases {
            #expect(try await bench.store.canaryRecord(provider).rulesDigest != nil)
        }
        await pipeline.renderIfUndigested()
        #expect(await pipeline.renders.count == 2)
    }

    @Test func overlappingRendersKeepBothTargetsAndRecordsOnTheSameCanary() async throws {
        let bench = try Bench()
        let pipeline = bench.pipeline()
        async let first = pipeline.render()
        async let second = pipeline.render()
        _ = await (first, second)

        let renders = await pipeline.renders
        #expect(renders.count == 2)
        let last = try #require(renders.last)
        for provider in Provider.allCases {
            #expect(try await bench.store.canaryRecord(provider).expected == last.canary)
        }
        #expect(bench.contents(".claude/croisquessein-canary.md").contains(last.canary.value))
        #expect(bench.contents(".codex/AGENTS.md").contains(last.canary.value))
    }

    @Test func oneTargetFailingLeavesTheOtherRenderedAndMarksOnlyItUnconfigured() async throws {
        let bench = try Bench()
        let old = CanaryValue("cq-0123456789abcdef01234567")
        try await bench.configure(with: old)
        let handWritten = bench.home.appendingPathComponent(".codex/AGENTS.md")
        try FileManager.default.createDirectory(
            at: handWritten.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# My own Codex rules\n".utf8).write(to: handWritten)

        let render = try #require(await bench.pipeline().render())

        #expect(render.targets[.claudeCode]?.written == true)
        #expect(render.targets[.codex]?.written == false)
        #expect(bench.contents(".claude/croisquessein-canary.md").contains(render.canary.value))
        #expect(bench.contents(".codex/AGENTS.md") == "# My own Codex rules\n")
        let state = try await bench.store.configState()
        #expect(state.tool(.claudeCode)?.status == .due)
        let codex = try #require(state.tool(.codex))
        #expect(codex.status == .unconfigured)
        #expect(codex.reason?.contains("not written by Croisquessein") == true)
        #expect(codex.target?.written == false)
        #expect(state.unconfigured.map(\.provider) == [.codex])
        // Codex keeps the value its old file carried; only Claude Code's rotated.
        #expect(try await bench.store.canaryRecord(.codex).expected == old)
        #expect(try await bench.store.canaryRecord(.claudeCode).expected == render.canary)
        guard case .unconfigured(let reason) = try await bench.store.canaryRecord(.codex).eligibility else {
            Issue.record("Codex should be unconfigured")
            return
        }
        #expect(reason.contains("not written by Croisquessein"))

        // Once the hand-written file is gone, the next render writes Codex again; it is due, not
        // unconfigured, because its last canary passed.
        try FileManager.default.removeItem(at: handWritten)
        let fixed = try #require(await bench.pipeline().render())
        #expect(fixed.targets[.codex]?.written == true)
        #expect(try await bench.store.configState().tools.map(\.status) == [.due, .due])
    }

    @Test func theRecordedCommitIsTheSourcesHeadFlaggedDirtyWhenAFileIsUncommitted() async throws {
        let repo = try await TempRepo.make()
        let head = try await repo.commitFolder(Repository.fixture("source"), message: "Config source", in: repo.clone)
        let bench = try Bench()
        let pipeline = bench.pipeline(
            ConfigSettings(sourceFolder: repo.clone.path), commits: GitSourceCommitReader(git: repo.git))

        let clean = try #require(await pipeline.render())
        #expect(clean.commit == SourceCommit(sha: head, dirty: false))
        #expect(bench.contents(".codex/AGENTS.md").contains("<!-- Commit: \(head) -->"))

        try repo.write("skills/check-links/NOTES.md", "Not committed yet.\n", in: repo.clone)
        let dirty = try #require(await pipeline.render())
        #expect(dirty.commit == SourceCommit(sha: head, dirty: true))
        #expect(bench.contents(".codex/AGENTS.md").contains("<!-- Commit: \(head) (dirty) -->"))

        let state = try await bench.store.configState()
        #expect(state.render == RenderRecord(
            source: repo.clone.standardizedFileURL.path, renderedAt: start, commit: SourceCommit(sha: head, dirty: true)))
        #expect(state.tool(.codex)?.target?.commit == SourceCommit(sha: head, dirty: true))
        // Claude Code reads its rules in place, so its record never claims a fixed version.
        #expect(state.tool(.claudeCode)?.target?.readsInPlace == true)
        #expect(state.tool(.codex)?.target?.readsInPlace == false)

        let outside = try #require(await bench.pipeline(commits: GitSourceCommitReader(git: repo.git)).render())
        #expect(outside.commit == nil) // the fixture copy is not in a git repository
    }

    // MARK: Wiring

    @Test func theServiceWatchesTheSetSourceAndAnEditMakesBothCanariesDue() async throws {
        let bench = try Bench()
        let service = RunService(
            folder: bench.folder.appendingPathComponent("service", isDirectory: true), clock: bench.clock,
            fileEvents: bench.events, home: bench.home, processRunner: FakeProcessRunner { _ in .exits(64) })
        await service.start()
        #expect(bench.events.activeWatches == 0) // no source set yet
        // A recent passing check prevents the watcher's render from spending another canary.
        let store = try Store(folder: bench.folder.appendingPathComponent("service", isDirectory: true))
        try await bench.configure(with: CanaryValue("cq-0123456789abcdef01234567"), in: store)
        await store.close()
        _ = await service.handle(.setConfigSettings(ConfigSettings(sourceFolder: bench.source.path, settleSeconds: 30)))
        #expect(bench.events.activeWatches == 1)
        let pipeline = try #require(await service.configPipeline())

        await bench.events.emit("AGENTS.md", in: bench.source)
        await pipeline.settled()
        bench.clock.advance(by: .seconds(30))
        await pipeline.settled()

        let config = await service.state().config
        #expect(config.due.map(\.provider) == [.claudeCode, .codex])
        #expect(config.render?.renderedAt == start.addingTimeInterval(30))
        _ = await service.handle(.setConfigSettings(ConfigSettings()))
        #expect(bench.events.activeWatches == 0)
        await service.stop()
    }

    @Test func theConfigEditScenarioExportsOneRenderANewCanaryAndBothToolsDue() async throws {
        let export = try await ConfigScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/config-edit.json"))

        #expect(export.renders.count == 1)
        let render = try #require(export.renders.first)
        #expect(render.renderedAt == start.addingTimeInterval(80))
        #expect(render.canary != export.initialCanary)
        #expect(render.commit?.sha == export.initialCommit)
        #expect(render.commit?.dirty == true)
        #expect(render.targets.map(\.written) == [true, true])
        #expect(export.config.tools.map(\.status) == [.due, .due])
        #expect(export.eligibility == ["claude-code": "canary due", "codex": "canary due"])
        #expect(export.config.render?.source == "source")
        // The same scenario exports the same canary every run.
        let again = try await ConfigScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/config-edit.json"))
        #expect(again.renders.first?.canary == render.canary)
    }

    // MARK: Values

    @Test func settingsStoredBeforeTheSettleTimeExistedReadSixtySeconds() throws {
        let stored = #"{"sourceFolder":"~/config","sharedRulesFile":"AGENTS.md"}"#
        let settings = try JSONDecoder().decode(ConfigSettings.self, from: Data(stored.utf8))
        #expect(settings.settleSeconds == 60)
        #expect(ConfigPipeline(
            settings: ConfigSettings(settleSeconds: -5), home: URL(fileURLWithPath: "/"),
            store: try Bench().store, clock: ManualClock(), events: FakeFileEvents(), commits: FixedCommit()
        ).settleTime == 0)
    }

    @Test func theConfigStateRoundTripsItsRenderAndReadsAStateFileWithoutOne() throws {
        let state = ConfigState(
            tools: [ToolConfig(
                provider: .claudeCode, status: .due,
                target: TargetState(
                    renderedAt: start, written: true, commit: SourceCommit(sha: "abc", dirty: true),
                    readsInPlace: true))],
            render: RenderRecord(source: "/config", renderedAt: start, commit: SourceCommit(sha: "abc", dirty: true)))
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(ConfigState.self, from: data) == state)
        let old = #"{"tools":[{"provider":"codex","status":"configured"}]}"#
        let decoded = try JSONDecoder().decode(ConfigState.self, from: Data(old.utf8))
        #expect(decoded.render == nil)
        #expect(decoded.tools.first?.target == nil)
    }

    @Test func aTargetTheRenderCouldNotWriteOutranksAPassedCanary() {
        let passed = CanaryResult(ranAt: start, asked: "cq-a", answer: "cq-a", passed: true, reason: nil)
        let record = CanaryRecord(
            provider: .codex, expected: CanaryValue("cq-a"), due: false, last: passed,
            target: TargetState(renderedAt: start, written: false, reason: "not rendered: refused", readsInPlace: false))
        #expect(record.status == .unconfigured)
        #expect(record.eligibility == .unconfigured("not rendered: refused"))
        #expect(record.toolConfig.reason == "not rendered: refused")
        var written = record
        written.target?.written = true
        #expect(written.status == .configured)
        #expect(written.toolConfig.reason == nil)
    }
}
