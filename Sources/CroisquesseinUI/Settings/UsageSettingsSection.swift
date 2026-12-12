import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Usage (S-78): where each account's usage figures are read from, Claude Code's status
/// file and Codex's sessions folder (`docs/ADAPTERS.md#usage-sources`), each with its default shown.
/// Claude Code hands its figures only to a status line command, so until the user sets one up to
/// save them, Claude Code's windows read "no data", and the footer says so. It edits a
/// `UsageSettings` value and stores nothing itself; `SettingsView` binds it to the store.
public struct UsageSettingsSection: View {
    @Binding private var settings: UsageSettings

    public init(settings: Binding<UsageSettings>) {
        _settings = settings
    }

    /// Strings in the `UsageSettings` table, `Resources/UsageSettings.xcstrings`.
    public enum Strings {
        public static let table = "UsageSettings"
        public static let titleKey = "usageSettings.title"
        public static let claudeStatusFileKey = "usageSettings.claudeStatusFile"
        public static let codexSessionsKey = "usageSettings.codexSessions"
        public static let notSetKey = "usageSettings.notSet"
        public static let defaultKey = "usageSettings.default"
        public static let footerKey = "usageSettings.footer"
        public static let keys = [titleKey, claudeStatusFileKey, codexSessionsKey, notSetKey, defaultKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }

        /// "Default: ~/.codex/sessions".
        public static func defaultPath(_ path: String, bundle: Bundle? = nil) -> String {
            String(format: string(defaultKey, bundle: bundle), path)
        }
    }

    public var body: some View {
        Section {
            path(Strings.claudeStatusFileKey, text: $settings.claudeStatusFile, default: UsageSettings.defaultClaudeStatusFile)
            path(Strings.codexSessionsKey, text: $settings.codexSessions, default: UsageSettings.defaultCodexSessions)
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }

    private func path(_ key: String, text: Binding<String>, default path: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField(Strings.string(key), text: text, prompt: Text(Strings.string(Strings.notSetKey)))
            Text(Strings.defaultPath(path))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
