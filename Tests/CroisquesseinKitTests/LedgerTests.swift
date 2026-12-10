import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends.
private struct TempFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-ledger-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

/// A source that gives whatever the test last set.
private final class ScriptedSource: UsageSource, @unchecked Sendable {
    let provider: Provider
    private let lock = NSLock()
    private var next: UsageRead

    init(_ provider: Provider, _ read: UsageRead) {
        self.provider = provider
        next = read
    }

    func set(_ read: UsageRead) { lock.withLock { next = read } }

    func read() async -> UsageRead { lock.withLock { next } }
}

private func codexSnapshot(at time: String, fiveHour: Double, weekly: Double? = nil) -> UsageSnapshot {
    var windows = [UsageWindow(kind: .fiveHour, usedPercent: fiveHour, resetsAt: date("2026-12-10T16:30:00Z"))]
    if let weekly { windows.append(UsageWindow(kind: .weekly, usedPercent: weekly, resetsAt: nil)) }
    return UsageSnapshot(provider: .codex, source: .reported, observedAt: date(time), windows: windows)
}

@Suite struct LedgerTests {
    @Test func snapshotsAreStoredWithSourceAndTimeAndHistorySurvivesReopeningTheStore() async throws {
        let folder = try TempFolder()
        let storeFolder = folder.url.appendingPathComponent("store")
        let clock = ManualClock(now: date("2026-12-10T12:00:00Z"))
        let first = codexSnapshot(at: "2026-12-10T11:30:00.250Z", fiveHour: 30, weekly: 17.25)
        let second = codexSnapshot(at: "2026-12-10T11:59:00Z", fiveHour: 37.5)
        let source = ScriptedSource(.codex, .snapshot(first))
        var store = try Store(folder: storeFolder)
        let ledger = try await Ledger(store: store, sources: [source], clock: clock)
        await ledger.refresh()
        source.set(.snapshot(second))
        clock.advance(by: .seconds(60))
        let state = await ledger.refresh()
        #expect(state.account(.codex)?.snapshot == second)
        #expect(state.account(.codex)?.readAt == date("2026-12-10T12:01:00Z"))
        // Reading the same sample again stores it once.
        await ledger.refresh()
        await store.close()

        store = try Store(folder: storeFolder)
        #expect(try await store.usageHistory(for: .codex) == [first, second])
        #expect(try await store.usageHistory(for: .claudeCode).isEmpty)
        let history = try await store.usageHistory(for: .codex)
        #expect(history.map(\.source) == [.reported, .reported])
        #expect(history.first?.observedAt == date("2026-12-10T11:30:00.250Z"))
        #expect(history.first?.window(.weekly)?.usedPercent == 17.25)
        #expect(history.first?.window(.fiveHour)?.resetsAt == date("2026-12-10T16:30:00Z"))

        let reopened = try await Ledger(store: store, sources: [], clock: clock)
        let codex = try #require(await reopened.state.account(.codex))
        #expect(codex.snapshot == second)
        #expect(codex.window(.fiveHour).usedPercent == 37.5)
        #expect(codex.window(.weekly).sourceName == "no data")
        #expect(codex.note == "no usage source set")
    }

    @Test func anOlderSampleIsStoredButNeverReplacesTheNewestOne() async throws {
        let folder = try TempFolder()
        let clock = ManualClock(now: date("2026-12-10T12:00:00Z"))
        let newer = codexSnapshot(at: "2026-12-10T11:59:00Z", fiveHour: 37.5)
        let older = codexSnapshot(at: "2026-12-10T11:00:00Z", fiveHour: 20)
        let source = ScriptedSource(.codex, .snapshot(newer))
        let store = try Store(folder: folder.url)
        let ledger = try await Ledger(store: store, sources: [source], clock: clock)
        await ledger.refresh()
        source.set(.snapshot(older))
        #expect(await ledger.refresh().account(.codex)?.snapshot == newer)
        #expect(try await store.usageHistory(for: .codex) == [older, newer])
    }

    @Test func nothingToReadKeepsTheSnapshotClearsAFailureAndSaysWhy() async throws {
        let folder = try TempFolder()
        let clock = ManualClock(now: date("2026-12-10T12:00:00Z"))
        let snapshot = codexSnapshot(at: "2026-12-10T11:59:00Z", fiveHour: 37.5)
        let source = ScriptedSource(.codex, .snapshot(snapshot))
        let ledger = try await Ledger(store: Store(folder: folder.url), sources: [source], clock: clock)
        await ledger.refresh()
        source.set(.failed("cannot read the logs"))
        #expect(await ledger.refresh().account(.codex)?.failure?.reason == "cannot read the logs")
        source.set(.nothing("no rate_limits sample in the Codex session logs yet"))
        let codex = try #require(await ledger.refresh().account(.codex))
        #expect(codex.failure == nil)
        #expect(codex.snapshot == snapshot)
        #expect(codex.note == "no rate_limits sample in the Codex session logs yet")
    }

    @Test func aFreshLedgerReadsNoDataForEveryWindowOfEveryAccount() async throws {
        let folder = try TempFolder()
        let ledger = try await Ledger(store: Store(folder: folder.url), sources: [], clock: ManualClock())
        let state = await ledger.state
        #expect(state.accounts.map(\.provider) == Provider.allCases)
        for account in state.accounts {
            #expect(account.windows.map(\.kind) == [.fiveHour, .weekly])
            #expect(account.windows.allSatisfy { !$0.hasData && $0.sourceName == "no data" })
        }
    }

    @Test func usageSettingsDefaultToEachCLIsOwnPathsAndRoundTrip() async throws {
        let folder = try TempFolder()
        let store = try Store(folder: folder.url)
        #expect(try await store.usageSettings() == UsageSettings(
            claudeStatusFile: "~/.claude/croisquessein-status.json", codexSessions: "~/.codex/sessions"))
        let settings = UsageSettings(claudeStatusFile: "/tmp/status.json", codexSessions: "")
        try await store.setUsageSettings(settings)
        #expect(try await store.usageSettings() == settings)

        let home = URL(fileURLWithPath: "/Users/someone")
        let sources = UsageSettings().sources(home: home, clock: ManualClock())
        #expect(sources.map(\.provider) == [.claudeCode, .codex])
        #expect((sources[0] as? ClaudeUsageSource)?.file.path == "/Users/someone/.claude/croisquessein-status.json")
        #expect((sources[1] as? CodexUsageSource)?.sessions.path == "/Users/someone/.codex/sessions")
        #expect(settings.sources(home: home, clock: ManualClock()).map(\.provider) == [.claudeCode])
    }

    @Test func theLedgerRidesInTheSnapshotAndAMissingWindowIsWrittenNoData() throws {
        let snapshot = codexSnapshot(at: "2026-12-10T11:59:00Z", fiveHour: 37.5)
        let state = LedgerState(accounts: [AccountUsage(provider: .claudeCode), AccountUsage(provider: .codex, snapshot: snapshot)])
        let data = try JSONEncoder().encode(CroisquesseinSnapshot(ledger: state))
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains(#""source":"no data""#))
        #expect(try CroisquesseinSnapshot.decode(from: data).ledger == state)
        // A state file from before S-26 still decodes, with no data anywhere.
        let old = try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1}"#.utf8))
        #expect(old.ledger == LedgerState())
    }

    @Test func theUsageReportedScenarioExportsEachAccountsWindowsWithPercentageResetAndSource() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/usage-reported.json"))
        #expect(export.steps.map(\.step) == ["read usage"])
        let usage = try #require(export.usage)
        let claude = try #require(usage.account(.claudeCode))
        #expect(claude.window(.fiveHour) == UsageWindowReading(
            kind: .fiveHour, figure: UsageWindow(kind: .fiveHour, usedPercent: 64, resetsAt: date("2026-12-10T15:00:00Z")),
            source: .reported, observedAt: date("2026-12-10T12:00:00Z")))
        #expect(claude.window(.weekly).sourceName == "no data")
        let codex = try #require(usage.account(.codex))
        #expect(codex.windows.map(\.sourceName) == ["reported", "reported"])
        #expect(codex.window(.fiveHour).usedPercent == 37.5)
        #expect(codex.window(.weekly).resetsAt == date("2026-12-15T09:00:00Z"))

        let json = String(decoding: try ScenarioRunner.encode(export), as: UTF8.self)
        #expect(json.contains(#""source" : "no data""#))
        #expect(json.contains(#""resetsAt" : "2026-12-15T09:00:00Z""#))
    }
}
