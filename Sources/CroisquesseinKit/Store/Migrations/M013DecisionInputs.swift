/// What each decision was made from (S-75): its inputs as JSON, a versioned `DecisionInputs`. A
/// decision stored before this migration has none and reads "inputs not recorded".
enum M013DecisionInputs {
    static let migration = Migration("decision inputs") { connection in
        try connection.execute("ALTER TABLE decisions ADD COLUMN inputs TEXT;")
    }
}
