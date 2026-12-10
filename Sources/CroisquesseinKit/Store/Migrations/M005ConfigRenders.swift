/// One row per tool's latest render (S-14): when it ran, the source and the commit it recorded,
/// whether the tool's target was written, and why not. Times are Unix seconds.
enum M005ConfigRenders {
    static let migration = Migration("config_renders") { connection in
        try connection.execute("""
            CREATE TABLE config_renders (
                provider TEXT PRIMARY KEY,
                rendered_at INTEGER NOT NULL,
                source TEXT NOT NULL,
                commit_sha TEXT,
                dirty INTEGER NOT NULL DEFAULT 0,
                written INTEGER NOT NULL,
                reason TEXT,
                reads_in_place INTEGER NOT NULL DEFAULT 0
            ) STRICT;
            """)
    }
}
