import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends.
private struct TempFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

private func usageFixture(_ name: String) -> URL { Repository.fixture("usage/\(name)") }

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

/// The fixtures' moment: 2026-12-10T12:00:00Z.
private func fixtureClock() -> ManualClock { ManualClock(now: date("2026-12-10T12:00:00Z")) }

/// A ledger over a fresh store in `folder`, reading `sources`.
private func makeLedger(in folder: URL, sources: [any UsageSource], clock: ManualClock) async throws -> Ledger {
    try await Ledger(store: Store(folder: folder.appendingPathComponent("store")), sources: sources, clock: clock)
}

@Suite struct UsageSourceTests {
    @Test func claudesStatusFileGivesBothWindowsWithTheirResetsTaggedReported() async throws {
        let clock = fixtureClock()
        let read = await ClaudeUsageSource(file: usageFixture("claude-status-both.json"), clock: clock).read()
        let snapshot = try #require(read.snapshot, "\(read)")
        #expect(snapshot == UsageSnapshot(
            provider: .claudeCode, source: .reported, observedAt: date("2026-12-10T12:00:00Z"),
            windows: [
                UsageWindow(kind: .fiveHour, usedPercent: 23.5, resetsAt: date("2026-12-10T15:00:00Z")),
                UsageWindow(kind: .weekly, usedPercent: 41.2, resetsAt: date("2026-12-14T00:00:00Z")),
            ]))
    }

    @Test func aStatusFileWithoutTheSevenDayWindowGivesFiveHourOnlyAndWeeklyReadsNoData() async throws {
        let folder = try TempFolder()
        let clock = fixtureClock()
        let source = ClaudeUsageSource(file: usageFixture("claude-status-five-hour.json"), clock: clock)
        let snapshot = try #require(await source.read().snapshot)
        #expect(snapshot.windows.map(\.kind) == [.fiveHour])
        #expect(snapshot.window(.fiveHour)?.usedPercent == 64)

        let state = try await makeLedger(in: folder.url, sources: [source], clock: clock).refresh()
        let claude = try #require(state.account(.claudeCode))
        #expect(claude.window(.fiveHour).sourceName == "reported")
        #expect(claude.window(.fiveHour).usedPercent == 64)
        #expect(claude.window(.weekly).hasData == false)
        #expect(claude.window(.weekly).sourceName == "no data")
        #expect(claude.window(.weekly).resetsAt == nil)
    }

    @Test func aMalformedStatusFileGivesAnErrorAndTheLastGoodSnapshotIsKept() async throws {
        let folder = try TempFolder()
        let clock = fixtureClock()
        let file = folder.url.appendingPathComponent("status.json")
        try FileManager.default.copyItem(at: usageFixture("claude-status-both.json"), to: file)
        let source = ClaudeUsageSource(file: file, clock: clock)
        let ledger = try await makeLedger(in: folder.url, sources: [source], clock: clock)
        let good = try #require(await ledger.refresh().account(.claudeCode)?.snapshot)

        clock.advance(by: .seconds(300))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: usageFixture("claude-status-malformed.json"), to: file)
        let read = await source.read()
        guard case .failed(let reason) = read else { Issue.record("expected a failure, got \(read)"); return }
        #expect(reason.contains("is not Claude Code's status JSON"))

        let claude = try #require(await ledger.refresh().account(.claudeCode))
        #expect(claude.snapshot == good)
        #expect(claude.window(.fiveHour).usedPercent == 23.5)
        #expect(claude.failure?.at == date("2026-12-10T12:05:00Z"))
        #expect(claude.failure?.reason.contains("status.json") == true)
    }

    @Test func aWindowWithTheWrongTypeIsAFailureNamingTheField() async throws {
        let folder = try TempFolder()
        let file = folder.url.appendingPathComponent("status.json")
        try Data(#"{"rate_limits": {"five_hour": {"used_percentage": "most"}}}"#.utf8).write(to: file)
        let read = await ClaudeUsageSource(file: file, clock: fixtureClock()).read()
        guard case .failed(let reason) = read else { Issue.record("expected a failure, got \(read)"); return }
        #expect(reason.contains("rate_limits.five_hour.used_percentage"))
    }

    @Test func noStatusFileOrNoRateLimitsYetGivesNothingAndNoError() async throws {
        let folder = try TempFolder()
        let clock = fixtureClock()
        let file = folder.url.appendingPathComponent("status.json")
        guard case .nothing(let missing) = await ClaudeUsageSource(file: file, clock: clock).read() else {
            Issue.record("a missing file is not an error"); return
        }
        #expect(missing.contains("no status file"))

        // Before a session's first API response, and for an account without a subscription.
        try Data(#"{"model": {"id": "claude-sonnet-4-5"}}"#.utf8).write(to: file)
        guard case .nothing(let empty) = await ClaudeUsageSource(file: file, clock: clock).read() else {
            Issue.record("a file with no rate_limits is not an error"); return
        }
        #expect(empty.contains("no rate_limits"))
    }

    @Test func readingTheSameBytesAgainKeepsTheirFirstTimeAndNewBytesTakeTheClocksTime() async throws {
        let folder = try TempFolder()
        let clock = fixtureClock()
        let file = folder.url.appendingPathComponent("status.json")
        try FileManager.default.copyItem(at: usageFixture("claude-status-both.json"), to: file)
        let source = ClaudeUsageSource(file: file, clock: clock)
        let first = try #require(await source.read().snapshot)
        clock.advance(by: .seconds(60))
        #expect(await source.read().snapshot == first)

        try FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: usageFixture("claude-status-five-hour.json"), to: file)
        #expect(await source.read().snapshot?.observedAt == date("2026-12-10T12:01:00Z"))
    }

    @Test func theNewestCodexSampleAcrossNestedFoldersWins() async throws {
        let read = await CodexUsageSource(sessions: usageFixture("codex-sessions")).read()
        let snapshot = try #require(read.snapshot, "\(read)")
        // The long session that began on 9 December wrote the newest sample, at 11:59:00.5, after
        // the 10 December session's 11:30 one. That session's later `rate_limits: null` line and
        // its cut-off last line hold no sample.
        #expect(snapshot == UsageSnapshot(
            provider: .codex, source: .reported, observedAt: date("2026-12-10T11:59:00Z").addingTimeInterval(0.5),
            windows: [
                UsageWindow(kind: .fiveHour, usedPercent: 37.5, resetsAt: date("2026-12-10T16:30:00Z")),
                UsageWindow(kind: .weekly, usedPercent: 18, resetsAt: date("2026-12-15T09:00:00Z")),
            ]))
    }

    @Test func aWeeklyOnlyCodexSampleLeavesFiveHourWithNoData() async throws {
        let folder = try TempFolder()
        let source = CodexUsageSource(sessions: usageFixture("codex-weekly-only"))
        let snapshot = try #require(await source.read().snapshot)
        #expect(snapshot.windows == [
            UsageWindow(kind: .weekly, usedPercent: 55, resetsAt: date("2026-12-13T09:00:00Z")),
        ])

        let codex = try #require(try await makeLedger(in: folder.url, sources: [source], clock: fixtureClock())
            .refresh().account(.codex))
        #expect(codex.window(.fiveHour).sourceName == "no data")
        #expect(codex.window(.weekly).sourceName == "reported")
        #expect(codex.window(.weekly).usedPercent == 55)
    }

    @Test func codexWindowsAreNamedByLengthOrByPositionAndAnOlderResetInSecondsIsRead() throws {
        let line = #"""
            {"timestamp":"2026-12-10T11:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":5,"resets_in_seconds":600},"secondary":{"used_percent":9,"window_minutes":10080},"credits":null}}}
            """#
        let snapshot = try #require(CodexUsageSource.sample(line))
        #expect(snapshot.windows == [
            UsageWindow(kind: .fiveHour, usedPercent: 5, resetsAt: date("2026-12-10T11:10:00Z")),
            UsageWindow(kind: .weekly, usedPercent: 9),
        ])
        let unknownLength = #"""
            {"timestamp":"2026-12-10T11:00:00Z","payload":{"rate_limits":{"primary":{"used_percent":5,"window_minutes":60}}}}
            """#
        #expect(CodexUsageSource.sample(unknownLength) == nil)
    }

    @Test func noSessionsFolderGivesNothingAndAFileInItsPlaceIsAFailure() async throws {
        let folder = try TempFolder()
        let missing = folder.url.appendingPathComponent("sessions")
        guard case .nothing = await CodexUsageSource(sessions: missing).read() else {
            Issue.record("a missing folder is not an error"); return
        }
        try Data().write(to: missing)
        guard case .failed(let reason) = await CodexUsageSource(sessions: missing).read() else {
            Issue.record("a file is not a sessions folder"); return
        }
        #expect(reason.contains("is not a folder"))
        let empty = folder.url.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        guard case .nothing(let why) = await CodexUsageSource(sessions: empty).read() else {
            Issue.record("an empty folder is not an error"); return
        }
        #expect(why.contains("no rate_limits sample"))
    }

    @Test func eachAdaptersReadUsageGivesItsSourcesSnapshot() async throws {
        let clock = fixtureClock()
        let claude = ClaudeAdapter(
            executable: Repository.fixture("bin/claude"), runner: FakeProcessRunner { _ in .exits(0) }, clock: clock,
            environment: [:], usage: ClaudeUsageSource(file: usageFixture("claude-status-both.json"), clock: clock))
        #expect(await claude.readUsage()?.window(.weekly)?.usedPercent == 41.2)
        let codex = CodexAdapter(
            executable: Repository.fixture("bin/codex"), runner: FakeProcessRunner { _ in .exits(0) }, clock: clock,
            environment: [:], usage: CodexUsageSource(sessions: usageFixture("codex-sessions")))
        #expect(await codex.readUsage()?.window(.fiveHour)?.usedPercent == 37.5)
        let malformed = ClaudeAdapter(
            executable: Repository.fixture("bin/claude"), runner: FakeProcessRunner { _ in .exits(0) }, clock: clock,
            environment: [:], usage: ClaudeUsageSource(file: usageFixture("claude-status-malformed.json"), clock: clock))
        #expect(await malformed.readUsage() == nil)
    }
}
