import CroisquesseinKit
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

        let first = MenuBarModel(folder: folder)
        await first.reload()
        #expect(first.state == AccountsState(accounts: [
            Account(provider: .claudeCode), Account(provider: .codex),
        ], store: .open))
        await first.setPaused(true, for: .codex)
        #expect(first.state.accounts.last == Account(provider: .codex, paused: true))

        let relaunched = MenuBarModel(folder: folder)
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

        let model = MenuBarModel(folder: folder)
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
    }
}
