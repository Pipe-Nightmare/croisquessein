/// One row per remote action (S-104), keyed by the enrolled client and its request ID. The row
/// is claimed before the effect and its result written after, so a repeat finds it. No credential.
enum M029RemoteActions {
    static let migration = Migration("remote action receipts") { connection in
        try connection.execute("""
            CREATE TABLE remote_actions (
                client TEXT NOT NULL,
                request TEXT NOT NULL,
                action TEXT NOT NULL,
                target TEXT NOT NULL,
                result TEXT,
                claimed_at INTEGER NOT NULL,
                PRIMARY KEY (client, request)
            ) STRICT;
            """)
    }
}
