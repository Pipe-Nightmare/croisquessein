/// The inbox reads session evidence in exit order, including a timestamp cutoff for older sources.
enum M020Inbox {
    static let migration = Migration("inbox session evidence") { connection in
        try connection.execute("""
            CREATE INDEX sessions_by_item_exit ON sessions (item, ended_at DESC, id DESC);
            """)
    }
}
