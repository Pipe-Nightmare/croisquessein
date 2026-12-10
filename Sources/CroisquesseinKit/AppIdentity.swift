/// Who the app is. Every place that shows the app's name or version reads it from here:
/// the window title, the menu bar item and `croisquessein-dev version`.
public enum AppIdentity {
    /// The app's name. Not translated: it is the same in every locale.
    public static let name = "Croisquessein"

    /// The package version. The app target's `MARKETING_VERSION` matches it (checked by a test).
    public static let version = "0.1.0"
}
