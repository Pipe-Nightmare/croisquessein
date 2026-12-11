/// Every capacity the ledger has learned (S-29), one row per piece of evidence: a limit error, or a
/// reported percentage with the tokens spent in its window. The newest row per provider and window
/// is the account's capacity. Times are Unix milliseconds.
enum M008Capacity {
    static let migration = Migration("capacities") { connection in
        try connection.execute("""
            CREATE TABLE capacities (
                id INTEGER PRIMARY KEY,
                provider TEXT NOT NULL,
                window TEXT NOT NULL CHECK (window IN ('five-hour', 'weekly')),
                tokens INTEGER NOT NULL,
                basis TEXT NOT NULL CHECK (basis IN ('limit error', 'reported figure')),
                evidence TEXT NOT NULL,
                learned_at INTEGER NOT NULL,
                resets_at INTEGER
            ) STRICT;
            CREATE INDEX capacities_by_provider ON capacities (provider, learned_at);
            """)
    }
}
