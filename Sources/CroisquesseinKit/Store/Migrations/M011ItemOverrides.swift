/// What the user changed about a queue row by hand (S-37): its tier and whether it is parked. Claims
/// and overrides stay in Croisquessein, never in tracked files (SPEC.md, Work source). One row per
/// repository and item; a nil tier keeps the work source's. Times are Unix seconds.
enum M011ItemOverrides {
    static let migration = Migration("item overrides") { connection in
        try connection.execute("""
            CREATE TABLE item_overrides (
                repository TEXT NOT NULL,
                item TEXT NOT NULL,
                tier INTEGER,
                parked INTEGER NOT NULL DEFAULT 0,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY (repository, item)
            ) STRICT;
            """)
    }
}
