import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends. It stands in for the home folder the
/// command runs in, so no test reads the real one.
private struct TempFolder: ~Copyable {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-remoteci-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// The command line that runs the fake `ci-queue` on a fixture in `Tests/Fixtures/forge/`.
private func ciQueue(_ name: String) -> String {
    quoted(Repository.fixture("bin/ci-queue").path) + " " + quoted(Repository.fixture("forge/\(name)").path)
}

private func fixtureLines(_ name: String) throws -> [String] {
    try String(contentsOf: Repository.fixture("forge/\(name)"), encoding: .utf8)
        .split(separator: "\n").map(String.init)
}

private func date(_ text: String) -> Date {
    try! Date(text, strategy: .iso8601)
}

private let noon = date("2026-12-10T12:00:00Z")

@Suite struct RemoteCITests {
    @Test func theSaturatedFixtureGivesEachKindsRunningQueuedAndOldestWaitFromTheClock() async throws {
        let home = try TempFolder()
        let clock = ManualClock(now: noon)
        let ci = RemoteCI(settings: RemoteCISettings(command: ciQueue("ci-saturated.json")), clock: clock, home: home.url)
        let state = await ci.refresh()
        #expect(state.read.status == .fresh, "\(String(describing: state.read.failure))")
        #expect(state.runnerKinds(at: noon).map(\.name) == ["macos-latest", "ubuntu-latest"])
        // The oldest macOS job was queued at 10:55; the clock reads noon, so it has waited 65 minutes.
        #expect(state.runnerKind("macos-latest", at: noon) == RunnerKindReading(
            name: "macos-latest", running: 5, queued: 12, oldestWait: 3900, source: .reported, observedAt: noon,
            age: 0))
        let ubuntu = state.runnerKind("ubuntu-latest", at: noon)
        #expect((ubuntu.running, ubuntu.queued, ubuntu.oldestWait) == (2, 0, nil))
        #expect(ubuntu.sourceName == "reported")
        // The age grows with the clock; the oldest wait stays the one read.
        clock.advance(by: .seconds(120))
        let later = await ci.state.runnerKind("macos-latest", at: clock.now)
        #expect(later.age == 120)
        #expect(later.oldestWait == 3900)
        #expect(later.stale == false)
    }

    @Test func withNoCommandSetEveryRunnerKindReadsNoDataNotZero() async throws {
        let runner = FakeProcessRunner { _ in .exits(0) }
        let clock = ManualClock(now: noon)
        let ci = RemoteCI(settings: RemoteCISettings(), runner: runner, clock: clock)
        let state = await ci.readIfDue()
        await ci.refresh()
        #expect(runner.requests.isEmpty)
        #expect(state.read.status == .notSet)
        #expect(state.runnerKinds(at: noon).isEmpty)
        for name in ["macos-latest", "ubuntu-latest", "xcode-27"] {
            let kind = state.runnerKind(name, at: noon)
            #expect(kind == RunnerKindReading(name: name))
            #expect(kind.sourceName == "no data")
            #expect(!kind.hasData)
            #expect(kind.running == nil && kind.queued == nil && kind.age == nil)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(state.runnerKind("macos-latest", at: noon)), as: UTF8.self)
        #expect(json == #"{"name":"macos-latest","source":"no data"}"#)
        // The read loop runs nothing either, and looks again each interval.
        let loop = Task { await ci.run() }
        await clock.waitForSleepers()
        clock.advance(by: .seconds(180))
        await clock.waitForSleepers()
        #expect(runner.requests.isEmpty)
        loop.cancel()
        await loop.value
    }

    @Test func aKindTheCommandLeavesOutReadsNoDataNotIdle() async throws {
        let home = try TempFolder()
        let ci = RemoteCI(
            settings: RemoteCISettings(command: ciQueue("ci-idle.json")), clock: ManualClock(now: noon), home: home.url)
        let state = await ci.refresh()
        #expect(state.runnerKind("macos-latest", at: noon).queued == 0)
        #expect(state.runnerKind("xcode-27", at: noon).sourceName == "no data")
    }

    @Test func aFailingCommandKeepsThePreviousReadingMarkedStaleWithItsAgeAndShowsItsError() async throws {
        let saturated = try fixtureLines("ci-saturated.json")
        let calls = Counter()
        let runner = FakeProcessRunner { _ in
            calls.next() == 0 ? .exits(0, lines: saturated) : .exits(2, stderr: "gh: API rate limit exceeded\n")
        }
        let clock = ManualClock(now: noon)
        let ci = RemoteCI(settings: RemoteCISettings(command: "ci-queue"), runner: runner, clock: clock)
        await ci.refresh()
        clock.advance(by: .seconds(180))
        let state = await ci.readIfDue()
        #expect(runner.requests.count == 2)
        #expect(state.read.status == .stale)
        #expect(state.read.failure == CommandFailure(
            at: clock.now, problem: .exited(2, stderr: "gh: API rate limit exceeded")))
        #expect(state.read.failure?.description == "exited 2: gh: API rate limit exceeded")
        #expect(state.age(at: clock.now) == 180)
        let macos = state.runnerKind("macos-latest", at: clock.now)
        #expect((macos.queued, macos.running, macos.oldestWait) == (12, 5, 3900))
        #expect(macos.stale)
        #expect(macos.age == 180)
        #expect(macos.observedAt == noon)
    }

    @Test func aCommandThatHasNeverSucceededReadsFailedWithNoDataAnywhere() async throws {
        let runner = FakeProcessRunner { _ in .exits(0, lines: ["not json"]) }
        let ci = RemoteCI(settings: RemoteCISettings(command: "ci-queue"), runner: runner, clock: ManualClock(now: noon))
        let state = await ci.refresh()
        #expect(state.read.status == .failed)
        #expect(state.read.failure?.description.hasPrefix("unreadable output: not JSON") == true)
        #expect(state.runnerKind("macos-latest", at: noon).sourceName == "no data")
    }

    @Test func aSecondReadHappensOnlyOnceTheIntervalHasPassedOnTheClock() async throws {
        let idle = try fixtureLines("ci-idle.json")
        let runner = FakeProcessRunner { _ in .exits(0, lines: idle) }
        let clock = ManualClock(now: noon)
        let ci = RemoteCI(settings: RemoteCISettings(command: "ci-queue"), runner: runner, clock: clock)
        #expect(await ci.nextReadAt == noon)
        await ci.readIfDue()
        #expect(runner.requests.count == 1)
        await ci.readIfDue()
        #expect(runner.requests.count == 1)
        clock.advance(by: .seconds(179))
        await ci.readIfDue()
        #expect(runner.requests.count == 1)
        clock.advance(by: .seconds(1))
        let state = await ci.readIfDue()
        #expect(runner.requests.count == 2)
        #expect(state.reading?.observedAt == noon.addingTimeInterval(180))
        // The interval is a setting.
        await ci.update(RemoteCISettings(command: "ci-queue", intervalMinutes: 5))
        clock.advance(by: .seconds(180))
        await ci.readIfDue()
        #expect(runner.requests.count == 2)
        clock.advance(by: .seconds(120))
        await ci.readIfDue()
        #expect(runner.requests.count == 3)
    }

    @Test func theReadLoopSleepsOnTheClockBetweenReads() async throws {
        let idle = try fixtureLines("ci-idle.json")
        let runner = FakeProcessRunner { _ in .exits(0, lines: idle) }
        let clock = ManualClock(now: noon)
        let ci = RemoteCI(settings: RemoteCISettings(command: "ci-queue"), runner: runner, clock: clock)
        let loop = Task { await ci.run() }
        await clock.waitForSleepers()
        #expect(runner.requests.count == 1)
        clock.advance(by: .seconds(179))
        #expect(runner.requests.count == 1)
        clock.advance(by: .seconds(1))
        await clock.waitForSleepers()
        #expect(runner.requests.count == 2)
        loop.cancel()
        await loop.value
    }

    @Test func aChangedCommandDropsItsOldReadingAndReadsAtOnce() async throws {
        let home = try TempFolder()
        let clock = ManualClock(now: noon)
        let ci = RemoteCI(settings: RemoteCISettings(command: ciQueue("ci-saturated.json")), clock: clock, home: home.url)
        await ci.refresh()
        await ci.update(RemoteCISettings(command: ciQueue("ci-idle.json")))
        #expect(await ci.state.reading == nil)
        #expect(await ci.state.read.status == .notRead)
        let state = await ci.readIfDue()
        #expect(state.runnerKind("macos-latest", at: noon).queued == 0)
        await ci.update(RemoteCISettings())
        #expect(await ci.state.read.status == .notSet)
    }

    @Test func aBadRowIsRefusedAndTheRestKept() throws {
        let output = """
            {"format": 1, "extra": true, "runnerKinds": [
              {"name": "macos-latest", "running": 1, "queued": 3, "oldestQueuedAt": "2026-12-10T11:00:00Z"},
              {"name": "ubuntu-latest", "running": -1, "queued": 0},
              {"name": "xcode-27", "running": 0, "queued": 2},
              {"name": "macos-latest", "running": 0, "queued": 0},
              {"running": 0, "queued": 0}
            ]}
            """
        guard case .success(let read) = RemoteCICommandAdapter.parse(output) else {
            Issue.record("the output did not parse")
            return
        }
        #expect(read.runnerKinds == [RunnerQueue(
            name: "macos-latest", running: 1, queued: 3, oldestQueuedAt: date("2026-12-10T11:00:00Z"))])
        #expect(read.refused.map(\.index) == [1, 2, 3, 4])
        #expect(read.refused[0].reason == "'running' is negative")
        #expect(read.refused[1].reason == "'oldestQueuedAt' is missing")
        #expect(read.refused[2].reason == "repeats an earlier row's id")
        #expect(read.refused[3].reason == "'name' is missing")
    }

    @Test func outputThatIsNotAQueueOrIsOfANewerFormatIsUnreadable() {
        #expect(RemoteCICommandAdapter.parse(#"{"format": 2, "runnerKinds": []}"#)
            == .failure(.unreadable("format 2 is newer than the 1 this build reads")))
        #expect(RemoteCICommandAdapter.parse(#"{"format": 1}"#) == .failure(.unreadable("'runnerKinds' is missing")))
        guard case .failure(.unreadable(let reason)) = RemoteCICommandAdapter.parse("[") else {
            Issue.record("half a document parsed")
            return
        }
        #expect(reason.hasPrefix("not JSON"))
    }

    @Test func theSnapshotCarriesTheReadingSoAViewCanBeCapturedFromIt() async throws {
        let home = try TempFolder()
        let ci = RemoteCI(
            settings: RemoteCISettings(command: ciQueue("ci-saturated.json")), clock: ManualClock(now: noon),
            home: home.url)
        let state = await ci.refresh()
        let snapshot = CroisquesseinSnapshot(now: noon.addingTimeInterval(60), remoteCI: state)
        let decoded = try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(snapshot))
        #expect(decoded == snapshot)
        let now = try #require(decoded.now)
        #expect(decoded.remoteCI.runnerKind("macos-latest", at: now).queued == 12)
        #expect(decoded.remoteCI.runnerKind("macos-latest", at: now).age == 60)
        // A hand-written state file names only what it shows.
        let file = """
            {"version": 1, "now": "2026-12-10T12:10:00Z", "remoteCI": {
              "read": {"isSet": true, "readAt": "2026-12-10T12:00:00Z",
                       "failure": {"at": "2026-12-10T12:09:00Z", "problem": {"timedOut": {}}}},
              "reading": {"observedAt": "2026-12-10T12:00:00Z", "runnerKinds": [
                {"name": "macos-latest", "running": 5, "queued": 12, "oldestQueuedAt": "2026-12-10T10:55:00Z"}]}}}
            """
        let stale = try CroisquesseinSnapshot.decode(from: Data(file.utf8))
        let kind = stale.remoteCI.runnerKind("macos-latest", at: try #require(stale.now))
        #expect(stale.remoteCI.read.status == .stale)
        #expect((kind.queued, kind.oldestWait, kind.age, kind.stale) == (12, 3900, 600, true))
        // A state file from before S-69 still decodes, with no data for any kind.
        let old = try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1}"#.utf8))
        #expect(old.remoteCI == RemoteCIState())
        #expect(old.remoteCI.runnerKind("macos-latest", at: nil).sourceName == "no data")
    }

    @Test func theSettingsAreStoredWithTheDefaultIntervalUntilSet() async throws {
        let folder = try TempFolder()
        let store = try Store(folder: folder.url)
        #expect(try await store.remoteCISettings() == RemoteCISettings(command: "", intervalMinutes: 3))
        let settings = RemoteCISettings(command: "ci-queue --account example", intervalMinutes: 5)
        try await store.setRemoteCISettings(settings)
        #expect(try await store.remoteCISettings() == settings)
        #expect(try JSONDecoder().decode(RemoteCISettings.self, from: Data("{}".utf8)) == RemoteCISettings())
        #expect(RemoteCISettings(intervalMinutes: 0).interval == .seconds(60))
        await store.close()
    }

    @Test func theRemoteCIScenarioExportsBothFixturesReadingsWithSourceAndAge() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/remote-ci.json"))
        let records = try #require(export.remoteCI)
        #expect(records.map(\.step) == [
            "read remote CI ../forge/ci-saturated.json", "advance 90s", "read remote CI ../forge/ci-idle.json",
            "advance 180s",
        ])
        #expect(records.map(\.status) == [.fresh, .fresh, .fresh, .fresh])
        #expect(records.map(\.ageSeconds) == [0, 90, 0, 180])
        let saturated = try #require(records[1].runnerKinds.first)
        #expect((saturated.name, saturated.running, saturated.queued, saturated.oldestWait) == ("macos-latest", 5, 12, 3900))
        #expect(saturated.sourceName == "reported")
        #expect(saturated.age == 90)
        let idle = records[3].runnerKinds
        #expect(idle.map(\.queued) == [0, 0])
        #expect(idle.map(\.sourceName) == ["reported", "reported"])
        #expect(idle.map(\.age) == [180, 180])
        let json = String(decoding: try ScenarioRunner.encode(export), as: UTF8.self)
        #expect(json.contains(#""source" : "reported""#))
        #expect(json.contains(#""ageSeconds" : 180"#))
    }
}

/// Counts calls across the fake runner's closure.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int {
        lock.withLock {
            defer { value += 1 }
            return value
        }
    }
}
