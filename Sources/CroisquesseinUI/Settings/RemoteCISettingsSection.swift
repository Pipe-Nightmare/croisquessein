import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Remote CI: the command that prints the account's remote CI queue and how often it
/// is read (`docs/ADAPTERS.md#remote-ci-queue`). It edits a `RemoteCISettings` value and stores
/// nothing itself; `SettingsView` binds it to the store.
public struct RemoteCISettingsSection: View {
    @Binding private var settings: RemoteCISettings

    public init(settings: Binding<RemoteCISettings>) {
        _settings = settings
    }

    /// Strings in the `RemoteCISettings` table, `Resources/RemoteCISettings.xcstrings`.
    public enum Strings {
        public static let table = "RemoteCISettings"
        public static let titleKey = "remoteCISettings.title"
        public static let commandKey = "remoteCISettings.command"
        public static let notSetKey = "remoteCISettings.notSet"
        public static let intervalKey = "remoteCISettings.interval"
        public static let footerKey = "remoteCISettings.footer"
        public static let keys = [titleKey, commandKey, notSetKey, intervalKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }

        /// "Read every (minutes): 3".
        public static func interval(_ minutes: Int, bundle: Bundle? = nil) -> String {
            String(format: string(intervalKey, bundle: bundle), minutes)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.commandKey), text: $settings.command,
                prompt: Text(Strings.string(Strings.notSetKey)))
            Stepper(value: $settings.intervalMinutes, in: 1...60) {
                Text(Strings.interval(settings.intervalMinutes))
            }
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}
