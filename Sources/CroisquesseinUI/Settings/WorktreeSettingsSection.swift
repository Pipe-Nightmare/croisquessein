import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Worktrees: the folder each item's worktree goes in (`docs/ADAPTERS.md#worktrees`).
/// It edits a `WorktreeSettings` value and stores nothing itself; `SettingsView` binds it to the
/// store.
public struct WorktreeSettingsSection: View {
    @Binding private var settings: WorktreeSettings

    public init(settings: Binding<WorktreeSettings>) {
        _settings = settings
    }

    /// Strings in the `WorktreeSettings` table, `Resources/WorktreeSettings.xcstrings`.
    public enum Strings {
        public static let table = "WorktreeSettings"
        public static let titleKey = "worktreeSettings.title"
        public static let rootKey = "worktreeSettings.root"
        public static let defaultRootKey = "worktreeSettings.defaultRoot"
        public static let footerKey = "worktreeSettings.footer"
        public static let keys = [titleKey, rootKey, defaultRootKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.rootKey), text: $settings.root,
                prompt: Text(Strings.string(Strings.defaultRootKey)))
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}
