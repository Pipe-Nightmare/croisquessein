/// The dispatcher's records (S-34): one row per decision with its reason, and one per lease, the
/// claim a dispatched item holds in Croisquessein while it runs. An item holds at most one live
/// lease per repository, which the partial unique index makes the database's own rule, so two
/// dispatches of one item can never both start. Times are Unix seconds.
enum M009Decisions {
    static let migration = Migration("decisions") { connection in
        try connection.execute("""
            CREATE TABLE decisions (
                id INTEGER PRIMARY KEY,
                at INTEGER NOT NULL,
                run TEXT NOT NULL,
                item TEXT NOT NULL,
                repository TEXT NOT NULL,
                kind TEXT NOT NULL,
                account TEXT,
                reason TEXT NOT NULL
            ) STRICT;
            CREATE INDEX decisions_by_item ON decisions (item, at);
            CREATE TABLE leases (
                id INTEGER PRIMARY KEY,
                item TEXT NOT NULL,
                repository TEXT NOT NULL,
                account TEXT NOT NULL,
                run TEXT NOT NULL,
                taken_at INTEGER NOT NULL,
                released_at INTEGER
            ) STRICT;
            CREATE UNIQUE INDEX leases_live ON leases (repository, item) WHERE released_at IS NULL;
            """)
    }
}
