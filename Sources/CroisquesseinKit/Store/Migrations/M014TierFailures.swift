/// One row per failure of an item at a tier (S-48): the item, its repository, the tier it ran at, the
/// failure's reason and when. Two at one tier move the item up, or park it at tier 3. Times are Unix
/// seconds.
enum M014TierFailures {
    static let migration = Migration("tier failures") { connection in
        try connection.execute("""
            CREATE TABLE tier_failures (
                id INTEGER PRIMARY KEY,
                repository TEXT NOT NULL,
                item TEXT NOT NULL,
                tier INTEGER NOT NULL,
                reason TEXT NOT NULL,
                at INTEGER NOT NULL
            ) STRICT;
            CREATE INDEX tier_failures_by_item ON tier_failures (repository, item, tier, id);
            """)
    }
}
