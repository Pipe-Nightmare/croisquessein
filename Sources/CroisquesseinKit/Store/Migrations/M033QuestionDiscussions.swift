/// Each open question's local discussion (S-145): one row per turn, by request and turn number.
/// `record` is the turn as JSON: what the person said, the account asked, the CLI's conversation
/// id, the reply and how the turn ended. Kept apart from the question's answer, which it never is.
enum M033QuestionDiscussions {
    static let migration = Migration("question discussions") { connection in
        try connection.execute("""
            CREATE TABLE question_discussions (
                entry TEXT NOT NULL,
                turn INTEGER NOT NULL,
                record TEXT NOT NULL,
                PRIMARY KEY (entry, turn)
            ) STRICT;
            """)
    }
}
