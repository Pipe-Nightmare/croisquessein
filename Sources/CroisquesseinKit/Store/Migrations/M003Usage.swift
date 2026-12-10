/// Every usage snapshot the ledger has read, one row per window (S-26). A snapshot is the rows
/// sharing a provider, source and `observed_at`. Times are Unix milliseconds; `used_hundredths`
/// is the percentage times 100, so 23.5% is 2350.
enum M003Usage {
    static let migration = Migration("usage windows") { connection in
        try connection.execute("""
            CREATE TABLE usage_windows (
                provider TEXT NOT NULL,
                source TEXT NOT NULL CHECK (source IN ('reported', 'estimated', 'inferred')),
                observed_at INTEGER NOT NULL,
                window TEXT NOT NULL CHECK (window IN ('five-hour', 'weekly')),
                used_hundredths INTEGER NOT NULL,
                resets_at INTEGER,
                PRIMARY KEY (provider, source, observed_at, window)
            ) STRICT;
            """)
    }
}
