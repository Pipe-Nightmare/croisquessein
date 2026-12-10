import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Runs: how a session is stopped (`docs/ADAPTERS.md#clean-stop`): the grace period
/// between the interrupt and the kill, and the command that stops a session's verification. It
/// edits a `StopSettings` value and stores nothing itself; `SettingsView` binds it to the store.
public struct RunSettingsSection: View {
    @Binding private var settings: StopSettings

    public init(settings: Binding<StopSettings>) {
        _settings = settings
    }

    /// Strings in the `RunSettings` table, `Resources/RunSettings.xcstrings`.
    public enum Strings {
        public static let table = "RunSettings"
        public static let titleKey = "runSettings.title"
        public static let graceKey = "runSettings.grace"
        public static let verificationKey = "runSettings.verificationStop"
        public static let verificationPromptKey = "runSettings.verificationStop.prompt"
        public static let footerKey = "runSettings.footer"
        public static let keys = [titleKey, graceKey, verificationKey, verificationPromptKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.graceKey), value: $settings.gracePeriod,
                format: .number.precision(.fractionLength(0...1)))
            TextField(
                Strings.string(Strings.verificationKey), text: $settings.verificationStopCommand,
                prompt: Text(Strings.string(Strings.verificationPromptKey)))
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}
