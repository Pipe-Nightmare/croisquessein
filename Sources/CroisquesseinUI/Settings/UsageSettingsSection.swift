import CroisquesseinKit
import Foundation
import SwiftUI

/// Accounts → Rules → Usage sources (S-153; S-78's Settings → Usage until then): where each
/// account's usage figures are read from, Claude Code's status file and Codex's sessions folder
/// (`docs/ADAPTERS.md#usage-sources`), each with its default shown. Claude Code hands its figures
/// only to a status line command, so until the user sets one up to save them, Claude Code's windows
/// read "no data", and the footer says so. A path is taken on Return and handed to `onSave`; it
/// stores nothing itself. A capture draws each path in a field-shaped box.
public struct UsageSettingsSection: View {
    public let sources: UsageSettings
    let enabled: Bool
    let onSave: (UsageSettings) -> Void
    @State private var claudeStatusFile: String
    @State private var codexSessions: String
    @Environment(\.drawsForCapture) private var drawsForCapture

    public init(sources: UsageSettings, enabled: Bool = true, onSave: @escaping (UsageSettings) -> Void) {
        self.sources = sources
        self.enabled = enabled
        self.onSave = onSave
        _claudeStatusFile = State(initialValue: sources.claudeStatusFile)
        _codexSessions = State(initialValue: sources.codexSessions)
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

    /// The sources with `edited` taken for one path: what Return hands on, or nil when nothing
    /// changed. Surrounding spaces are dropped; an empty path means no source, "no data".
    public nonisolated static func saving(
        _ sources: UsageSettings, claudeStatusFile: String? = nil, codexSessions: String? = nil
    ) -> UsageSettings? {
        var edited = sources
        if let claudeStatusFile { edited.claudeStatusFile = claudeStatusFile.trimmingCharacters(in: .whitespaces) }
        if let codexSessions { edited.codexSessions = codexSessions.trimmingCharacters(in: .whitespaces) }
        return edited == sources ? nil : edited
    }

    public var body: some View {
        RulesBlock(title: WorkspaceStrings.text("workspace.rules.sources")) {
            path(Strings.claudeStatusFileKey, text: $claudeStatusFile, shown: sources.claudeStatusFile,
                 default: UsageSettings.defaultClaudeStatusFile) {
                Self.saving(sources, claudeStatusFile: claudeStatusFile)
            }
            path(Strings.codexSessionsKey, text: $codexSessions, shown: sources.codexSessions,
                 default: UsageSettings.defaultCodexSessions) {
                Self.saving(sources, codexSessions: codexSessions)
            }
            Text(Strings.string(Strings.footerKey))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        // A refresh that brings another stored value replaces what is shown.
        .onChange(of: sources) { _, stored in
            claudeStatusFile = stored.claudeStatusFile
            codexSessions = stored.codexSessions
        }
    }

    private func path(
        _ key: String, text: Binding<String>, shown: String, default path: String,
        edited: @escaping () -> UsageSettings?
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Strings.string(key))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
            if drawsForCapture {
                FieldBox(text: shown.isEmpty ? Strings.string(Strings.notSetKey) : shown, alignment: .leading)
            } else {
                TextField(Strings.string(key), text: text, prompt: Text(Strings.string(Strings.notSetKey)))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .disabled(!enabled)
                    .onSubmit { if let edited = edited() { onSave(edited) } }
            }
            Text(Strings.defaultPath(path))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
        }
        .accessibilityElement(children: .contain)
    }
}
