import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

@MainActor @Suite struct RunControlTests {
    @Test func modesAndBoundsUseTheSameToolbarAndMenuModel() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualClock()
        let scheduler = RunScheduler(store: try Store(folder: folder), clock: clock)
        let model = RunControlModel(scheduler: scheduler, clock: clock)

        #expect(model.mode == .manual)
        await model.startSelected()
        #expect(try await scheduler.history().isEmpty)

        model.itemCount = 3
        model.mode = .attended
        await model.startSelected()
        #expect(model.lastEvent?.request == RunRequest(mode: .attended, bound: .items(3)))

        let deadline = clock.now.addingTimeInterval(60)
        model.deadline = deadline
        model.boundKind = .until
        model.mode = .unattended
        await model.startSelected()
        let toolbarRequest = try #require(model.lastEvent?.request)
        #expect(toolbarRequest == RunRequest(mode: .unattended, bound: .until(deadline)))

        model.mode = .manual
        let menu = MenuBarContent(accounts: .init(), clis: [], service: .connecting, runControl: model) { _, _ in }
        await menu.startUnattended()
        #expect(model.mode == .unattended)
        #expect(model.lastEvent?.request == toolbarRequest)

        model.boundKind = .items
        #expect(model.bound == .items(3))
        #expect(try await scheduler.history().map(\.request) == [
            RunRequest(mode: .attended, bound: .items(3)), toolbarRequest, toolbarRequest,
        ])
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
        let model = RunControlModel(scheduler: scheduler, clock: clock)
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
        let store = try Store(folder: folder)
        let original = RunScheduler(store: store, clock: clock)
        let reset = RunReset(provider: .codex, at: clock.now.addingTimeInterval(60))
        var control: RunControlModel? = RunControlModel(scheduler: original, clock: clock)
        control?.mode = .attended
        await control?.schedule(at: reset)
        let schedule = try #require(control?.pending)
        control = nil
        await store.close()

        let reopened = try Store(folder: folder)
        let scheduler = RunScheduler(store: reopened, clock: clock)
        let model = RunControlModel(scheduler: scheduler, clock: clock)
        await model.restore()
        #expect(model.pending == schedule)
        #expect(model.mode == .attended)
        #expect(model.bound == schedule.request.bound)
        #expect(!model.canStart)
        await model.cancel()
        #expect(model.pending == nil)
        #expect(model.canStart)
        await reopened.close()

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
