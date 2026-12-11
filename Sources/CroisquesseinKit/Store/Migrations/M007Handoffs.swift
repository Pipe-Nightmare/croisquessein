/// One row per hand-off (S-22): the item, its count at the time, the accounts it left and went to,
/// why the previous session ended, the snapshot it resumed from and the bundle's path. S-50 parks an
/// item once its count reaches the limit. Times are Unix seconds.
enum M007Handoffs {
    static let migration = Migration("handoffs") { connection in
        try connection.execute("""
            CREATE TABLE handoffs (
                id INTEGER PRIMARY KEY,
                item TEXT NOT NULL,
                number INTEGER NOT NULL,
                from_provider TEXT NOT NULL,
                to_provider TEXT NOT NULL,
                exit_class TEXT NOT NULL,
                snapshot TEXT,
                bundle TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                UNIQUE (item, number)
            ) STRICT;
            """)
    }
}
