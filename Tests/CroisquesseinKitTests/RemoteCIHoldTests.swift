@testable import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

struct RemoteCIHoldTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let mac = "fixtures/mac"
    private let linux = "fixtures/linux"

    private func reading(_ queued: Int, observedAt: Date? = nil, stale: Bool = false) -> RemoteCIState {
        let observedAt = observedAt ?? now
        var read = CommandRead(isSet: true, readAt: observedAt)
        if stale { read.failure = CommandFailure(at: now, problem: .timedOut) }
        return RemoteCIState(read: read, reading: RemoteCIReading(observedAt: observedAt, runnerKinds: [
            RunnerQueue(name: "macos-latest", running: 1, queued: queued, oldestQueuedAt: observedAt),
            RunnerQueue(name: "ubuntu-latest", running: 1, queued: 0)
        ]))
    }

    @Test func thresholdsApplyOnlyToTheRepositoriesRunnerKind() {
        let clock = ManualClock(now: now)
        let settings = RemoteCISettings(repositoryRunners: [linux: "ubuntu-latest"])
        let full = reading(12)
        #expect(RemoteCIHold(repository: mac, state: full, settings: settings, at: clock.now) == .saturated(
            runner: "macos-latest", queued: 12, threshold: 5, recheckAt: now.addingTimeInterval(180)))
        #expect(RemoteCIHold(repository: linux, state: full, settings: settings, at: clock.now) == .available)
        for count in [4, 5] {
            #expect(RemoteCIHold(repository: mac, state: reading(count), settings: settings, at: clock.now) == .available)
        }
    }

    @Test func absentFailedAndAgedReadingsAreUnknown() {
        let clock = ManualClock(now: now)
        let settings = RemoteCISettings()
        let ageLimit = 3 * settings.interval.timeInterval
        for state in [RemoteCIState(), reading(12, stale: true), reading(12, observedAt: now.addingTimeInterval(-ageLimit))] {
            #expect(RemoteCIHold(repository: mac, state: state, settings: settings, at: clock.now)
                    == .unknown(runner: "macos-latest"))
        }
    }

    @Test func oldSettingsKeepTheDefaultAndNewSettingsRoundTrip() throws {
        let decoder = JSONDecoder()
        let old = try decoder.decode(RemoteCISettings.self, from: Data(#"{"command":"ci-queue","intervalMinutes":4}"#.utf8))
        #expect(old.threshold == 5)
        #expect(old.runnerKind(for: mac) == "macos-latest")
        let updated = RemoteCISettings(threshold: 8, repositoryRunners: [linux: "ubuntu-latest", mac: " "])
        #expect(try decoder.decode(RemoteCISettings.self, from: JSONEncoder().encode(updated)) == updated)
        #expect(updated.runnerKind(for: mac) == "macos-latest")
    }

    @Test(arguments: [false, true])
    func noDataOrAnExpiredReadingStartsWorkAndLogsUnknown(expired: Bool) async throws {
        let bench = try await RunLoopBench.make()
        let clock = bench.clock
        let state = expired
            ? reading(12, observedAt: clock.now.addingTimeInterval(-3 * RemoteCISettings().interval.timeInterval))
            : RemoteCIState()
        let loop = try await bench.loop(.items(1), remoteCIState: { state })
        #expect(try await loop.run().taken == 1)
        let dispatch = try await bench.store.decisions(item: "S-901").first { $0.kind == .dispatch }
        #expect(dispatch?.reason.contains("remote CI unknown (macos-latest)") == true)
    }

    @Test func theFirstRequiredCheckDefinesTheWait() {
        let optional = PullRequestStatus.Check(
            name: "lint", state: .passed, queuedAt: now, startedAt: now, required: false)
        let required = PullRequestStatus.Check(
            name: "test", state: .passed, queuedAt: now, startedAt: now.addingTimeInterval(20), required: true)
        let later = PullRequestStatus.Check(
            name: "package", state: .passed, queuedAt: now, startedAt: now.addingTimeInterval(40))
        let untimed = PullRequestStatus.Check(name: "test", state: .passed, required: true)
        let reversed = PullRequestStatus.Check(
            name: "test", state: .passed, queuedAt: now.addingTimeInterval(20), startedAt: now)
        for invalid in [untimed, reversed] {
            let status = PullRequestStatus(state: .merged, autoMerge: false, mergeState: .clean, checks: [invalid, later])
            #expect(status.firstRequiredRunnerWait == nil)
        }
        let status = PullRequestStatus(
            state: .merged, autoMerge: false, mergeState: .clean, checks: [optional, required, later])
        #expect(status.firstRequiredRunnerWait == 20)
    }

    @Test func anUnattendedRunTakesUbuntuAndRechecksTheHeldMacRepository() async throws {
        let bench = try await RunLoopBench.make()
        try bench.writeQueue(["S-901", "S-902"], repositories: ["S-901": mac, "S-902": linux])
        let settings = RemoteCISettings(repositoryRunners: [linux: "ubuntu-latest"])
        try await bench.store.setRemoteCISettings(settings)
        let clock = bench.clock
        let startedAt = clock.now
        let saturated = reading(12, observedAt: startedAt)
        let free = reading(4, observedAt: startedAt.addingTimeInterval(settings.interval.timeInterval))
        let loop = try await bench.loop(.items(2), remoteCIState: {
            clock.now >= startedAt.addingTimeInterval(settings.interval.timeInterval) ? free : saturated
        })
        let stop = try await loop.run()
        #expect(stop.kind == .bound)
        #expect(await loop.items.map(\.item) == ["S-902", "S-901"])
        #expect(try await bench.store.decisions(item: "S-901").contains {
            $0.kind == .wait && $0.reason.contains("remote CI saturated")
        })
        #expect(clock.now >= startedAt.addingTimeInterval(settings.interval.timeInterval))
    }

    @Test func theScenarioExportsTheHoldReleaseAndConfirmedRunnerWait() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/remote-ci-hold.json"))
        let dispatches = try #require(export.dispatches)
        #expect(dispatches.map(\.outcome) == ["refused", "started"])
        #expect(dispatches.first?.refusals == ["remote CI saturated (macos-latest: 12 queued, threshold 5)"])
        #expect(dispatches.last?.decision?.contains("remote CI available") == true)
        #expect(export.decisions?.map(\.kind) == [.wait, .dispatch])
        #expect(export.outcomes?.last?.next == "closed")
        #expect(export.outcomes?.last?.runnerWaitSeconds == 60)
    }
}
