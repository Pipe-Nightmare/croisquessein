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
///
/// S-175: a search collapses the groups and fields it does not find rather than removing them, so
/// a field keeps what was typed into it while hidden. The field or group a link opened wears the
/// accent ring, and its field takes the keyboard focus.
struct SetupPanel: View {
    let setup: ConfigSetupModel
    let groups: [ConfigFieldGroup]
    let clis: [ConfigCLIRow]
    let footer: String
    let enabled: Bool
    let highlighted: ConfigRepair?
    let refusals: [String: String]
    var search: ConfigSearch = .none
    /// The field or group a link opened, by id.
    var target: String?
    let commit: (String, String) -> Void

    var body: some View {
        let shown = groups.filter { !search.hides(block: $0.id) }
        VStack(alignment: .leading, spacing: 0) {
            if !setup.known {
                Text(WorkspaceStrings.text("workspace.config.unknown"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.bottom, 18)
            }
            ForEach(groups) { group in
                let ring = highlighted?.anchor == group.id
                let targeted = target == group.id
                let fields = group.fields.filter { !search.hides(field: $0.id) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: group.title)
                        .typeStyle(.body)
                        .fontWeight(.bold)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.fields) { field in
                        SetupFieldRow(
                            field: field, refusal: refusals[field.id], enabled: enabled, targeted: target == field.id
                        ) { commit(field.id, $0) }
                            .collapsed(search.hides(field: field.id), gap: 10)
                            .probedFrame("shown.\(field.id)")
                            .id(field.id)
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
                            .collapsed(search.isActive, gap: 10)
                        }
                    }
                }
                .padding(ring || targeted ? 10 : 0)
                .overlay {
                    if ring {
                        RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous)
                            .strokeBorder(StatusRole.attention.role, lineWidth: ConfigLayout.ringWidth)
                    } else if targeted {
                        RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: ConfigLayout.ringWidth)
                            .probedFrame("config.target")
                    }
                }
                .collapsed(fields.isEmpty && search.isActive, gap: group.id == shown.first?.id ? 0 : 18)
                .id(group.id)
            }
            if !footer.isEmpty {
                Text(verbatim: footer)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .collapsed(search.isActive, gap: 18)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
    }
}

/// S-154: one field. In the window it is a text field sent when the user presses Return or leaves
/// it; the typed text stays after a refusal so it can be corrected. A capture draws the value.
/// S-175: the field a link opened wears the accent ring and takes the keyboard focus.
struct SetupFieldRow: View {
    let field: ConfigField
    let refusal: String?
    let enabled: Bool
    var targeted = false
    let commit: (String) -> Void
    @Environment(\.drawsForCapture) private var drawsForCapture
    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: field.label)
                    .typeStyle(.body)
                    .fontWeight(targeted ? .semibold : nil)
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
                        .overlay {
                            if targeted {
                                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: ConfigLayout.ringWidth)
                                    .probedFrame("config.target")
                            }
                        }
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
                        .overlay {
                            if targeted {
                                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: ConfigLayout.ringWidth)
                                    .padding(-3)
                                    .probedFrame("config.target")
                            }
                        }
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
        .probedFrame("field.\(field.id)")
        .accessibilityAddTraits(targeted ? .isSelected : [])
        .onChange(of: field.value) { _, _ in draft = nil }
        .task(id: targeted) {
            // Opened by a link: the field takes the keyboard, once the page has scrolled to it.
            guard targeted, enabled, !drawsForCapture else { return }
            try? await Task.sleep(for: .milliseconds(300))
            focused = true
        }
    }

    private var text: Binding<String> {
        Binding(get: { draft ?? field.value }, set: { draft = $0 })
    }

    private func send() {
        guard let draft, draft != field.value else { return }
        commit(draft)
    }
}

/// S-175: a part of Configuration a search hides. It stays in the page at no height, so whatever
/// was typed into it survives the search; it draws nothing, takes no pointer or keyboard and is
/// not spoken. `gap` is the space above it while it shows.
struct CollapsedModifier: ViewModifier {
    let hidden: Bool
    let gap: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(.top, hidden ? 0 : gap)
            .frame(maxHeight: hidden ? 0 : nil, alignment: .top)
            .clipped()
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .disabled(hidden)
            .accessibilityHidden(hidden)
    }
}

extension View {
    /// Collapses this part while `hidden` (S-175), keeping its state; `gap` above it otherwise.
    func collapsed(_ hidden: Bool, gap: CGFloat = 0) -> some View {
        modifier(CollapsedModifier(hidden: hidden, gap: gap))
    }
}

/// S-175: Configuration's search: a field that finds settings by name across every part of the
/// page, how many it found, and a button that clears it. A capture draws the text it holds.
struct ConfigSearchBar: View {
    let search: ConfigSearch
    @Binding var text: String
    let interactive: Bool

    init(search: ConfigSearch, text: Binding<String>, interactive: Bool) {
        self.search = search
        _text = text
        self.interactive = interactive
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityHidden(true)
                if interactive {
                    TextField(PolishSetupStrings.text("setup.search.label"), text: $text,
                              prompt: Text(PolishSetupStrings.text("setup.search.prompt")))
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .accessibilityLabel(Text(PolishSetupStrings.text("setup.search.label")))
                        .accessibilityIdentifier("config.search")
                        .onExitCommand { text = "" }
                } else {
                    Text(verbatim: search.text.isEmpty ? PolishSetupStrings.text("setup.search.prompt") : search.text)
                        .foregroundStyle(search.text.isEmpty ? Palette.textSecondary : Palette.textPrimary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if search.isActive {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(!interactive)
                    .help(PolishSetupStrings.text("setup.search.clear"))
                    .accessibilityLabel(Text(PolishSetupStrings.text("setup.search.clear")))
                }
            }
            .typeStyle(.body)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: 420)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .probedFrame("config.search")
            // Nothing found is said once, below, with Clear search.
            if search.isActive, !search.foundNothing {
                Text(PolishSetupStrings.found(search.count))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.updatesFrequently)
                    .probedFrame("config.search.count")
            }
            Spacer(minLength: 0)
        }
    }
}

/// S-175: a search that found nothing: what was typed, that typed settings are kept, and Clear search.
struct ConfigNoMatch: View {
    let text: String
    let clear: () -> Void

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            Text(PolishSetupStrings.foundNothing(text))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(PolishSetupStrings.text("setup.search.none.detail"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: clear) {
                Label(PolishSetupStrings.text("setup.search.clear"), systemImage: "xmark.circle")
            }
            .buttonStyle(ConfigButtonStyle())
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .multilineTextAlignment(.center)
        .padding(.vertical, 28)
        .surface(.surface)
        .probedFrame("config.search.none")
    }
}

/// S-175: a link opened Configuration on a setting it no longer holds. It says so, by the name the
/// link gave, and never scrolls to another setting in its place; Back, above, returns to the caller.
struct ConfigVanishedNotice: View {
    let label: String?
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: StatusRole.attention.symbol)
                .foregroundStyle(StatusRole.attention.role)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(PolishSetupStrings.text("setup.vanished.title"))
                    .typeStyle(.body)
                    .fontWeight(.bold)
                    .foregroundStyle(Palette.textPrimary)
                Text(PolishSetupStrings.vanished(label))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: dismiss) {
                    Label(PolishSetupStrings.text("setup.vanished.all"), systemImage: "list.bullet")
                }
                .buttonStyle(ConfigButtonStyle())
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(Surfaces.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                .strokeBorder(StatusRole.attention.role, lineWidth: ConfigLayout.ringWidth)
        }
        .accessibilityElement(children: .contain)
        .probedFrame("config.vanished")
    }
}
