/// The poller only visits open follow-ups; the outcome record carries their status and next due time.
enum M022PullRequests {
    static let migration = Migration("pull request follow-ups") { connection in
        try connection.execute("""
            CREATE INDEX outcomes_awaiting_merge ON outcomes (id, item) WHERE step = 'awaiting merge';
            """)
    }
}
