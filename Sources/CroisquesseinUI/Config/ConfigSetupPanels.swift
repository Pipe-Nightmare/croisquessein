import CroisquesseinKit
import SwiftUI

/// S-154: Tool health: how many tools need attention, then one card per tool with its check, its
/// repair route and Rerun check.
struct ToolHealthSection: View {
    let model: ConfigViewModel
    let focus: Provider?
    let enabled: Bool
    let checking: Provider?
    let refusals: [Provider: String]
    let onRerun: (Provider) -> Void
    let onRepair: (ConfigRepair) -> Void

    /// The scroll anchor of `provider`'s card, which an Inbox request for its failed canary opens.
    static func anchor(_ provider: Provider) -> String { "config.tool.\(provider.rawValue)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ConfigSectionTitle(titleKey: "workspace.config.health", detailKey: "workspace.config.health.detail")
            MarkLine(
                mark: model.attention == 0
                    ? ConfigMark(role: StatusRole.landed.role, symbol: StatusRole.landed.symbol, wordKey: "config.tool.configured")
                    : ConfigMark(role: StatusRole.attention.role, symbol: StatusRole.attention.symbol, wordKey: "config.tool.unconfigured"),
                text: WorkspaceStrings.attention(model.attention))
            HStack(alignment: .top, spacing: Surfaces.gap) {
                ForEach(model.tools) { row in
                    ToolCard(
                        row: row, focused: focus == row.provider, enabled: enabled, checking: checking == row.provider,
                        refusal: refusals[row.provider], onRerun: { onRerun(row.provider) }, onRepair: onRepair)
                        .id(Self.anchor(row.provider))
                }
            }
        }
    }
}

/// S-154: a failed check's way to repair and rerun: the editor that corrects it, then Rerun check,
/// which waits out the 30-minute floor and needs rendered rules.
struct ToolCheckActions: View {
    let row: ConfigToolRow
    let enabled: Bool
    let checking: Bool
    let refusal: String?
    let onRerun: () -> Void
    let onRepair: (ConfigRepair) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let repair = row.repair {
                    Button { onRepair(repair) } label: {
                        Label(WorkspaceStrings.text(repair.titleKey), systemImage: "wrench.and.screwdriver")
                    }
                    .buttonStyle(ConfigButtonStyle())
                    .disabled(!enabled)
                    .accessibilityLabel(Text(verbatim: WorkspaceStrings.repair(repair, for: row.provider)))
                    .accessibilityIdentifier("config.repair.\(row.provider.rawValue)")
                }
                Button(action: onRerun) {
                    Label(WorkspaceStrings.text("workspace.config.rerun"), systemImage: "checkmark.seal")
                }
                .buttonStyle(ConfigButtonStyle())
                .disabled(!enabled || checking || !row.rerun.allowed)
                .accessibilityLabel(Text(verbatim: WorkspaceStrings.rerun(row.provider)))
                .accessibilityIdentifier("config.rerun.\(row.provider.rawValue)")
                Spacer(minLength: 0)
            }
            if row.rerun == .needsRender {
                Text(WorkspaceStrings.text("workspace.config.rerun.render"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            if let refusal {
                ConfigRefusalLine(text: refusal)
            }
        }
    }
}

/// A refusal in the failed role, with its symbol, so it never reads by colour alone.
struct ConfigRefusalLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: StatusRole.failed.symbol)
                .foregroundStyle(StatusRole.failed.role)
            Text(verbatim: text)
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// S-154: a heading over a part of Configuration and the line saying what it holds.
struct ConfigSectionTitle: View {
    let titleKey: String
    let detailKey: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(WorkspaceStrings.text(titleKey))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(WorkspaceStrings.text(detailKey))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
    }
}

/// S-154: groups of fields on one surface. Tools and rules shows each CLI beside the search path.
/// The group a Repair action opened wears the attention ring.
struct SetupPanel: View {
    let setup: ConfigSetupModel
    let groups: [ConfigFieldGroup]
    let clis: [ConfigCLIRow]
    let footer: String
    let enabled: Bool
    let highlighted: ConfigRepair?
    let refusals: [String: String]
    let commit: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !setup.known {
                Text(WorkspaceStrings.text("workspace.config.unknown"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            ForEach(groups) { group in
                let ring = highlighted?.anchor == group.id
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: group.title)
                        .typeStyle(.body)
                        .fontWeight(.bold)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.fields) { field in
                        SetupFieldRow(field: field, refusal: refusals[field.id], enabled: enabled) { commit(field.id, $0) }
                    }
                    if group.id == ConfigRepair.cliSearchPath.anchor {
                        ForEach(clis) { cli in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(verbatim: cli.provider.displayName)
                                    .typeStyle(.body)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Palette.textPrimary)
                                    .frame(width: ConfigLayout.labelWidth, alignment: .leading)
                                MarkLine(mark: cli.mark, text: cli.text)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .padding(ring ? 10 : 0)
                .overlay {
                    if ring {
                        RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous)
                            .strokeBorder(StatusRole.attention.role, lineWidth: ConfigLayout.ringWidth)
                    }
                }
                .id(group.id)
            }
            if !footer.isEmpty {
                Text(verbatim: footer)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
    }
}

/// S-154: one field. In the window it is a text field sent when the user presses Return or leaves
/// it; the typed text stays after a refusal so it can be corrected. A capture draws the value.
struct SetupFieldRow: View {
    let field: ConfigField
    let refusal: String?
    let enabled: Bool
    let commit: (String) -> Void
    @Environment(\.drawsForCapture) private var drawsForCapture
    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: field.label)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: ConfigLayout.fieldLabelWidth, alignment: .leading)
                if drawsForCapture {
                    let value = field.value.isEmpty ? field.prompt : field.value
                    Text(verbatim: value)
                        .typeStyle(.detail)
                        .foregroundStyle(field.value.isEmpty ? Palette.textSecondary : Palette.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
                } else {
                    TextField(field.label, text: text, prompt: Text(verbatim: field.prompt))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .focused($focused)
                        .onSubmit(send)
                        .onChange(of: focused) { _, now in if !now { send() } }
                        .disabled(!enabled)
                        .accessibilityLabel(Text(verbatim: field.label))
                        .accessibilityIdentifier("config.field.\(field.id)")
                }
            }
            Group {
                if let refusal {
                    ConfigRefusalLine(text: refusal)
                } else if let note = field.note {
                    Text(verbatim: note)
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(.leading, ConfigLayout.fieldLabelWidth + 12)
        }
        .onChange(of: field.value) { _, _ in draft = nil }
    }

    private var text: Binding<String> {
        Binding(get: { draft ?? field.value }, set: { draft = $0 })
    }

    private func send() {
        guard let draft, draft != field.value else { return }
        commit(draft)
    }
}
