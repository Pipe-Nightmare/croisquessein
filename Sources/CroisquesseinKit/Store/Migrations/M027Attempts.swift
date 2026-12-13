/// No backfill. A historic session has neither a reserved execution nor reliable usage provenance.
enum M027Attempts {
    static let migration = Migration("automatic attempt receipts") { connection in
        try connection.execute("""
            CREATE TABLE attempts (
                execution TEXT PRIMARY KEY,
                session_id INTEGER NOT NULL UNIQUE REFERENCES sessions(id),
                repository TEXT, item TEXT NOT NULL,
                record TEXT NOT NULL
            ) STRICT;
            CREATE INDEX attempts_by_item ON attempts(repository, item, session_id);
            CREATE TABLE pending_attempt_files (
                execution TEXT PRIMARY KEY REFERENCES attempts(execution),
                directory TEXT NOT NULL
            ) STRICT;
            """)
    }
}
