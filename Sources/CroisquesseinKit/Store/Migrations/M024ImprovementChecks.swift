enum M024ImprovementChecks {
    static let migration = Migration("improvement effect checks") { connection in
        try connection.execute("""
            ALTER TABLE filed_improvements ADD COLUMN effect_check TEXT;
            """)
    }
}
