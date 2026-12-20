import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@MainActor @Suite(.timeLimit(.minutes(5))) struct RunControlTests {
    @Test func modesAndBoundsUseTheSameToolbarAndMenuModel() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualClock()
        let service = RunService(folder: folder, clock: clock, keepAwake: { {} })
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        let model = RunControlModel(client: client, clock: clock)
        let window = MainWindowModel(client: client, clock: clock, runControl: model)
        try await client.send(.setCLISearchPath(CLISearchPath(folders: [])))
        await service.start()
        await window.reload()

        #expect(model.mode == .manual)
        await model.startSelected()
        #expect(model.active?.run == nil)

        model.itemCount = 3
        model.mode = .attended
        #expect(model.canStartSelected)

        let deadline = clock.now.addingTimeInterval(60)
        model.deadline = deadline
        model.boundKind = .until
        model.mode = .unattended
        await model.startSelected()
        let toolbarRequest = try #require(model.active?.request)
        #expect(toolbarRequest == RunRequest(mode: .unattended, bound: .until(deadline)))
        let first = try #require(model.active?.run)
        var liveRun = try #require(model.active)
        liveRun.running = true
        let reopenedToolbar = RunControlModel(client: client, clock: clock)
        reopenedToolbar.observe(liveRun)
        #expect(reopenedToolbar.mode == .unattended)
        #expect(reopenedToolbar.bound == .until(deadline))
        #expect(!reopenedToolbar.canStart)
        try await pollUntil(every: .milliseconds(10)) {
            await window.reload()
            return model.active?.running == false
        }
        #expect(model.active?.stop?.kind == .nothingEligible)

        model.mode = .manual
        let menu = MenuBarContent(accounts: .init(), clis: [], service: .connecting, runControl: model) { _, _ in }
        await menu.startUnattended()
        #expect(model.mode == .unattended)
        #expect(model.active?.request == toolbarRequest)
        #expect(model.active?.run != first)
        model.boundKind = .items
        #expect(model.bound == .items(3))
        await service.stop()
    }

    @Test func aScheduledRunWaitsUntilTheSelectedCodexResetAndTakesItOnce() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualClock()
        let scheduler = RunScheduler(store: try Store(folder: folder), clock: clock)
        let ledger = LedgerState(accounts: [
            .init(provider: .claudeCode, nextReset: clock.now),
            .init(provider: .codex, nextReset: clock.now.addingTimeInterval(60)),
        ])
        let model = RunControlModel(capture: .init(), now: clock.now)
        let reset = try #require(model.resets(in: ledger).first)
        #expect(model.resets(in: ledger).map(\.provider) == [.codex])
        let request = RunRequest(mode: .unattended, bound: .items(2))
        let schedule = try await scheduler.schedule(request, at: reset)

        async let start = scheduler.waitForStart(schedule)
        await clock.waitForSleepers()
        clock.advance(by: .seconds(59))
        #expect(try await scheduler.pending() == schedule)
        #expect(try await scheduler.history().map(\.kind) == [.scheduled])

        clock.advance(by: .seconds(1))
        let result = try await start
        let event = try #require(result)
        #expect(event.kind == .started)
        #expect(event.at == reset.at)
        #expect(event.request == request)
        #expect(try await scheduler.pending() == nil)
        #expect(try await scheduler.waitForStart(schedule) == nil)
    }

    @Test func reopeningRestoresTheScheduleAndCancelIsDurable() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualClock()
        let original = RunService(folder: folder, clock: clock)
        let first = ServiceClient(connector: InProcessServiceConnector(service: original))
        let reset = RunReset(provider: .codex, at: clock.now.addingTimeInterval(60))
        let model = RunControlModel(client: first, clock: clock)
        model.observe(try await first.state().hostedRun)
        model.mode = .unattended
        model.itemCount = 2
        await model.schedule(at: reset)
        let schedule = try #require(model.pending)
        await original.stop()

        let reopened = RunService(folder: folder, clock: clock)
        let second = ServiceClient(connector: InProcessServiceConnector(service: reopened))
        await reopened.start()
        let control = RunControlModel(client: second, clock: clock)
        control.observe(try await second.state().hostedRun)
        #expect(control.pending == schedule)
        #expect(control.mode == .unattended)
        #expect(control.bound == schedule.request.bound)
        #expect(!control.canStart)
        await control.cancel()
        #expect(control.pending == nil)
        #expect(control.canStart)
        await reopened.stop()

        clock.advance(to: reset.at)
        let final = RunScheduler(store: try Store(folder: folder), clock: clock)
        #expect(try await final.pending() == nil)
        #expect(try await final.waitForStart(schedule) == nil)
        let history = try await final.history()
        #expect(history.map(\.kind) == [.scheduled, .cancelled])
        #expect(history.last?.schedule == schedule)
        #expect(history.last?.at == schedule.reset.at.addingTimeInterval(-60))
    }

    @Test func elapsedBoundsAndStaleResetsDoNotStartWork() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualClock()
        let scheduler = RunScheduler(store: try Store(folder: folder), clock: clock)
        let reset = RunReset(provider: .codex, at: clock.now.addingTimeInterval(20))
        let request = RunRequest(mode: .unattended, bound: .until(reset.at))
        await #expect(throws: RunScheduler.Refusal.invalidBound) {
            try await scheduler.schedule(request, at: reset)
        }
        await #expect(throws: RunScheduler.Refusal.invalidBound) {
            try await scheduler.start(RunRequest(mode: .unattended, bound: .items(0)))
        }
        let valid = RunRequest(mode: .unattended, bound: .until(reset.at.addingTimeInterval(1)))
        let scheduled = try await scheduler.schedule(valid, at: reset)
        await #expect(throws: RunScheduler.Refusal.scheduleExists) { try await scheduler.schedule(valid, at: reset) }
        clock.advance(by: .seconds(22))
        #expect(try await scheduler.waitForStart(scheduled)?.kind == .expired)
        await #expect(throws: RunScheduler.Refusal.resetPassed) { try await scheduler.schedule(valid, at: reset) }
        #expect(try await scheduler.history().map(\.kind) == [.scheduled, .expired])
    }

    @Test func scenarioExportsTheResetAndFixtureRunTogether() async throws {
        let scenario = Repository.fixture("scenarios/run-at-reset.json")
        let export = try await ScenarioRunner().run(scenarioAt: scenario)
        let scheduler = try #require(export.runControlEvents)
        #expect(scheduler.map(\.kind) == [.scheduled, .started])
        let started = try #require(scheduler.last)
        let run = try #require(export.unattended?.first)
        #expect(started.at == started.schedule?.reset.at)
        #expect(run.items.count == 1)
        #expect(run.items.first?.accounts == [.codex])
        #expect(run.items.first?.at == started.at)
        #expect(run.stop.kind == .bound)
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func stringsCarryEveryLocale(_ locale: String) throws {
        let path = try #require(Bundle.module.path(forResource: locale, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        for key in RunControl.Strings.keys {
            #expect(RunControl.Strings.text(key, bundle: bundle) != key, "\(locale) \(key)")
        }
    }

    private func scratchFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("run-control-\(UUID())", isDirectory: true)
    }
}
