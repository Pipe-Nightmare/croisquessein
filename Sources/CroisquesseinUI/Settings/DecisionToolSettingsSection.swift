import CroisquesseinKit
import SwiftUI

/// The command template used when the inbox sends a ruling to the repository's decision tool.
public struct DecisionToolSettingsSection: View {
    @Binding private var settings: WorkSourceSettings
    @Environment(\.drawsForCapture) private var drawsForCapture

    public init(settings: Binding<WorkSourceSettings>) {
        _settings = settings
    }

    public var body: some View {
        if drawsForCapture {
            VStack(alignment: .leading, spacing: 10) {
                title.typeStyle(.body).fontWeight(.semibold)
                command
                footer.typeStyle(.detail).foregroundStyle(Palette.textSecondary)
            }
            .padding(16)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        } else {
            Section { command } header: { title } footer: { footer }
        }
    }

    private var title: Text { Text(InboxStrings.string("inbox.settings.title")) }
    private var footer: Text { Text(InboxStrings.string("inbox.settings.footer")) }

    private var command: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            let label = InboxStrings.string("inbox.settings.command")
            let prompt = InboxStrings.string("inbox.settings.unset")
            if drawsForCapture {
                Text(label).typeStyle(.body)
                Text(settings.decisionToolCommand.isEmpty ? prompt : settings.decisionToolCommand)
                    .typeStyle(.detail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
            } else {
                TextField(label, text: $settings.decisionToolCommand, prompt: Text(prompt))
            }
        }
    }

    static var capture: some View {
        Self(settings: .constant(WorkSourceSettings(
            decisionToolCommand: "decision-resolve --repo {repository} --id {decision} --ruling {ruling}")))
            .foregroundStyle(Palette.textPrimary)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.ground)
    }
}
