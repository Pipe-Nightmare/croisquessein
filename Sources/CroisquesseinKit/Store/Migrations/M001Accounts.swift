/// Accounts keyed by provider, so a second account for one provider cannot exist, seeded with
/// Claude Code and Codex; and the `settings` key/value table later slices keep user settings in.
enum M001Accounts {
    static let migration = Migration("accounts and settings") { connection in
        try connection.execute("""
            CREATE TABLE accounts (
                provider TEXT PRIMARY KEY NOT NULL,
                paused INTEGER NOT NULL DEFAULT 0 CHECK (paused IN (0, 1))
            ) STRICT;
            INSERT INTO accounts (provider) VALUES ('claude-code'), ('codex');
            CREATE TABLE settings (
                key TEXT PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            ) STRICT;
            """)
    }
}
