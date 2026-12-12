/// One interpretation of the worker's receipt per session (S-61).
enum M019ImprovementNotes {
    static let migration = Migration("improvement notes") { connection in
        try connection.execute("""
            CREATE TABLE improvement_notes (
                session_id INTEGER PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
                record TEXT NOT NULL
            ) STRICT;
            """)
    }
}
