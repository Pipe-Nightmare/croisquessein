import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Work source: the command that prints the ranked queue and the one that lists owed
/// decisions (`docs/ADAPTERS.md#work-source`). It edits a `WorkSourceSettings` value and stores
/// nothing itself; `SettingsView` binds it to the store.
public struct WorkSourceSettingsSection: View {
    @Binding private var settings: WorkSourceSettings

    public init(settings: Binding<WorkSourceSettings>) {
        _settings = settings
    }

    /// Strings in the `WorkSourceSettings` table, `Resources/WorkSourceSettings.xcstrings`.
    public enum Strings {
        public static let table = "WorkSourceSettings"
        public static let titleKey = "workSourceSettings.title"
        public static let queueCommandKey = "workSourceSettings.queueCommand"
        public static let decisionsCommandKey = "workSourceSettings.decisionsCommand"
        public static let notSetKey = "workSourceSettings.notSet"
        public static let footerKey = "workSourceSettings.footer"
        public static let keys = [titleKey, queueCommandKey, decisionsCommandKey, notSetKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.queueCommandKey), text: $settings.queueCommand,
                prompt: Text(Strings.string(Strings.notSetKey)))
            TextField(
                Strings.string(Strings.decisionsCommandKey), text: $settings.decisionsCommand,
                prompt: Text(Strings.string(Strings.notSetKey)))
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}
