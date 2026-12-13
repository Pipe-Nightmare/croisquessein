/// The current session of each live item lease. The lease supplies the repository and item.
enum M026RunningSessions {
    static let migration = Migration("running sessions") { connection in
        try connection.execute("""
            CREATE TABLE running_sessions (
                lease_id INTEGER PRIMARY KEY REFERENCES leases(id),
                record TEXT NOT NULL,
                captured INTEGER NOT NULL DEFAULT 0
            ) STRICT;
            CREATE TRIGGER remove_released_session AFTER UPDATE OF released_at ON leases
            WHEN NEW.released_at IS NOT NULL
            BEGIN
                DELETE FROM running_sessions WHERE lease_id = NEW.id;
            END;
            """)
    }
}
