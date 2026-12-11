import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SQLite3
import Testing
@testable import CroisquesseinUI

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("croisquessein-menu-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

@Suite @MainActor struct MenuBarTests {
    @Test func pausingCodexFromTheMenuModelSurvivesAReopen() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await first.reload()
        #expect(first.state == AccountsState(accounts: [
            Account(provider: .claudeCode), Account(provider: .codex),
        ], store: .open))
        await first.setPaused(true, for: .codex)
        #expect(first.state.accounts.last == Account(provider: .codex, paused: true))

        let relaunched = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await relaunched.reload()
        #expect(relaunched.state.accounts == [
            Account(provider: .claudeCode, paused: false), Account(provider: .codex, paused: true),
        ])
    }

    @Test func aNewerDatabaseShowsAsRefusedAndIsLeftUntouched() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(Store.fileName)
        var handle: OpaquePointer?
        #expect(sqlite3_open(file.path, &handle) == SQLITE_OK)
        #expect(sqlite3_exec(handle, "CREATE TABLE future (a); PRAGMA user_version = 99;", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)
        let before = try Data(contentsOf: file)

        let model = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await model.reload()
        await model.setPaused(true, for: .codex)
        #expect(model.state == AccountsState(store: .newerDatabase(found: 99, supported: Schema.latestVersion)))
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func theMenuNamesEachProviderAndBothVersions() throws {
        let english = try localisation("en")
        #expect(MenuBarContent.Strings.pause(.codex, bundle: english) == "Pause Codex")
        #expect(MenuBarContent.Strings.pause(.claudeCode, bundle: english) == "Pause Claude Code")
        #expect(MenuBarContent.Strings.newerDatabase(bundle: english) == "This database is from a newer Croisquessein")
        #expect(MenuBarContent.Strings.newerDatabaseDetail(found: 99, supported: 1, bundle: english)
            == "Version 99; this build reads up to 1. It was left untouched.")
        #expect(MenuBarContent.Strings.storeFailed("disk full", bundle: english).hasSuffix(": disk full"))
        #expect(MenuBarContent.Strings.open(bundle: english) == "Open Croisquessein")
        #expect(MenuBarContent.Strings.serviceLine(.connecting, bundle: english) == "Background service: connecting…")
        let engine = EngineIdentity(processID: 1, startedAt: Date(timeIntervalSince1970: 0))
        #expect(MenuBarContent.Strings.serviceLine(.running(engine), bundle: english) == "Background service running")
        #expect(MenuBarContent.Strings.serviceLine(.unavailable("no agent"), bundle: english)
            == "Background service unavailable: no agent")
    }

    @Test(arguments: ["es", "de", "fr", "ja"])
    func everyMenuStringIsTranslatedAndKeepsItsValues(locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        let pause = MenuBarContent.Strings.pause(.codex, bundle: bundle)
        #expect(pause.contains("Codex"))
        #expect(pause != MenuBarContent.Strings.pause(.codex, bundle: english))
        let detail = MenuBarContent.Strings.newerDatabaseDetail(found: 99, supported: 7, bundle: bundle)
        #expect(detail.contains("99") && detail.contains("7"))
        #expect(MenuBarContent.Strings.newerDatabase(bundle: bundle) != "menu.store.newer")
        #expect(MenuBarContent.Strings.storeFailed("disk full", bundle: bundle).contains("disk full"))
        let open = MenuBarContent.Strings.open(bundle: bundle)
        #expect(open.contains("Croisquessein") && open != MenuBarContent.Strings.open(bundle: english))
        let engine = EngineIdentity(processID: 1, startedAt: Date(timeIntervalSince1970: 0))
        for status in [ServiceStatus.connecting, .running(engine), .unavailable("no agent")] {
            #expect(MenuBarContent.Strings.serviceLine(status, bundle: bundle)
                != MenuBarContent.Strings.serviceLine(status, bundle: english), "\(status)")
        }
        #expect(MenuBarContent.Strings.serviceLine(.unavailable("no agent"), bundle: bundle).contains("no agent"))
    }

    @Test func theMenuWarnsForEachUnconfiguredToolUntilItsCanaryPasses() throws {
        let english = try localisation("en")
        let failing = ConfigState(tools: [
            ToolConfig(provider: .claudeCode, status: .unconfigured, reason: "gave no answer"),
            ToolConfig(provider: .codex, status: .unconfigured, reason: "answered cq-old, not the current canary cq-new"),
        ])
        #expect(MenuBarContent.Strings.canaryWarning(failing, bundle: english) == [
            "Claude Code is unconfigured and gets no work", "Canary failed: gave no answer",
            "Codex is unconfigured and gets no work", "Canary failed: answered cq-old, not the current canary cq-new",
        ])
        let passed = ConfigState(tools: [
            ToolConfig(provider: .claudeCode, status: .configured), ToolConfig(provider: .codex, status: .due),
        ])
        #expect(MenuBarContent.Strings.canaryWarning(passed, bundle: english).isEmpty)
        let german = try localisation("de")
        #expect(MenuBarContent.Strings.canaryWarning(failing, bundle: german).first == "Claude Code ist nicht konfiguriert und bekommt keine Arbeit")
    }

    @Test func theMenuListsEachToolWhoseCanaryIsDueAfterARender() throws {
        let english = try localisation("en")
        let rendered = ConfigState(tools: [
            ToolConfig(provider: .claudeCode, status: .due), ToolConfig(provider: .codex, status: .due),
        ])
        #expect(MenuBarContent.Strings.dueLines(rendered, bundle: english) == [
            "Claude Code’s canary is due before its next item", "Codex’s canary is due before its next item",
        ])
        let passed = ConfigState(tools: [
            ToolConfig(provider: .claudeCode, status: .configured),
            ToolConfig(provider: .codex, status: .unconfigured, reason: "gave no answer"),
        ])
        #expect(MenuBarContent.Strings.dueLines(passed, bundle: english).isEmpty)
        let french = try localisation("fr")
        #expect(MenuBarContent.Strings.dueLines(rendered, bundle: french).last == "Le canari de Codex est attendu avant sa prochaine tâche")
    }

    // MARK: At a glance (S-39)

    private static let english = Locale(identifier: "en_GB")
    private static let utc = TimeZone(identifier: "UTC")!

    private func fixture(_ name: String) throws -> CroisquesseinSnapshot {
        try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/\(name).json")))
    }

    @Test(arguments: [
        ("menubar-idle", MenuBarIconState.idle), ("menubar-running", .running),
        ("menubar-attention", .needsAttention), ("menubar-cooling", .allCooling),
    ])
    func eachFixtureGivesItsState(name: String, state: MenuBarIconState) throws {
        #expect(MenuBarIconState(snapshot: try fixture(name)) == state)
        #expect(MenuBarGlance(snapshot: try fixture(name)).state == state)
    }

    @Test func needsAttentionThenAllCoolingThenRunningThenIdle() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func cooling(_ provider: Provider) -> AccountUsage {
            AccountUsage(provider: provider, cooldown: Cooldown(window: .fiveHour, since: now, until: now + 3600, basis: .stated))
        }
        let allCooling = LedgerState(accounts: [cooling(.claudeCode), cooling(.codex)])
        let oneCooling = LedgerState(accounts: [cooling(.claudeCode), AccountUsage(provider: .codex)])
        let unconfigured = ConfigState(tools: [ToolConfig(provider: .codex, status: .unconfigured, reason: "no answer")])
        let running = SessionsState(sessions: [LiveSession(item: "S-14", provider: .codex, status: .running)])
        let parked = SessionsState(sessions: running.sessions + [LiveSession(item: "S-23", provider: .codex, status: .parked)])
        #expect(MenuBarIconState(config: unconfigured, ledger: allCooling, sessions: running) == .needsAttention)
        #expect(MenuBarIconState(ledger: allCooling, sessions: parked) == .needsAttention)
        #expect(MenuBarIconState(ledger: allCooling, sessions: running) == .allCooling)
        #expect(MenuBarIconState(ledger: oneCooling, sessions: running) == .running)
        #expect(MenuBarIconState(ledger: oneCooling) == .idle)
        let finished = SessionsState(sessions: [LiveSession(item: "S-12", provider: .codex, status: .finished)])
        #expect(MenuBarIconState(sessions: finished) == .idle)
        // A due canary still gets no work, but it is the normal step after a render, not a problem.
        #expect(MenuBarIconState(config: ConfigState(tools: [ToolConfig(provider: .codex, status: .due)])) == .idle)
        #expect(MenuBarIconState.allCases == [.needsAttention, .allCooling, .running, .idle])
    }

    @Test func eachAccountLineShowsUsageWithItsSourceAndNextResetFromTheSnapshotsNow() throws {
        let english = try localisation("en")
        let glance = MenuBarGlance(snapshot: try fixture("menubar-running"))
        let claude = try #require(glance.account(.claudeCode))
        let codex = try #require(glance.account(.codex))
        #expect(MenuBarContent.Strings.accountName(claude, bundle: english) == "Claude Code")
        #expect(MenuBarContent.Strings.usage(claude, bundle: english, locale: Self.english)
            == "Five-hour 62% (reported) · Weekly 41% (reported)")
        #expect(MenuBarContent.Strings.nextReset(claude, now: glance.now, bundle: english, locale: Self.english)
            == "Next reset in 2 hours")
        #expect(MenuBarContent.Strings.usage(codex, bundle: english, locale: Self.english)
            == "Five-hour 40% (reported) · Weekly (no data)")
        #expect(MenuBarContent.Strings.nextReset(codex, now: glance.now, bundle: english, locale: Self.english)
            == "Next reset in 1 hour, 30 minutes")

        let cooling = try #require(MenuBarGlance(snapshot: try fixture("menubar-cooling")).account(.codex))
        #expect(MenuBarContent.Strings.accountName(cooling, bundle: english) == "Codex · cooling")
        #expect(MenuBarContent.Strings.usage(cooling, bundle: english, locale: Self.english)
            == "Five-hour 100% (inferred) · Weekly (no data)")
        let paused = try #require(MenuBarGlance(snapshot: try fixture("menubar-idle")).account(.codex))
        #expect(MenuBarContent.Strings.accountName(paused, bundle: english) == "Codex · paused")
    }

    @Test func theNextResetIsTheEarliestAheadWhenTheLedgerNamesNoneAndAMomentWithoutANow() throws {
        let english = try localisation("en")
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-10T15:00:00Z"))
        let snapshot = UsageSnapshot(
            provider: .claudeCode, source: .estimated, observedAt: now,
            windows: [UsageWindow(kind: .fiveHour, usedPercent: 20, resetsAt: now - 60),
                      UsageWindow(kind: .weekly, usedPercent: 30, resetsAt: now + 4 * 3600)])
        let ledger = LedgerState(accounts: [AccountUsage(provider: .claudeCode, snapshot: snapshot)])
        let glance = MenuBarGlance(accounts: AccountsState(), ledger: ledger, now: now)
        let line = try #require(glance.account(.claudeCode))
        #expect(line.nextReset == now + 4 * 3600)
        #expect(MenuBarContent.Strings.nextReset(line, now: now, bundle: english, locale: Self.english)
            == "Next reset in 4 hours")
        let noNow = try #require(MenuBarGlance(accounts: AccountsState(), ledger: ledger).account(.claudeCode))
        #expect(noNow.nextResetIn == nil)
        #expect(MenuBarContent.Strings.nextReset(noNow, now: nil, bundle: english, locale: Self.english, timeZone: Self.utc)
            == "Next reset Thu 14:59")
        let none = try #require(glance.account(.codex))
        #expect(MenuBarContent.Strings.nextReset(none, now: now, bundle: english) == "No reset known")
        #expect(MenuBarContent.Strings.usage(none, bundle: english) == "Five-hour (no data) · Weekly (no data)")
    }

    @Test func theSessionCountCountsRunningSessions() throws {
        let english = try localisation("en")
        #expect(MenuBarGlance(snapshot: try fixture("menubar-running")).runningSessions == 2)
        #expect(MenuBarGlance(snapshot: try fixture("menubar-attention")).runningSessions == 1)
        #expect(MenuBarGlance(snapshot: try fixture("menubar-cooling")).runningSessions == 0)
        #expect(MenuBarContent.Strings.sessions(2, bundle: english, locale: Self.english) == "2 sessions running")
        #expect(MenuBarContent.Strings.sessions(1, bundle: english, locale: Self.english) == "1 session running")
        #expect(MenuBarContent.Strings.sessions(0, bundle: english) == "No sessions running")
        let german = try localisation("de")
        #expect(MenuBarContent.Strings.sessions(1, bundle: german, locale: Locale(identifier: "de")) == "1 Sitzung läuft")
        #expect(MenuBarContent.Strings.sessions(3, bundle: german, locale: Locale(identifier: "de")) == "3 Sitzungen laufen")
        let parked = MenuBarGlance(snapshot: try fixture("menubar-attention")).parked
        #expect(parked.map { MenuBarContent.Strings.parked($0, bundle: english) } == ["S-23 parked on Codex"])
    }

    @Test func pauseAllPausesEveryAccountLoggedAndASecondPressResumesThem() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await model.reload()
        await model.setPaused(true, for: .codex)
        var log: [String] = []
        var asked: [(Provider, Bool)] = []

        let first = PauseAll(accounts: model.state)
        #expect(first.pauses)
        first.press(setPaused: { asked.append(($0, $1)) }, log: { log.append($0) })
        for (provider, paused) in asked { await model.setPaused(paused, for: provider) }
        #expect(model.state.accounts == [Account(provider: .claudeCode, paused: true), Account(provider: .codex, paused: true)])
        #expect(log == ["Pause all from the menu: paused Claude Code, Codex"])

        asked = []
        let second = PauseAll(accounts: model.state)
        #expect(!second.pauses)
        second.press(setPaused: { asked.append(($0, $1)) }, log: { log.append($0) })
        for (provider, paused) in asked { await model.setPaused(paused, for: provider) }
        #expect(model.state.accounts == [Account(provider: .claudeCode), Account(provider: .codex)])
        #expect(log.last == "Pause all from the menu: resumed Claude Code, Codex")

        let english = try localisation("en")
        #expect(MenuBarContent.Strings.pauseAll(first, bundle: english) == "Pause all")
        #expect(MenuBarContent.Strings.pauseAll(second, bundle: english) == "Resume all")

        let refused = PauseAll(accounts: AccountsState(store: .failed("disk full")))
        #expect(!refused.isEnabled)
        refused.press(setPaused: { _, _ in Issue.record("a refused store has no account to pause") }, log: { log.append($0) })
        #expect(log.count == 2)
    }

    @Test func everyStateHasADistinctTemplateGlyphAssetDrawnFromS07sGlyph() throws {
        let shape = /<(?:path|circle|rect)\b[^>]*\/>/
        func shapes(_ url: URL) throws -> [String] {
            try String(contentsOf: url, encoding: .utf8).matches(of: shape)
                .map { $0.output.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        }
        let catalog = Repository.url("App/Croisquessein/Assets.xcassets")
        let master = try shapes(Repository.url("docs/brand/croisquessein-glyph.svg"))
        let app = try String(contentsOf: Repository.url("App/Croisquessein/CroisquesseinApp.swift"), encoding: .utf8)
        var drawn: Set<[String]> = []
        for state in MenuBarIconState.allCases {
            let set = catalog.appendingPathComponent("\(state.glyphName).imageset")
            let contents = try JSONSerialization.jsonObject(with: Data(contentsOf: set.appendingPathComponent("Contents.json")))
            let properties = (contents as? [String: Any])?["properties"] as? [String: Any]
            #expect(properties?["template-rendering-intent"] as? String == "template", "\(state)")
            let svg = try shapes(set.appendingPathComponent("\(state.glyphName).svg"))
            #expect(Array(svg.prefix(master.count)) == master, "\(state) does not start from the glyph's shapes")
            #expect((state == .idle) == (svg.count == master.count), "\(state)")
            drawn.insert(svg)
            #expect(app.contains("Label(AppScenes.menuBarTitle, image: \"\(state.glyphName)\")"), "\(state)")
        }
        #expect(drawn.count == MenuBarIconState.allCases.count)
        #expect(Set(MenuBarIconState.allCases.map(\.glyphName)).count == MenuBarIconState.allCases.count)
    }

    @Test func theCaptureGlyphLeavesTheTracksGapOpenAndBadgesItsCentre() {
        let rect = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        let left = CGPoint(x: 132, y: 512), gap = CGPoint(x: 856, y: 672), centre = CGPoint(x: 512, y: 512)
        for state in MenuBarIconState.allCases {
            let path = MenuBarGlyphShape(state: state).path(in: rect)
            #expect(path.contains(left), "\(state)")
            #expect(!path.contains(gap), "\(state)")
        }
        #expect(!MenuBarGlyphShape(state: .idle).path(in: rect).contains(centre))
        #expect(MenuBarGlyphShape(state: .running).path(in: rect).contains(centre))
        #expect(MenuBarGlyphShape(state: .allCooling).path(in: rect).contains(centre))
        #expect(MenuBarGlyphShape(state: .needsAttention).path(in: rect).contains(CGPoint(x: 512, y: 400)))
    }

    @Test(arguments: ["menubar-idle", "menubar-running", "menubar-attention", "menubar-cooling"])
    func eachFixtureCapturesTheMenu(name: String) throws {
        let out = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: out) }
        let result = Capture.run(arguments: [
            "--view", "menubar", "--state", Repository.fixture("state/\(name).json").path,
            "--appearance", "dark", "--out", out.path, "--size", "420x440",
        ])
        #expect(result.status == 0, "\(result.error)")
        #expect(result.written == out.appendingPathComponent("menubar-dark.png"))
    }

    @Test(arguments: ["es", "de", "fr", "ja"])
    func everyGlanceStringIsTranslatedAndKeepsItsValues(locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        for state in MenuBarIconState.allCases {
            #expect(MenuBarContent.Strings.state(state, bundle: bundle) != MenuBarContent.Strings.state(state, bundle: english))
            #expect(MenuBarContent.Strings.glyphLabel(state, bundle: bundle).contains("Croisquessein"))
        }
        let accounts = AccountsState(accounts: [Account(provider: .codex)])
        let paused = AccountsState(accounts: [Account(provider: .codex, paused: true)])
        for pauseAll in [PauseAll(accounts: accounts), PauseAll(accounts: paused)] {
            #expect(MenuBarContent.Strings.pauseAll(pauseAll, bundle: bundle) != MenuBarContent.Strings.pauseAll(pauseAll, bundle: english))
        }
        let sessions = MenuBarContent.Strings.sessions(3, bundle: bundle, locale: Locale(identifier: locale))
        #expect(sessions.contains("3") && sessions != MenuBarContent.Strings.sessions(3, bundle: english))
        #expect(MenuBarContent.Strings.sessions(0, bundle: bundle) != MenuBarContent.Strings.sessions(0, bundle: english))
        let line = try #require(MenuBarGlance(snapshot: try fixture("menubar-cooling")).account(.codex))
        #expect(MenuBarContent.Strings.accountName(line, bundle: bundle).contains("Codex"))
        #expect(MenuBarContent.Strings.accountName(line, bundle: bundle) != MenuBarContent.Strings.accountName(line, bundle: english))
        let reset = MenuBarContent.Strings.nextReset(line, now: line.nextReset, bundle: bundle, locale: Locale(identifier: locale))
        #expect(reset != MenuBarContent.Strings.nextReset(line, now: line.nextReset, bundle: english))
        let parked = MenuBarContent.Strings.parked(LiveSession(item: "S-23", provider: .codex, status: .parked), bundle: bundle)
        #expect(parked.contains("S-23") && parked.contains("Codex"))
    }
}
