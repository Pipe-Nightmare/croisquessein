import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Config source: the source folder, the shared rules file, Codex's override and the
/// skills folder inside it, where Codex reads its rules and skills, Claude Code's canary file, and how long the
/// source must settle before it is rendered (S-14). Settings' own view
/// registers this section (D-12); it edits a `ConfigSettings` value and stores nothing itself.
public struct ConfigSettingsSection: View {
    @Binding private var settings: ConfigSettings

    public init(settings: Binding<ConfigSettings>) {
        _settings = settings
    }

    /// Strings in the `ConfigSettings` table, `Resources/ConfigSettings.xcstrings`.
    public enum Strings {
        public static let table = "ConfigSettings"
        public static let titleKey = "configSettings.title"
        public static let sourceFolderKey = "configSettings.sourceFolder"
        public static let sharedRulesFileKey = "configSettings.sharedRulesFile"
        public static let codexOverrideFileKey = "configSettings.codexOverrideFile"
        public static let noneKey = "configSettings.none"
        public static let skillsFolderKey = "configSettings.skillsFolder"
        public static let codexRulesFileKey = "configSettings.codexRulesFile"
        public static let codexSkillsFolderKey = "configSettings.codexSkillsFolder"
        public static let claudeCanaryFileKey = "configSettings.claudeCanaryFile"
        public static let settleSecondsKey = "configSettings.settleSeconds"
        public static let footerKey = "configSettings.footer"

        public static let keys = [
            titleKey, sourceFolderKey, sharedRulesFileKey, codexOverrideFileKey, noneKey, skillsFolderKey,
            codexRulesFileKey, codexSkillsFolderKey, claudeCanaryFileKey, settleSecondsKey, footerKey,
        ]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String) -> String {
            string(key, bundle: .module)
        }

        public static func string(_ key: String, bundle: Bundle) -> String {
            bundle.localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            TextField(Strings.string(Strings.sourceFolderKey), text: optional(\.sourceFolder))
            TextField(Strings.string(Strings.sharedRulesFileKey), text: $settings.sharedRulesFile)
            TextField(
                Strings.string(Strings.codexOverrideFileKey),
                text: optional(\.codexOverrideFile),
                prompt: Text(Strings.string(Strings.noneKey))
            )
            TextField(Strings.string(Strings.skillsFolderKey), text: $settings.skillsFolder)
            TextField(Strings.string(Strings.codexRulesFileKey), text: $settings.codexRulesFile)
            TextField(Strings.string(Strings.codexSkillsFolderKey), text: $settings.codexSkillsFolder)
            TextField(Strings.string(Strings.claudeCanaryFileKey), text: $settings.claudeCanaryFile)
            TextField(Strings.string(Strings.settleSecondsKey), value: $settings.settleSeconds, format: .number)
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }

    /// A text binding for an optional setting: an empty field means nil.
    private func optional(_ keyPath: WritableKeyPath<ConfigSettings, String?>) -> Binding<String> {
        Binding(
            get: { settings[keyPath: keyPath] ?? "" },
            set: { settings[keyPath: keyPath] = $0.isEmpty ? nil : $0 }
        )
    }
}
