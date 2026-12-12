import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Held results (S-73): the instruction every worker brief ends with, asking a worker
/// whose only change records tracker state to commit it and stop with outcome held, and the
/// tracker files such a result may touch, one pattern per line. A held result touching any other
/// file is parked naming it. It edits a `HeldSettings` value and stores nothing itself;
/// `SettingsView` binds it to the store.
public struct HeldSettingsSection: View {
    @Binding private var settings: HeldSettings

    public init(settings: Binding<HeldSettings>) {
        _settings = settings
    }

    /// Strings in the `HeldSettings` table, `Resources/HeldSettings.xcstrings`.
    public enum Strings {
        public static let table = "HeldSettings"
        public static let titleKey = "heldSettings.title"
        public static let instructionKey = "heldSettings.instruction"
        public static let instructionPromptKey = "heldSettings.instruction.prompt"
        public static let patternsKey = "heldSettings.patterns"
        public static let batchSizeKey = "heldSettings.batchSize"
        public static let landingPromptKey = "heldSettings.landingPrompt"
        public static let batchFooterKey = "heldSettings.batchFooter"
        public static let footerKey = "heldSettings.footer"
        public static let keys = [
            titleKey, instructionKey, instructionPromptKey, patternsKey, footerKey,
            batchSizeKey, landingPromptKey, batchFooterKey,
        ]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.instructionKey), text: $settings.instruction,
                prompt: Text(Strings.string(Strings.instructionPromptKey)), axis: .vertical)
                .lineLimit(2...5)
            TextField(
                Strings.string(Strings.patternsKey), text: $settings.trackerPatterns,
                prompt: Text(HeldSettings.defaultTrackerPatterns), axis: .vertical)
                .lineLimit(3...8)
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
        Section {
            Stepper(value: $settings.batchSize, in: 1...Int.max) {
                LabeledContent(Strings.string(Strings.batchSizeKey), value: settings.batchSize.formatted())
            }
            TextField(
                Strings.string(Strings.landingPromptKey), text: $settings.landingPrompt,
                prompt: Text(HeldSettings.defaultLandingPrompt), axis: .vertical)
                .lineLimit(2...5)
        } footer: {
            Text(Strings.string(Strings.batchFooterKey))
        }
    }
}
