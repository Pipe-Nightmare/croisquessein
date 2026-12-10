/// One row per item's worktree, keyed by repository and item, kept after the worktree is removed
/// (`removed_at`) since its branch is kept too (S-19). Times are Unix seconds.
enum M002Worktrees {
    static let migration = Migration("worktrees") { connection in
        try connection.execute("""
            CREATE TABLE worktrees (
                repository TEXT NOT NULL,
                item TEXT NOT NULL,
                path TEXT NOT NULL,
                branch TEXT NOT NULL,
                base TEXT NOT NULL,
                base_commit TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                removed_at INTEGER,
                PRIMARY KEY (repository, item)
            ) STRICT;
            """)
    }
}
