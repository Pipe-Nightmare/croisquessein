/// One row per unattended run (S-42): its run folder's name, its bound as JSON, when it started and
/// stopped, what stopped it and why and how many items it took. `run_items` holds one row per item a run
/// took, in order, with the accounts it ran on, the step taken on its outcome and why. A run with no
/// stop is one still going, or one that crashed. Times are Unix seconds.
enum M012Runs {
    static let migration = Migration("runs") { connection in
        try connection.execute("""
            CREATE TABLE runs (
                run TEXT PRIMARY KEY,
                bound TEXT NOT NULL,
                started_at INTEGER NOT NULL,
                stopped_at INTEGER,
                stop_kind TEXT,
                stop_reason TEXT,
                items INTEGER NOT NULL DEFAULT 0
            ) STRICT;
            CREATE TABLE run_items (
                run TEXT NOT NULL,
                number INTEGER NOT NULL,
                item TEXT NOT NULL,
                repository TEXT NOT NULL,
                accounts TEXT NOT NULL,
                step TEXT NOT NULL,
                reason TEXT NOT NULL,
                at INTEGER NOT NULL,
                PRIMARY KEY (run, number)
            ) STRICT;
            """)
    }
}
