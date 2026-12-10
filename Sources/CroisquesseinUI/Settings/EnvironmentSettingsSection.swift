import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Environment: what a session's CLI may see besides its defaults
/// (`docs/ADAPTERS.md#environment`): the variable names passed from Croisquessein's environment
/// and the paths opened besides the worktree, for each tool. It edits an `EnvironmentSettings`
/// value and stores nothing itself; `SettingsView` binds it to the store.
public struct EnvironmentSettingsSection: View {
    @Binding private var settings: EnvironmentSettings

    public init(settings: Binding<EnvironmentSettings>) {
        _settings = settings
    }

    /// Strings in the `EnvironmentSettings` table, `Resources/EnvironmentSettings.xcstrings`.
    public enum Strings {
        public static let table = "EnvironmentSettings"
        public static let titleKey = "environmentSettings.title"
        public static let claudeVariablesKey = "environmentSettings.claudeCode.variables"
        public static let claudePathsKey = "environmentSettings.claudeCode.paths"
        public static let codexVariablesKey = "environmentSettings.codex.variables"
        public static let codexPathsKey = "environmentSettings.codex.paths"
        public static let variablesPromptKey = "environmentSettings.variables.prompt"
        public static let pathsPromptKey = "environmentSettings.paths.prompt"
        public static let footerKey = "environmentSettings.footer"
        public static let keys = [
            titleKey, claudeVariablesKey, claudePathsKey, codexVariablesKey, codexPathsKey, variablesPromptKey,
            pathsPromptKey, footerKey,
        ]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.claudeVariablesKey), text: $settings.claudeCodeVariables,
                prompt: Text(Strings.string(Strings.variablesPromptKey)))
            TextField(
                Strings.string(Strings.claudePathsKey), text: $settings.claudeCodePaths,
                prompt: Text(Strings.string(Strings.pathsPromptKey)), axis: .vertical)
                .lineLimit(1...4)
            TextField(
                Strings.string(Strings.codexVariablesKey), text: $settings.codexVariables,
                prompt: Text(Strings.string(Strings.variablesPromptKey)))
            TextField(
                Strings.string(Strings.codexPathsKey), text: $settings.codexPaths,
                prompt: Text(Strings.string(Strings.pathsPromptKey)), axis: .vertical)
                .lineLimit(1...4)
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}
