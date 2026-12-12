import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Checkouts: each repository's main checkout, the folder its worktrees are made from (S-80,
/// `docs/ADAPTERS.md#work-source`). Every stored repository is listed, then each one the live queue names with no
/// folder, its field empty. A folder is sent when the user presses Return or leaves the field, since the service
/// checks it; a refusal shows under the field with its reason, and a checkout whose `origin` names another
/// repository shows the warning it was stored with. It stores nothing itself; `SettingsView` gives it the model's
/// rows and `setCheckout`.
public struct CheckoutSettingsSection: View {
    private let rows: [Checkout]
    private let refusals: [String: String]
    private let set: (_ repository: String, _ folder: String) -> Void
    @State private var drafts: [String: String] = [:]
    @FocusState private var focused: String?

    public init(
        rows: [Checkout], refusals: [String: String], set: @escaping (_ repository: String, _ folder: String) -> Void
    ) {
        self.rows = rows
        self.refusals = refusals
        self.set = set
    }

    /// Strings in the `CheckoutSettings` table, `Resources/CheckoutSettings.xcstrings`.
    public enum Strings {
        public static let table = "CheckoutSettings"
        public static let titleKey = "checkoutSettings.title"
        public static let folderPromptKey = "checkoutSettings.folder.prompt"
        public static let missingKey = "checkoutSettings.missing"
        public static let refusedKey = "checkoutSettings.refused"
        public static let warningKey = "checkoutSettings.warning"
        public static let noneKey = "checkoutSettings.none"
        public static let footerKey = "checkoutSettings.footer"
        public static let keys = [titleKey, folderPromptKey, missingKey, refusedKey, warningKey, noneKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }

        /// "Not stored: <reason>".
        public static func refused(_ reason: String, bundle: Bundle? = nil) -> String {
            String(format: string(refusedKey, bundle: bundle), reason)
        }

        /// "Stored, but <warning>".
        public static func warning(_ warning: String, bundle: Bundle? = nil) -> String {
            String(format: string(warningKey, bundle: bundle), warning)
        }
    }

    public var body: some View {
        Section {
            if rows.isEmpty {
                Text(Strings.string(Strings.noneKey)).foregroundStyle(.secondary)
            }
            ForEach(rows, id: \.repository) { row in
                VStack(alignment: .leading, spacing: 4) {
                    TextField(row.repository, text: draft(row), prompt: Text(Strings.string(Strings.folderPromptKey)))
                        .focused($focused, equals: row.repository)
                        .onSubmit { commit(row) }
                    if let reason = refusals[row.repository] {
                        Text(Strings.refused(reason)).font(.caption).foregroundStyle(.red)
                    } else if let warning = row.warning {
                        Text(Strings.warning(warning)).font(.caption).foregroundStyle(.orange)
                    } else if !row.isSet {
                        Text(Strings.string(Strings.missingKey)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
        .onChange(of: focused) { previous, _ in
            if let previous, let row = rows.first(where: { $0.repository == previous }) { commit(row) }
        }
    }

    /// The field's text: what the user is typing, else the stored folder.
    private func draft(_ row: Checkout) -> Binding<String> {
        Binding(get: { drafts[row.repository] ?? row.folder }, set: { drafts[row.repository] = $0 })
    }

    /// Sends a folder that differs from the stored one. The typed text stays in the field, so a refused folder
    /// can be corrected rather than retyped.
    private func commit(_ row: Checkout) {
        guard let typed = drafts[row.repository], typed != row.folder else { return }
        set(row.repository, typed)
    }
}
