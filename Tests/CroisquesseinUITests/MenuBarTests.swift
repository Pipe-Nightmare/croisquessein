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
}
