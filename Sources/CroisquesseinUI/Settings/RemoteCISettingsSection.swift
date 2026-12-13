import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Remote CI: the command that prints the account's remote CI queue and how often it
/// is read (`docs/ADAPTERS.md#remote-ci-queue`). It edits a `RemoteCISettings` value and stores
/// nothing itself; `SettingsView` binds it to the store.
public struct RemoteCISettingsSection: View {
    @Binding private var settings: RemoteCISettings
    @Environment(\.drawsForCapture) private var drawsForCapture

    private let repositories: [String]

    public init(settings: Binding<RemoteCISettings>, repositories: [String] = []) {
        _settings = settings
        self.repositories = repositories
    }

    /// Strings in the `RemoteCISettings` table, `Resources/RemoteCISettings.xcstrings`.
    public enum Strings {
        public static let table = "RemoteCISettings"
        public static let titleKey = "remoteCISettings.title"
        public static let commandKey = "remoteCISettings.command"
        public static let notSetKey = "remoteCISettings.notSet"
        public static let intervalKey = "remoteCISettings.interval"
        public static let footerKey = "remoteCISettings.footer"
        public static let thresholdKey = "remoteCISettings.threshold"
        public static let runnerKindKey = "remoteCISettings.runnerKind"
        public static let keys = [titleKey, commandKey, notSetKey, intervalKey, footerKey, thresholdKey, runnerKindKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }

        /// "Read every (minutes): 3".
        public static func interval(_ minutes: Int, bundle: Bundle? = nil) -> String {
            String(format: string(intervalKey, bundle: bundle), minutes)
        }

        public static func threshold(_ jobs: Int, bundle: Bundle? = nil) -> String {
            String(format: string(thresholdKey, bundle: bundle), jobs)
        }
    }

    public var body: some View {
        if drawsForCapture {
            VStack(alignment: .leading, spacing: 14) {
                title.typeStyle(.body).fontWeight(.semibold)
                fields
                footer.typeStyle(.detail).foregroundStyle(Palette.textSecondary)
            }
            .foregroundStyle(Palette.textPrimary)
            .padding(20)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        } else {
            Section { fields } header: { title } footer: { footer }
        }
    }

    private var title: Text { Text(Strings.string(Strings.titleKey)) }
    private var footer: Text { Text(Strings.string(Strings.footerKey)) }

    @ViewBuilder private var fields: some View {
        let command = Strings.string(Strings.commandKey)
        let notSet = Strings.string(Strings.notSetKey)
        let interval = Strings.interval(settings.intervalMinutes)
        let threshold = Strings.threshold(settings.threshold)
        if drawsForCapture {
            capturedRow(command, value: settings.isSet ? settings.command : notSet)
            capturedRow(interval, value: "−  +")
            capturedRow(threshold, value: "−  +")
        } else {
            TextField(command, text: $settings.command, prompt: Text(notSet))
            Stepper(value: $settings.intervalMinutes, in: 1...60) { Text(interval) }
            Stepper(value: $settings.threshold, in: 0...Int.max) { Text(threshold) }
        }
        ForEach(Set(repositories).union(settings.repositoryRunners.keys).sorted(), id: \.self) { repository in
            if drawsForCapture {
                capturedRow(repository, value: settings.runnerKind(for: repository))
            } else {
                LabeledContent {
                    TextField(
                        Strings.string(Strings.runnerKindKey),
                        text: runnerBinding(for: repository),
                        prompt: Text(RemoteCISettings.defaultRunnerKind))
                    .labelsHidden()
                    .accessibilityLabel(Text("\(repository) · \(Strings.string(Strings.runnerKindKey))"))
                } label: {
                    Text(verbatim: repository)
                }
            }
        }
    }

    private func capturedRow(_ label: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: label).typeStyle(.body)
            Spacer(minLength: 0)
            Text(verbatim: value)
                .typeStyle(.detail)
                .padding(8)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func runnerBinding(for repository: String) -> Binding<String> {
        Binding(
            get: { settings.repositoryRunners[repository] ?? "" },
            set: { settings.repositoryRunners[repository] = $0.isEmpty ? nil : $0 })
    }

    static var capture: some View {
        Self(
            settings: .constant(RemoteCISettings(
                command: "ci-queue", repositoryRunners: ["team/docs": "ubuntu-latest"])),
            repositories: ["team/app", "team/docs"])
            .frame(width: 540)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.ground)
    }
}
