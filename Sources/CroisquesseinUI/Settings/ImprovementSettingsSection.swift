import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Improvements (S-60): the flag factor. A session's tokens, tool calls, duration or
/// lease time strictly over this many times the median of its class and tier is a flag. It edits
/// an `ImprovementSettings` value and stores nothing itself; `SettingsView` binds it to the store.
public struct ImprovementSettingsSection: View {
    @Binding private var settings: ImprovementSettings

    public init(settings: Binding<ImprovementSettings>) {
        _settings = settings
    }

    /// Strings in the `ImprovementSettings` table, `Resources/ImprovementSettings.xcstrings`.
    public enum Strings {
        public static let table = "ImprovementSettings"
        public static let titleKey = "improvementSettings.title"
        public static let factorKey = "improvementSettings.factor"
        public static let footerKey = "improvementSettings.footer"
        public static let keys = [titleKey, factorKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    /// The factor as the stepper shows it, such as `2×` or `2.5×`.
    static func factorText(_ factor: Double) -> String {
        factor.formatted(.number.precision(.fractionLength(0...1))) + "×"
    }

    public var body: some View {
        Section {
            Stepper(value: $settings.flagFactor, in: ImprovementSettings.flagFactorRange, step: 0.5) {
                LabeledContent(Strings.string(Strings.factorKey), value: Self.factorText(settings.flagFactor))
            }
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}
