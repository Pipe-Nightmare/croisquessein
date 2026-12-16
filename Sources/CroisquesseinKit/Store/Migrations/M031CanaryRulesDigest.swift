/// The digest of the rules a tool loads, as they were when its canary value was last drawn (B-21).
/// A render whose rules match it keeps the value, so a passed canary stays proven. Null before the
/// first render that records one, which then draws a new value as every render used to.
enum M031CanaryRulesDigest {
    static let migration = Migration("canary rules digest") { connection in
        try connection.execute("ALTER TABLE canaries ADD COLUMN rules_digest TEXT;")
    }
}
