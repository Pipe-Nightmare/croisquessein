import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Prompts: the prompt template for each class of item a worker can take (S-34). Each is
/// the worker brief, with `{id}`, `{title}` and the item's other fields as placeholders; a class
/// left empty gets no brief, so its items are never dispatched. A decision owed goes to the gate,
/// never to a worker, so it has no field. It edits a `PromptSettings` value and stores nothing
/// itself; `SettingsView` binds it to the store.
public struct PromptSettingsSection: View {
    @Binding private var settings: PromptSettings

    public init(settings: Binding<PromptSettings>) {
        _settings = settings
    }

    /// The classes with a field, in rank order: every class but a decision owed.
    public static let classes = QueueItem.ItemClass.allCases.filter { $0 != .decisionOwed }

    /// Strings in the `PromptSettings` table, `Resources/PromptSettings.xcstrings`.
    public enum Strings {
        public static let table = "PromptSettings"
        public static let titleKey = "promptSettings.title"
        public static let notSetKey = "promptSettings.notSet"
        public static let footerKey = "promptSettings.footer"
        public static let keys = [titleKey, notSetKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }

        /// A field's label: the class's name as the board's column shows it.
        public static func label(_ itemClass: QueueItem.ItemClass, bundle: Bundle? = nil) -> String {
            BoardStrings.className(itemClass, bundle: bundle)
        }

        /// The footer, naming every placeholder, which are the same in every locale.
        public static func footer(bundle: Bundle? = nil) -> String {
            String(format: string(footerKey, bundle: bundle), PromptSettings.placeholders.joined(separator: " "))
        }
    }

    public var body: some View {
        Section {
            ForEach(Self.classes, id: \.self) { itemClass in
                TextField(
                    Strings.label(itemClass), text: $settings[itemClass],
                    prompt: Text(Strings.string(Strings.notSetKey)), axis: .vertical)
                    .lineLimit(1...4)
            }
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.footer())
        }
    }
}
