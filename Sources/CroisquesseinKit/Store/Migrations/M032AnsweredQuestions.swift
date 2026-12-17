/// The human decisions whose rulings their sources confirmed (S-144): one row per answer, kept apart
/// from the live inbox so Decisions can reopen it after the request is gone. `record` is the
/// answered question as JSON; times are Unix seconds. A decision answered again later is a new row.
enum M032AnsweredQuestions {
    static let migration = Migration("answered questions") { connection in
        try connection.execute("""
            CREATE TABLE answered_questions (
                entry TEXT NOT NULL,
                answered_at INTEGER NOT NULL,
                confirmed_at INTEGER NOT NULL,
                record TEXT NOT NULL,
                PRIMARY KEY (entry, answered_at)
            ) STRICT;
            CREATE INDEX answered_questions_by_confirmation ON answered_questions (confirmed_at DESC);
            """)
    }
}
