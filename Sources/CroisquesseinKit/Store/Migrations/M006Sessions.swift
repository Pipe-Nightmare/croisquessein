/// One row per finished session (S-21): what it left, captured on exit. `record` is the whole
/// `SessionRecord` as the JSON its run folder's `session.json` holds, so the store and the folder
/// never disagree; the other columns repeat the fields later slices query (S-29's tokens, S-55's
/// metrics by account and config commit). Times are Unix seconds.
enum M006Sessions {
    static let migration = Migration("sessions") { connection in
        try connection.execute("""
            CREATE TABLE sessions (
                id INTEGER PRIMARY KEY,
                item TEXT NOT NULL,
                provider TEXT NOT NULL,
                started_at INTEGER NOT NULL,
                ended_at INTEGER NOT NULL,
                exit_class TEXT NOT NULL,
                input_tokens INTEGER NOT NULL,
                output_tokens INTEGER NOT NULL,
                cache_write_tokens INTEGER NOT NULL,
                cache_read_tokens INTEGER NOT NULL,
                config_commit TEXT,
                folder TEXT,
                record TEXT NOT NULL
            ) STRICT;
            CREATE INDEX sessions_by_item ON sessions (item, started_at);
            """)
    }
}
