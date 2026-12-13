import Foundation

/// One step of the schema. Its version is its place in `Schema.migrations`, counted from 1,
/// so a migration is numbered when its slice lands, never when it starts.
public struct Migration: Sendable {
    public let name: String
    public let apply: @Sendable (SQLiteConnection) throws -> Void

    public init(_ name: String, apply: @escaping @Sendable (SQLiteConnection) throws -> Void) {
        self.name = name
        self.apply = apply
    }
}

public enum StoreError: Error, Equatable, CustomStringConvertible {
    /// The file's `user_version` is higher than this build knows. Nothing was written to it.
    case newerDatabase(found: Int, supported: Int)
    case migrationFailed(version: Int, name: String, reason: String)
    case sqlite(code: Int32, message: String)
    case closed

    public var description: String {
        switch self {
        case .newerDatabase(let found, let supported):
            "the database is at schema version \(found), newer than this build's \(supported); left untouched"
        case .migrationFailed(let version, let name, let reason):
            "migration \(version) (\(name)) failed and was rolled back: \(reason)"
        case .sqlite(let code, let message):
            "SQLite error \(code): \(message)"
        case .closed:
            "the store is closed"
        }
    }
}

/// Croisquessein's runtime state: one SQLite file, `croisquessein.sqlite`, in a folder the caller
/// gives, so tests use a temporary one. WAL mode; `PRAGMA user_version` is the schema version;
/// every migration runs in its own transaction.
public actor Store {
    public static let fileName = "croisquessein.sqlite"

    /// The launch argument (`-CroisquesseinStoreFolder <path>`) or default that moves the store
    /// out of Application Support, for a demonstration or a check that must not touch the
    /// user's own state. Read from the argument domain only, so it never persists.
    public static let folderOverrideKey = "CroisquesseinStoreFolder"

    /// `~/Library/Application Support/Croisquessein`, unless `defaults` names another folder.
    public static func folder(defaults: UserDefaults = .standard) -> URL {
        if let path = defaults.string(forKey: folderOverrideKey), !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent(AppIdentity.name, isDirectory: true)
    }

    public nonisolated let fileURL: URL
    private var connection: SQLiteConnection?
    var worktreeSweeps: Set<String> = []
    var workerPoolObservers: [UUID: AsyncStream<WorkerPoolSettings>.Continuation] = [:]

    /// Opens, creating if need be, the store in `folder` and migrates it to the last of
    /// `migrations`. A file from a newer build throws `StoreError.newerDatabase` before
    /// anything is written to it.
    public init(folder: URL, migrations: [Migration] = Schema.migrations) throws {
        let fileURL = folder.appendingPathComponent(Self.fileName)
        self.fileURL = fileURL
        let supported = migrations.count
        if FileManager.default.fileExists(atPath: fileURL.path) {
            // Read the version without write access, so a refused file stays byte-for-byte as it was.
            let probe = try SQLiteConnection(url: fileURL, readOnly: true)
            let found = try probe.userVersion()
            probe.close()
            if found > supported { throw StoreError.newerDatabase(found: found, supported: supported) }
        } else {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let connection = try SQLiteConnection(url: fileURL, readOnly: false)
        try connection.execute("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;")
        try Self.migrate(connection, with: migrations)
        self.connection = connection
    }

    /// Applies each missing migration in its own write transaction, reading the version inside
    /// it, so a second process opening the same file never applies one twice.
    private static func migrate(_ connection: SQLiteConnection, with migrations: [Migration]) throws {
        while true {
            try connection.execute("BEGIN IMMEDIATE")
            let current: Int
            do { current = try connection.userVersion() } catch {
                try? connection.execute("ROLLBACK")
                throw error
            }
            guard current < migrations.count else {
                try connection.execute("ROLLBACK")
                if current > migrations.count {
                    throw StoreError.newerDatabase(found: current, supported: migrations.count)
                }
                return
            }
            let migration = migrations[current]
            let version = current + 1
            do {
                try migration.apply(connection)
                try connection.execute("PRAGMA user_version = \(version)")
                try connection.execute("COMMIT")
            } catch {
                try? connection.execute("ROLLBACK")
                throw StoreError.migrationFailed(version: version, name: migration.name, reason: "\(error)")
            }
        }
    }

    /// Closes the file. Every later call throws `StoreError.closed`.
    public func close() {
        connection?.close()
        connection = nil
    }

    /// The schema version the file is at.
    public func schemaVersion() throws -> Int {
        try open().userVersion()
    }

    // MARK: Accounts

    /// Every account, in `Provider.allCases` order.
    public func accounts() throws -> [Account] {
        let rows = try open().query("SELECT provider, paused FROM accounts")
        let accounts = rows.compactMap { row -> Account? in
            guard case .text(let name) = row[0], let provider = Provider(rawValue: name),
                  case .integer(let paused) = row[1] else { return nil }
            return Account(provider: provider, paused: paused != 0)
        }
        return Provider.allCases.compactMap { provider in accounts.first { $0.provider == provider } }
    }

    public func setPaused(_ paused: Bool, for provider: Provider) throws {
        try open().query(
            "UPDATE accounts SET paused = ? WHERE provider = ?",
            [.integer(paused ? 1 : 0), .text(provider.rawValue)])
    }

    // MARK: Settings

    /// The setting stored under `key`, or `nil` when none is.
    public func setting(_ key: String) throws -> String? {
        guard case .text(let value) = try open().query(
            "SELECT value FROM settings WHERE key = ?", [.text(key)]).first?.first else { return nil }
        return value
    }

    /// Stores `value` under `key`; `nil` removes it.
    public func setSetting(_ value: String?, for key: String) throws {
        if let value {
            try open().query(
                "INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value",
                [.text(key), .text(value)])
        } else {
            try open().query("DELETE FROM settings WHERE key = ?", [.text(key)])
        }
    }

    /// Runs raw SQL against the file. For tests that check the schema's own constraints.
    func execute(_ sql: String) throws {
        try open().execute(sql)
    }

    /// The open connection. Internal so a slice's own `Store` extension can query its tables.
    func open() throws -> SQLiteConnection {
        guard let connection else { throw StoreError.closed }
        return connection
    }
}
