import Foundation
import SwiftUI

/// The forge command prefix, persisted by Settings through the run outcome settings.
public struct PullRequestSettingsSection: View {
    @Binding private var command: String

    public init(command: Binding<String>) {
        _command = command
    }

    public enum Strings {
        public static let table = "PullRequestSettings"
        public static let title = "pullRequestSettings.title"
        public static let command = "pullRequestSettings.command"
        public static let placeholder = "pullRequestSettings.placeholder"
        public static let footer = "pullRequestSettings.footer"

        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.command), text: $command,
                prompt: Text(Strings.string(Strings.placeholder)))
        } header: {
            Text(Strings.string(Strings.title))
        } footer: {
            Text(Strings.string(Strings.footer))
        }
    }
}
