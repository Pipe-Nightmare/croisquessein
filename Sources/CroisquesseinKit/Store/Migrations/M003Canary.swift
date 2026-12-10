/// One row per tool's canary (S-13): the value its generated files carry, whether its canary is
/// due, and the last canary's result. Times are Unix seconds.
enum M003Canary {
    static let migration = Migration("canaries") { connection in
        try connection.execute("""
            CREATE TABLE canaries (
                provider TEXT PRIMARY KEY,
                expected TEXT,
                rendered_at INTEGER,
                due INTEGER NOT NULL DEFAULT 1,
                ran_at INTEGER,
                asked TEXT,
                answer TEXT,
                passed INTEGER,
                reason TEXT
            ) STRICT;
            """)
    }
}
