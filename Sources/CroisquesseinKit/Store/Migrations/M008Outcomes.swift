/// One row per step taken on an item's outcome (S-41): the item, the outcome its receipt stated
/// (`unknown outcome` when none matched), the step and the whole `OutcomeAction` as JSON. An
/// item's latest row is its state. `repair_items` holds each repair item a merge queue rejection
/// created, with the branch, blocker and log. Times are Unix seconds.
enum M008Outcomes {
    static let migration = Migration("outcomes") { connection in
        try connection.execute("""
            CREATE TABLE outcomes (
                id INTEGER PRIMARY KEY,
                item TEXT NOT NULL,
                outcome TEXT NOT NULL,
                step TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                record TEXT NOT NULL
            ) STRICT;
            CREATE INDEX outcomes_by_item ON outcomes (item, id);
            CREATE TABLE repair_items (
                id TEXT PRIMARY KEY,
                item TEXT NOT NULL,
                branch TEXT NOT NULL,
                blocker TEXT NOT NULL,
                log TEXT NOT NULL,
                created_at INTEGER NOT NULL
            ) STRICT;
            """)
    }
}
