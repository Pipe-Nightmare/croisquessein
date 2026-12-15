/// A remote dispatch's binding and outcome (S-125), on S-104's claim row. `item` and `repository`
/// are written once the target resolves and before any start, so a claim interrupted after that
/// point is settled from the item's lease rather than guessed. `detail` holds the outcome a repeat
/// answers with. No path, command or credential.
enum M030RemoteDispatch {
    static let migration = Migration("remote dispatch binding") { connection in
        try connection.execute("""
            ALTER TABLE remote_actions ADD COLUMN item TEXT;
            ALTER TABLE remote_actions ADD COLUMN repository TEXT;
            ALTER TABLE remote_actions ADD COLUMN detail TEXT;
            """)
    }
}
