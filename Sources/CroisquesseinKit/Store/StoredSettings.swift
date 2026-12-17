import Foundation

/// Typed user settings over the `settings` table. Each is one row holding JSON; no row means
/// the setting's default.
extension Store {
    /// The `settings` key Settings → Config source is stored under (D-12).
    public static let configSettingsKey = "config.settings"

    /// The CLI search path: `CLISearchPath.standard` until the user sets one. A stored empty
    /// path stays empty, so clearing the field means look nowhere.
    public func cliSearchPath() throws -> CLISearchPath {
        try decoded(CLISearchPath.settingKey) ?? .standard
    }

    public func setCLISearchPath(_ path: CLISearchPath) throws {
        try encode(path, for: CLISearchPath.settingKey)
    }

    /// Settings → Config source, or the defaults until the user sets it.
    public func configSettings() throws -> ConfigSettings {
        try decoded(Self.configSettingsKey) ?? ConfigSettings()
    }

    public func setConfigSettings(_ settings: ConfigSettings) throws {
        try encode(settings, for: Self.configSettingsKey)
    }

    /// The `settings` key the last reviewed run is stored under (S-141).
    public static let reviewedRunKey = "runControl.reviewed"

    /// The last selected run that was started or scheduled from its review (S-141): its mode,
    /// bound and selection, which the menu bar's unattended start reuses. Nil until one is.
    public func reviewedRun() throws -> RunRequest? {
        try decoded(Self.reviewedRunKey)
    }

    public func setReviewedRun(_ request: RunRequest) throws {
        try encode(request, for: Self.reviewedRunKey)
    }

    private func decoded<Value: Decodable>(_ key: String) throws -> Value? {
        guard let text = try setting(key) else { return nil }
        return try JSONDecoder().decode(Value.self, from: Data(text.utf8))
    }

    private func encode(_ value: some Encodable, for key: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(value), as: UTF8.self), for: key)
    }
}
