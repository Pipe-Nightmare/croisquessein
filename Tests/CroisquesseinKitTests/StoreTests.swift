import Foundation
import SQLite3
import Testing
@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends.
private struct TempFolder: ~Copyable {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    var file: URL { url.appendingPathComponent(Store.fileName) }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Writes a database at `url` with `user_version` set, the way a newer build might leave it.
private func writeDatabase(at url: URL, userVersion: Int, wal: Bool) throws {
    var handle: OpaquePointer?
    #expect(sqlite3_open(url.path, &handle) == SQLITE_OK)
    defer { sqlite3_close(handle) }
    let mode = wal ? "PRAGMA journal_mode = WAL;" : ""
    let sql = "\(mode) CREATE TABLE future (a TEXT); INSERT INTO future VALUES ('x'); PRAGMA user_version = \(userVersion);"
    #expect(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
}

/// Every table in the file, read without the store.
private func tables(at url: URL) throws -> [String] {
    let connection = try SQLiteConnection(url: url, readOnly: true)
    return try connection.query("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
        .compactMap { if case .text(let name) = $0[0] { name } else { nil } }
}

@Suite struct StoreTests {
    @Test func anEmptyFolderMigratesToTheLatestVersionWithTheTwoSeededAccounts() async throws {
        let folder = try TempFolder()
        let store = try Store(folder: folder.url.appendingPathComponent("nested"))
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        #expect(try await store.accounts() == [
            Account(provider: .claudeCode, paused: false),
            Account(provider: .codex, paused: false),
        ])
    }

    @Test func theFileIsInWALMode() async throws {
        let folder = try TempFolder()
        let store = try Store(folder: folder.url)
        await store.close()
        let connection = try SQLiteConnection(url: folder.file, readOnly: true)
        #expect(try connection.query("PRAGMA journal_mode") == [[.text("wal")]])
    }

    @Test func codexPausedStaysPausedAfterAReopenAndClaudeCodeDoesNot() async throws {
        let folder = try TempFolder()
        let first = try Store(folder: folder.url)
        try await first.setPaused(true, for: .codex)
        await first.close()
        await #expect(throws: StoreError.closed) { try await first.accounts() }

        let second = try Store(folder: folder.url)
        #expect(try await second.accounts() == [
            Account(provider: .claudeCode, paused: false),
            Account(provider: .codex, paused: true),
        ])
        try await second.setPaused(false, for: .codex)
        #expect(try await second.accounts().allSatisfy { !$0.paused })
    }

    @Test(arguments: [false, true])
    func aNewerDatabaseIsRefusedWithBothVersionsAndLeftUntouched(wal: Bool) throws {
        let folder = try TempFolder()
        try writeDatabase(at: folder.file, userVersion: 99, wal: wal)
        let before = try Data(contentsOf: folder.file)
        let siblingsBefore = try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted()

        let error = #expect(throws: StoreError.self) { try Store(folder: folder.url) }
        #expect(error == .newerDatabase(found: 99, supported: Schema.latestVersion))
        let description = try #require(error).description
        #expect(description.contains("99"))
        #expect(description.contains("\(Schema.latestVersion)"))

        #expect(try Data(contentsOf: folder.file) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted() == siblingsBefore)
    }

    @Test func aMigrationThatThrowsLeavesTheVersionAndTablesAsTheyWere() async throws {
        struct Boom: Error {}
        let folder = try TempFolder()
        try await Store(folder: folder.url).close()
        let tablesBefore = try tables(at: folder.file)

        let failing = Migration("half done") { connection in
            try connection.execute("CREATE TABLE half (a TEXT); INSERT INTO half VALUES ('x');")
            try connection.execute("UPDATE accounts SET paused = 1")
            throw Boom()
        }
        let error = #expect(throws: StoreError.self) {
            try Store(folder: folder.url, migrations: Schema.migrations + [failing])
        }
        guard case .migrationFailed(let version, let name, _) = try #require(error) else {
            Issue.record("expected migrationFailed, got \(String(describing: error))")
            return
        }
        #expect(version == Schema.latestVersion + 1)
        #expect(name == "half done")

        #expect(try tables(at: folder.file) == tablesBefore)
        let store = try Store(folder: folder.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        #expect(try await store.accounts().allSatisfy { !$0.paused })
    }

    @Test func aSecondClaudeCodeAccountCannotBeInserted() async throws {
        let folder = try TempFolder()
        let store = try Store(folder: folder.url)
        await #expect(throws: StoreError.self) {
            try await store.execute("INSERT INTO accounts (provider) VALUES ('claude-code')")
        }
        #expect(try await store.accounts().count == 2)
    }

    @Test func aSettingWrittenSurvivesAReopenAndAnUnknownKeyIsAbsent() async throws {
        let folder = try TempFolder()
        let first = try Store(folder: folder.url)
        try await first.setSetting("/opt/bin:/usr/bin", for: "cli.searchPath")
        try await first.setSetting("first", for: "replaced")
        try await first.setSetting("second", for: "replaced")
        await first.close()

        let second = try Store(folder: folder.url)
        #expect(try await second.setting("cli.searchPath") == "/opt/bin:/usr/bin")
        #expect(try await second.setting("replaced") == "second")
        #expect(try await second.setting("never.written") == nil)
        try await second.setSetting(nil, for: "replaced")
        #expect(try await second.setting("replaced") == nil)
    }

    @Test func aFileThatIsNotADatabaseIsReportedAndLeftUntouched() throws {
        let folder = try TempFolder()
        let junk = Data("not a database, just some text that is long enough to have a header".utf8)
        try junk.write(to: folder.file)
        #expect(throws: StoreError.self) { try Store(folder: folder.url) }
        #expect(try Data(contentsOf: folder.file) == junk)
    }

    @Test func theDefaultFolderIsApplicationSupportUnlessALaunchArgumentMovesIt() throws {
        let defaults = try #require(UserDefaults(suiteName: "croisquessein-store-tests-\(UUID().uuidString)"))
        #expect(Store.folder(defaults: defaults).path.hasSuffix("Library/Application Support/Croisquessein"))
        defaults.set("/tmp/elsewhere", forKey: Store.folderOverrideKey)
        #expect(Store.folder(defaults: defaults).path == "/tmp/elsewhere")
    }
}

/// The snapshot carries the accounts part (S-08), and state files without it still decode.
@Suite struct SnapshotAccountsTests {
    @Test func aStateFileWithoutAccountsDecodesToNone() throws {
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1}"#.utf8))
        #expect(snapshot.accounts == AccountsState())
        #expect(snapshot == .empty)
    }

    @Test func accountsAndTheStoreStatusRoundTripThroughAStateFile() throws {
        let accounts = AccountsState(
            accounts: [Account(provider: .claudeCode), Account(provider: .codex, paused: true)],
            store: .newerDatabase(found: 99, supported: Schema.latestVersion))
        let data = try JSONEncoder().encode(CroisquesseinSnapshot(accounts: accounts))
        #expect(try CroisquesseinSnapshot.decode(from: data).accounts == accounts)
    }

    @Test func aBadAccountIsNamedByItsField() throws {
        let json = #"{"version": 1, "accounts": {"accounts": [{"provider": "gemini", "paused": false}], "store": {"open": {}}}}"#
        do {
            _ = try CroisquesseinSnapshot.decode(from: Data(json.utf8))
            Issue.record("an unknown provider decoded")
        } catch {
            #expect(error.field == "accounts.accounts[0].provider")
        }
    }
}
