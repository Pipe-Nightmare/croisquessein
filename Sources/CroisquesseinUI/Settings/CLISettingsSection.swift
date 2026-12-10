import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Command-line tools: the folders Croisquessein looks in for `claude` and `codex`.
/// It edits the path as text and stores nothing itself; `SettingsView` binds it to the store.
public struct CLISettingsSection: View {
    @Binding private var searchPath: String

    public init(searchPath: Binding<String>) {
        _searchPath = searchPath
    }

    /// Strings in the `CLISettings` table, `Resources/CLISettings.xcstrings`.
    public enum Strings {
        public static let table = "CLISettings"
        public static let titleKey = "cliSettings.title"
        public static let searchPathKey = "cliSettings.searchPath"
        public static let useStandardKey = "cliSettings.useStandard"
        public static let footerKey = "cliSettings.footer"
        public static let keys = [titleKey, searchPathKey, useStandardKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.searchPathKey), text: $searchPath,
                prompt: Text(verbatim: CLISearchPath.standard.text))
            Button(Strings.string(Strings.useStandardKey)) {
                searchPath = CLISearchPath.standard.text
            }
            .disabled(CLISearchPath(text: searchPath) == .standard)
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}
