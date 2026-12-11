/// One row per held result (S-73): an item whose worker's only change records tracker state, kept
/// for one combined landing. The branch, the worktree, the commits `origin/master` lacks (oldest
/// first) and the paths they change, both as JSON arrays. One row per repository and item; a
/// later held result for the item replaces it. Times are Unix seconds.
enum M012Held {
    static let migration = Migration("held results") { connection in
        try connection.execute("""
            CREATE TABLE held_results (
                repository TEXT NOT NULL,
                item TEXT NOT NULL,
                branch TEXT NOT NULL,
                worktree TEXT NOT NULL,
                commits TEXT NOT NULL,
                paths TEXT NOT NULL,
                held_at INTEGER NOT NULL,
                PRIMARY KEY (repository, item)
            ) STRICT;
            """)
    }
}
