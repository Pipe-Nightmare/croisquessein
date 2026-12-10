import Foundation
import SQLite3

/// A value bound to, or read from, an SQL statement.
public enum SQLValue: Equatable, Sendable {
    case integer(Int64)
    case text(String)
    case null
}

/// One open SQLite database, through Apple's `SQLite3` module and nothing else. Not
/// thread-safe: only the `Store` actor, and the migrations it runs, touch one.
public final class SQLiteConnection {
    private var handle: OpaquePointer?

    /// Opens `url`. `readOnly` never creates the file and never writes to it.
    init(url: URL, readOnly: Bool) throws {
        let flags = readOnly
            ? SQLITE_OPEN_READONLY
            : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        var opened: OpaquePointer?
        let code = sqlite3_open_v2(url.path, &opened, flags | SQLITE_OPEN_FULLMUTEX, nil)
        guard code == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open \(url.path)"
            sqlite3_close_v2(opened)
            throw StoreError.sqlite(code: code, message: message)
        }
        handle = opened
        sqlite3_busy_timeout(opened, 5_000)
        sqlite3_extended_result_codes(opened, 1)
    }

    deinit { close() }

    func close() {
        if let handle { sqlite3_close_v2(handle) }
        handle = nil
    }

    /// Runs one or more statements that take no parameters and return no rows.
    public func execute(_ sql: String) throws {
        let handle = try open()
        var error: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(handle, sql, nil, nil, &error)
        guard code == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(handle))
            sqlite3_free(error)
            throw StoreError.sqlite(code: code, message: message)
        }
    }

    /// Runs one statement with `bindings` for its `?` parameters and returns every row.
    @discardableResult
    public func query(_ sql: String, _ bindings: [SQLValue] = []) throws -> [[SQLValue]] {
        let handle = try open()
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &statement, nil))
        defer { sqlite3_finalize(statement) }
        for (offset, value) in bindings.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .integer(let number): try check(sqlite3_bind_int64(statement, index, number))
            case .text(let string): try check(sqlite3_bind_text(statement, index, string, -1, transient))
            case .null: try check(sqlite3_bind_null(statement, index))
            }
        }
        var rows: [[SQLValue]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { try check(step); break }
            rows.append((0..<sqlite3_column_count(statement)).map { column in
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: .integer(sqlite3_column_int64(statement, column))
                case SQLITE_NULL: .null
                default: .text(String(cString: sqlite3_column_text(statement, column)))
                }
            })
        }
        return rows
    }

    /// `PRAGMA user_version`: the schema version this file was last migrated to.
    public func userVersion() throws -> Int {
        guard case .integer(let version) = try query("PRAGMA user_version").first?.first else { return 0 }
        return Int(version)
    }

    private func open() throws -> OpaquePointer {
        guard let handle else { throw StoreError.closed }
        return handle
    }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK || code == SQLITE_ROW || code == SQLITE_DONE else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed"
            throw StoreError.sqlite(code: code, message: message)
        }
    }
}

/// SQLite copies a bound string before the call returns.
private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
