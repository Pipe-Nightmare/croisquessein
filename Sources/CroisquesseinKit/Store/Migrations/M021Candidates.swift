/// Recurring friction, keyed by fingerprint. An expiry is retained after a mute ends so the
/// fingerprint's earlier evidence cannot open it again (S-63).
enum M021Candidates {
    static let migration = Migration("improvement candidates") { connection in
        try connection.execute("""
            CREATE TABLE improvement_candidates (
                fingerprint TEXT PRIMARY KEY,
                record TEXT,
                muted_until INTEGER
            ) STRICT;
            """)
    }
}
