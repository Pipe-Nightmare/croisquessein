enum M023FiledImprovements {
    static let migration = Migration("filed improvements") { connection in
        try connection.execute("""
            CREATE TABLE filed_improvements (
                fingerprint TEXT PRIMARY KEY REFERENCES improvement_candidates(fingerprint),
                row_id TEXT NOT NULL,
                repository TEXT,
                filed_at INTEGER NOT NULL
            ) STRICT;
            ALTER TABLE improvement_candidates ADD COLUMN drop_reason TEXT;
            ALTER TABLE improvement_candidates ADD COLUMN action_status TEXT;
            """)
    }
}
