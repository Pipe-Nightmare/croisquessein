/// The wait is part of the confirmed outcome, written in the same transaction as the merge.
enum M025RunnerWait {
    static let migration = Migration("runner wait") { connection in
        try connection.execute("""
            CREATE INDEX outcomes_runner_wait ON outcomes (item, json_extract(record, '$.repository'), id)
            WHERE step = 'closed' AND json_extract(record, '$.runnerWaitSeconds') IS NOT NULL;
            """)
    }
}
