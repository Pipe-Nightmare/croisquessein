/// One row per park (S-23): an item taken out of the work until a human acts, with the reason (the
/// runaway rule that fired, or a later slice's own reason), what the reason saw, the account it
/// last ran on, its last snapshot and the stopped session's run folder. Times are Unix seconds.
enum M012Parked {
    static let migration = Migration("parked") { connection in
        try connection.execute("""
            CREATE TABLE parked (
                id INTEGER PRIMARY KEY,
                item TEXT NOT NULL,
                reason TEXT NOT NULL,
                detail TEXT NOT NULL,
                provider TEXT,
                snapshot TEXT,
                folder TEXT,
                parked_at INTEGER NOT NULL
            ) STRICT;
            CREATE INDEX parked_by_item ON parked (item, parked_at);
            """)
    }
}
