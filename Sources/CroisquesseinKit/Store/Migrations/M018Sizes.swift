/// S-49: tag each session with its queue row at dispatch, including any effective tier override.
/// Older sessions have no historical queue metadata and still count in the usage ledger.
enum M018Sizes {
    static let migration = Migration("session sizes") { connection in
        try connection.execute("""
            ALTER TABLE sessions ADD COLUMN sizing_repository TEXT;
            ALTER TABLE sessions ADD COLUMN sizing_tier INTEGER;
            ALTER TABLE sessions ADD COLUMN sizing_class TEXT;
            CREATE INDEX sessions_by_sizing_tier ON sessions (provider, sizing_tier, ended_at DESC)
                WHERE sizing_tier IS NOT NULL;
            """)
    }
}
