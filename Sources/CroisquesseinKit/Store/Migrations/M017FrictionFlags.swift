/// One row per evaluated session (S-60): its flags and the figures it could not compare, as the
/// `SessionFriction` JSON `record` holds them. A later evaluation of the same session replaces its
/// row. Times are Unix seconds.
enum M017FrictionFlags {
    static let migration = Migration("friction flags") { connection in
        try connection.execute("""
            CREATE TABLE friction (
                session_id INTEGER PRIMARY KEY,
                item TEXT NOT NULL,
                started_at INTEGER NOT NULL,
                evaluated_at INTEGER NOT NULL,
                record TEXT NOT NULL
            ) STRICT;
            CREATE INDEX friction_by_item ON friction (item, started_at);
            """)
    }
}
