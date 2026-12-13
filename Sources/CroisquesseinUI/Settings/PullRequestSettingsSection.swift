import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings for following and updating a pull request through the forge.
public struct PullRequestSettingsSection: View {
    @Binding private var settings: OutcomeSettings

    public init(settings: Binding<OutcomeSettings>) {
        _settings = settings
    }

    public enum Strings {
        public static let table = "PullRequestSettings"
        public static let title = "pullRequestSettings.title"
        public static let command = "pullRequestSettings.command"
        public static let updateCommand = "pullRequestSettings.updateCommand"
        public static let updateLimit = "pullRequestSettings.updateLimit"
        public static let placeholder = "pullRequestSettings.placeholder"
        public static let footer = "pullRequestSettings.footer"
        public static let updateHelp = "pullRequestSettings.updateHelp"

        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            commandField(Strings.command, text: $settings.pullRequestStatusCommand)
            commandField(Strings.updateCommand, text: $settings.pullRequestUpdateCommand)
            Stepper(value: $settings.pullRequestUpdateLimit, in: 0...Int.max) {
                limitLabel
            }
        } header: {
            Text(Strings.string(Strings.title))
        } footer: {
            help
        }
    }

    private func commandField(_ label: String, text: Binding<String>) -> some View {
        TextField(Strings.string(label), text: text, prompt: Text(Strings.string(Strings.placeholder)))
    }

    private var limitLabel: some View {
        LabeledContent(Strings.string(Strings.updateLimit), value: settings.pullRequestUpdateLimit.formatted())
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Strings.string(Strings.footer))
            Text(Strings.string(Strings.updateHelp))
        }
    }

    static var capture: some View {
        Self(settings: .constant(OutcomeSettings(
            pullRequestStatusCommand: "pr-status", pullRequestUpdateCommand: "pr-update"
        ))).capturedSection
            .foregroundStyle(Palette.textPrimary)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.ground)
    }

    private var capturedSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Strings.string(Strings.title)).typeStyle(.body).fontWeight(.semibold)
            LabeledContent(Strings.string(Strings.command), value: settings.pullRequestStatusCommand)
            LabeledContent(Strings.string(Strings.updateCommand), value: settings.pullRequestUpdateCommand)
            limitLabel
            help.font(.caption).foregroundStyle(Palette.textSecondary)
        }
        .padding(16)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
    }
}
