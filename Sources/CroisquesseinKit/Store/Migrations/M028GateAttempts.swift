enum M028GateAttempts {
    static let migration = Migration("direct verification tickets") { connection in
        try connection.execute("""
            CREATE TABLE gate_attempts (
                evidence_key TEXT PRIMARY KEY,
                ticket TEXT NOT NULL UNIQUE,
                record TEXT NOT NULL,
                terminal INTEGER NOT NULL DEFAULT 0
            ) STRICT;
            """)
    }
}
