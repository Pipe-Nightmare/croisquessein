import CroisquesseinKit
import SwiftUI
/// S-108's model and effort editor. S-176: edits go to a draft compared against the stored
/// settings, provider by provider with default and fast together. Nothing is stored until Save,
/// Cancel discards the draft without a write, and a refused or invalid save keeps it.
struct WorkerPolicySection: View {
    /// The stored settings.
    let settings: WorkerSettings
    /// Stores the settings, answering why they were refused, or nil once stored.
    let save: (WorkerSettings) async -> String?
    var clock: any CroisquesseinClock = SystemClock()
    @State private var draft = WorkerPolicyDraft()
    @State private var provider: Provider = .codex
    @State private var mechanical = true
    private var account: Binding<WorkerSettings.Account> {
        Binding(get: { draft.current(settings)[provider] }, set: { value in
            var next = draft.current(settings)
            next[provider] = value
            draft.update(next, saved: settings)
        })
    }
    var body: some View {
        let policy = account.policy
        let current = draft.current(settings)
        Section {
            WorkerComparison(saved: settings, current: current)
            WorkerReview(changes: draft.changes(settings), issues: draft.issues(settings), refusal: draft.refusal,
                         saving: draft.saving, cancel: { draft.cancel() }, save: {
                Task { await draft.save(settings, store: save) }
            })
            Picker(label("account"), selection: $provider) {
                ForEach(Provider.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            TextField(label("default"), text: policy.capable)
            TextField(label("effort"), text: policy.effort)
            TextField(label("fast"), text: policy.fast)
            TextField(label("fastEffort"), text: policy.fastEffort)
            TextField(label("exclude"), text: list(policy.excluded))
            Toggle(label("promotion"), isOn: Binding(get: { policy.wrappedValue.allowance != nil }, set: { enabled in
                let now = clock.now
                policy.wrappedValue.allowance = enabled
                    ? .init(model: policy.wrappedValue.capable, start: now, end: now + 86400, factor: 2) : nil
            }))
            if let allowance = Binding(policy.allowance) {
                TextField(label("model"), text: allowance.model)
                TextField(label("factor"), value: allowance.factor, format: .number)
                DatePicker(label("start"), selection: allowance.start)
                DatePicker(label("end"), selection: allowance.end)
            }
            DisclosureGroup(label("estimates")) {
                let names = [policy.wrappedValue.capable, policy.wrappedValue.fast]
                ForEach(Set(names).sorted().filter { !$0.isEmpty }, id: \.self) { name in
                    let estimate = Binding<WorkerPolicy.Capability>(
                        get: { account.wrappedValue.preview[name] ?? .init(efforts: [], units: 0) },
                        set: { account.wrappedValue.preview[name] = $0 })
                    TextField(name + " · " + label("units"), value: estimate.units, format: .number)
                    TextField(name + " · " + label("supported"), text: list(estimate.efforts))
                }
            }
            Toggle(label("mechanical"), isOn: $mechanical)
            TimelineView(.periodic(from: clock.now, by: 1)) { _ in
                WorkerPreview(account: account.wrappedValue, mechanical: mechanical, now: clock.now)
            }
            DisclosureGroup(WorkerOverrides.text("setup.workers.stored")) {
                WorkerStoredValues(settings: current)
            }
        } header: {
            Text(label("title"))
        } footer: {
            Text(label("footer"))
        }
    }
    private func list(_ values: Binding<[String]>) -> Binding<String> {
        Binding(get: { values.wrappedValue.joined(separator: ",") }, set: {
            values.wrappedValue = $0.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        })
    }
    enum Example { case configured, missing, warning, excluded }
    static func capture(_ example: Example) -> some View {
        var account = WorkerSettings.Account()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        account.policy.capable = "Atlas"
        account.policy.fast = "Swiftlet"
        account.policy.effort = "high"
        account.policy.fastEffort = "low"
        account.policy.allowance = .init(model: "Atlas", start: now - 3600, end: now + 3600, factor: 3)
        if example != .missing {
            account.preview = ["Atlas": .init(efforts: ["high"], units: 12),
                               "Swiftlet": .init(efforts: ["low"], units: 6)]
        }
        if example == .warning {
            account.policy.allowance?.end = now - 7200
            account.preview["Swiftlet"]?.efforts = []
        }
        if example == .excluded { account.policy.excluded = ["Atlas"] }
        return VStack(alignment: .leading, spacing: 16) {
            Text(label("title")).font(.title2.bold())
            LabeledContent(label("account"), value: Provider.codex.displayName)
            LabeledContent(label("default"), value: account.policy.capable)
            LabeledContent(label("fast"), value: account.policy.fast)
            LabeledContent(label("promotion"), value: "Atlas ×3")
            if example == .excluded { LabeledContent(label("exclude"), value: "Atlas") }
            Divider()
            Text(label("mechanical")).font(.headline)
            WorkerPreview(account: account, mechanical: true, now: now)
            Text(label("footer")).font(.callout).foregroundStyle(Palette.textSecondary)
        }
        .padding(24)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ground)
    }
    /// S-176's capture: the comparison and review after Codex's fast model is changed to
    /// `capturedFast` in a draft over `snapshot`'s stored settings, as the `polish-176` entry draws it.
    static let capturedFast = "Sparrow"
    static func compareCapture(_ snapshot: CroisquesseinSnapshot) -> some View {
        let saved = snapshot.config.setup?.execution.worker ?? WorkerSettings()
        var edited = saved
        edited[.codex].policy.fast = capturedFast
        let draft = WorkerPolicyDraft()
        draft.update(edited, saved: saved)
        let content = VStack(alignment: .leading, spacing: 16) {
            Text(label("title")).typeStyle(.title)
            WorkerComparison(saved: saved, current: edited)
            WorkerReview(changes: draft.changes(saved), issues: draft.issues(saved), refusal: nil, saving: false,
                         cancel: {}, save: {})
            Text(label("footer")).typeStyle(.body).foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(maxWidth: 760, alignment: .leading)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .padding(24)
        // Taller than a short capture: keep the top and let the foot go, as Configuration does.
        return Color.clear
            .overlay(alignment: .top) { content.fixedSize(horizontal: false, vertical: true) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .background(Palette.ground)
    }
}
enum WorkerStrings {
    static func text(_ key: String, bundle: Bundle = .module) -> String {
        bundle.localizedString(forKey: key, value: nil, table: "WorkerPolicy")
    }
    static func count(_ units: Double, bundle: Bundle = .module, locale: Locale = .current) -> String {
        String(format: text("count", bundle: bundle), locale: locale, units.formatted(.number.locale(locale)))
    }
}
private func label(_ key: String) -> String { WorkerStrings.text(key) }
// MARK: S-176 · Comparing overrides
/// One effective setting as a launch would take it, and where it comes from.
struct WorkerEffective: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// Typed in this setting.
        case set
        /// Taken from the default model or effort, because the fast model is not its own.
        case inherited
        /// Left to the CLI, which picks its own effort.
        case cli
        /// Nothing is set, and nothing supplies it.
        case missing
    }
    let value: String
    let source: Source
}
/// One field of one provider in the comparison and the review.
enum WorkerField: String, CaseIterable, Sendable {
    case model, effort, fastModel, fastEffort, exclude, promotion, estimates
    /// The four a launch resolves, in the comparison's order.
    static let effective: [WorkerField] = [.model, .effort, .fastModel, .fastEffort]
    /// Its name in the editor's own table.
    var labelKey: String {
        switch self {
        case .model: "default"
        case .effort: "effort"
        case .fastModel: "fast"
        case .fastEffort: "fastEffort"
        case .exclude: "exclude"
        case .promotion: "promotion"
        case .estimates: "estimates"
        }
    }
}
/// One field the draft changes: what it was, what it becomes.
struct WorkerChange: Equatable, Identifiable, Sendable {
    let provider: Provider
    let field: WorkerField
    let old: WorkerEffective
    let new: WorkerEffective
    var id: String { "\(provider.rawValue).\(field.rawValue)" }
}
/// Why a draft cannot be saved yet.
enum WorkerIssue: Equatable, Sendable {
    /// The provider's default model is empty, so nothing could run.
    case noDefault(Provider)
}
/// S-176: how the stored model and effort settings resolve, following `WorkerPolicy.resolve`'s
/// precedence: the fast model counts only when it is set and differs from the default model;
/// otherwise fast work takes the default model and the default effort. An empty effort is the CLI's.
enum WorkerOverrides {
    static let table = "PolishSetup"
    static let keys = [
        "setup.workers.compare", "setup.workers.compare.detail", "setup.workers.tier.default", "setup.workers.tier.fast",
        "setup.workers.column.model", "setup.workers.column.effort", "setup.workers.source.set",
        "setup.workers.source.inherited", "setup.workers.source.cli", "setup.workers.automatic", "setup.workers.notSet",
        "setup.workers.edited", "setup.workers.review", "setup.workers.changes", "setup.workers.change.spoken",
        "setup.workers.cell.spoken", "setup.workers.cancel", "setup.workers.save", "setup.workers.saving",
        "setup.workers.refused", "setup.workers.noDefault", "setup.workers.stored", "setup.workers.revision",
        "setup.workers.inherits",
    ]
    static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }
    static func effective(_ account: WorkerSettings.Account, _ field: WorkerField) -> WorkerEffective {
        let policy = account.policy
        let trimmed = { (value: String) in value.trimmingCharacters(in: .whitespacesAndNewlines) }
        let ownFast = !trimmed(policy.fast).isEmpty && policy.fast != policy.capable
        let effort = WorkerEffective(value: policy.effort, source: trimmed(policy.effort).isEmpty ? .cli : .set)
        switch field {
        case .model:
            return WorkerEffective(value: policy.capable, source: trimmed(policy.capable).isEmpty ? .missing : .set)
        case .effort:
            return effort
        case .fastModel:
            // A fast model equal to the default is still typed here, though it saves nothing.
            if !trimmed(policy.fast).isEmpty { return WorkerEffective(value: policy.fast, source: .set) }
            let model = effective(account, .model)
            return WorkerEffective(value: model.value, source: model.source == .missing ? .missing : .inherited)
        case .fastEffort:
            guard ownFast else { return WorkerEffective(value: effort.value, source: .inherited) }
            return WorkerEffective(value: policy.fastEffort, source: trimmed(policy.fastEffort).isEmpty ? .cli : .set)
        case .exclude:
            let names = policy.excluded.filter { !trimmed($0).isEmpty }
            return WorkerEffective(value: names.joined(separator: ", "), source: names.isEmpty ? .missing : .set)
        case .promotion:
            guard let allowance = policy.allowance else { return WorkerEffective(value: "", source: .missing) }
            let window = allowance.start.formatted(date: .abbreviated, time: .shortened) + " – "
                + allowance.end.formatted(date: .abbreviated, time: .shortened)
            return WorkerEffective(value: "\(allowance.model) ×\(allowance.factor.formatted()) · \(window)", source: .set)
        case .estimates:
            let estimates = account.preview.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.units.formatted())" }
            return WorkerEffective(value: estimates.joined(separator: ", "), source: estimates.isEmpty ? .missing : .set)
        }
    }
    /// Every field `current` changes from `saved`: a stored value that differs, or an effective
    /// value that moves because another field did. Provider by provider, in the comparison's order.
    static func changes(from saved: WorkerSettings, to current: WorkerSettings) -> [WorkerChange] {
        Provider.allCases.flatMap { provider -> [WorkerChange] in
            let old = saved[provider]
            let new = current[provider]
            return WorkerField.allCases.compactMap { field in
                let before = effective(old, field)
                let after = effective(new, field)
                let stored = switch field {
                case .model: old.policy.capable != new.policy.capable
                case .effort: old.policy.effort != new.policy.effort
                case .fastModel: old.policy.fast != new.policy.fast
                case .fastEffort: old.policy.fastEffort != new.policy.fastEffort
                case .exclude: old.policy.excluded != new.policy.excluded
                case .promotion: old.policy.allowance != new.policy.allowance
                case .estimates: old.preview != new.preview
                }
                guard stored || before.value != after.value else { return nil }
                return WorkerChange(provider: provider, field: field, old: before, new: after)
            }
        }
    }
    /// What keeps `current` from being saved: only a provider the draft changes is checked.
    static func issues(from saved: WorkerSettings, to current: WorkerSettings) -> [WorkerIssue] {
        Provider.allCases.compactMap { provider in
            guard saved[provider] != current[provider],
                  effective(current[provider], .model).source == .missing else { return nil }
            return .noDefault(provider)
        }
    }
    /// `current`, ready to store: each changed provider's policy takes the next revision.
    static func stored(_ current: WorkerSettings, over saved: WorkerSettings) -> WorkerSettings {
        var next = current
        for provider in Provider.allCases where current[provider].policy != saved[provider].policy {
            next[provider].policy.revision = saved[provider].policy.revision + 1
        }
        return next
    }
    // MARK: Words
    static func display(_ value: WorkerEffective, _ field: WorkerField, bundle: Bundle? = nil) -> String {
        if !value.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return value.value }
        switch value.source {
        case .cli, .inherited: return text("setup.workers.automatic", bundle: bundle)
        case .missing: return field == .promotion
            ? WorkspaceStrings.text("workspace.config.off", bundle: bundle) : text("setup.workers.notSet", bundle: bundle)
        case .set: return text("setup.workers.edited", bundle: bundle)
        }
    }
    /// "Set here", "Inherited from default", "Inherited from CLI", or nothing for a missing value.
    static func source(_ value: WorkerEffective, bundle: Bundle? = nil) -> String? {
        switch value.source {
        case .set: text("setup.workers.source.set", bundle: bundle)
        case .inherited: text("setup.workers.source.inherited", bundle: bundle)
        case .cli: text("setup.workers.source.cli", bundle: bundle)
        case .missing: nil
        }
    }
    /// "Codex · Fast model".
    static func name(_ provider: Provider, _ field: WorkerField, bundle: Bundle? = nil) -> String {
        "\(provider.displayName) · \(WorkerStrings.text(field.labelKey, bundle: bundle ?? .module))"
    }
    /// "No unsaved changes", "1 unsaved change", "3 unsaved changes".
    static func count(_ changes: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("setup.workers.changes", bundle: bundle), locale: locale, changes)
    }
    /// "Codex, Fast model: Swiftlet becomes Sparrow, set here".
    static func spoken(_ change: WorkerChange, bundle: Bundle? = nil) -> String {
        let new = [display(change.new, change.field, bundle: bundle), source(change.new, bundle: bundle)]
            .compactMap { $0 }.joined(separator: ", ")
        return String(format: text("setup.workers.change.spoken", bundle: bundle), change.provider.displayName,
                      WorkerStrings.text(change.field.labelKey, bundle: bundle ?? .module),
                      display(change.old, change.field, bundle: bundle), new)
    }
    /// "Codex, Default, Model: Atlas, set here".
    static func spoken(_ provider: Provider, tier: String, column: String, value: String, source: String?,
                       edited: Bool, bundle: Bundle? = nil) -> String {
        let said = [value, source, edited ? text("setup.workers.edited", bundle: bundle) : nil]
            .compactMap { $0 }.joined(separator: ", ")
        return String(format: text("setup.workers.cell.spoken", bundle: bundle), provider.displayName, tier, column, said)
    }
    static func message(_ issue: WorkerIssue, bundle: Bundle? = nil) -> String {
        switch issue {
        case .noDefault(let provider): String(format: text("setup.workers.noDefault", bundle: bundle), provider.displayName)
        }
    }
    static func refused(_ reason: String, bundle: Bundle? = nil) -> String {
        String(format: text("setup.workers.refused", bundle: bundle), reason)
    }
    static func revision(_ revision: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("setup.workers.revision", bundle: bundle), locale: locale, revision)
    }
}
/// S-176: the editor's unsaved settings. Empty while they match what is stored.
@MainActor @Observable final class WorkerPolicyDraft {
    private(set) var edited: WorkerSettings?
    /// Why the last save was refused; cleared by the next edit, Cancel or save.
    private(set) var refusal: String?
    private(set) var saving = false
    func current(_ saved: WorkerSettings) -> WorkerSettings { edited ?? saved }
    func update(_ value: WorkerSettings, saved: WorkerSettings) {
        edited = value == saved ? nil : value
        refusal = nil
    }
    func changes(_ saved: WorkerSettings) -> [WorkerChange] {
        edited.map { WorkerOverrides.changes(from: saved, to: $0) } ?? []
    }
    func issues(_ saved: WorkerSettings) -> [WorkerIssue] {
        edited.map { WorkerOverrides.issues(from: saved, to: $0) } ?? []
    }
    /// Discards the draft. Nothing is written.
    func cancel() {
        edited = nil
        refusal = nil
    }
    /// Stores the draft once, unless it has an issue or a save is under way. A refusal keeps the
    /// draft as typed; a stored draft is dropped, so the comparison reads the stored settings.
    @discardableResult
    func save(_ saved: WorkerSettings, store: (WorkerSettings) async -> String?) async -> Bool {
        guard let edited, !saving, issues(saved).isEmpty else { return false }
        saving = true
        refusal = nil
        let refused = await store(WorkerOverrides.stored(edited, over: saved))
        saving = false
        guard self.edited == edited else { return false }
        if let refused {
            refusal = refused
            return false
        }
        self.edited = nil
        return true
    }
}
/// S-176: each provider's default and fast settings side by side, as a launch would take them.
struct WorkerComparison: View {
    let saved: WorkerSettings
    let current: WorkerSettings
    /// The localisation drawn; the module's own by default.
    var bundle: Bundle?
    var body: some View {
        let edited = Set(WorkerOverrides.changes(from: saved, to: current).map(\.id))
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(WorkerOverrides.text("setup.workers.compare", bundle: bundle)).typeStyle(.body).fontWeight(.semibold)
                Text(WorkerOverrides.text("setup.workers.compare.detail", bundle: bundle))
                    .typeStyle(.body).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    heading("setup.workers.column.model")
                    heading("setup.workers.column.effort")
                }
                ForEach(Provider.allCases, id: \.self) { provider in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text(verbatim: provider.displayName).typeStyle(.body).fontWeight(.semibold)
                            .gridCellColumns(3)
                            .accessibilityAddTraits(.isHeader)
                    }
                    row(provider, tier: "setup.workers.tier.default", .model, .effort, edited: edited)
                    row(provider, tier: "setup.workers.tier.fast", .fastModel, .fastEffort, edited: edited)
                }
            }
            .probedFrame("workers.compare")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func heading(_ key: String) -> some View {
        Text(WorkerOverrides.text(key, bundle: bundle)).font(.caption.bold()).foregroundStyle(Palette.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }
    private func row(_ provider: Provider, tier: String, _ model: WorkerField, _ effort: WorkerField,
                     edited: Set<String>) -> some View {
        let account = current[provider]
        return GridRow {
            Text(WorkerOverrides.text(tier, bundle: bundle)).typeStyle(.body).foregroundStyle(Palette.textSecondary)
                .padding(.leading, 12)
            cell(provider, tier: tier, column: "setup.workers.column.model", model, account,
                 edited: edited.contains("\(provider.rawValue).\(model.rawValue)"))
            cell(provider, tier: tier, column: "setup.workers.column.effort", effort, account,
                 edited: edited.contains("\(provider.rawValue).\(effort.rawValue)"))
        }
    }
    private func cell(_ provider: Provider, tier: String, column: String, _ field: WorkerField,
                      _ account: WorkerSettings.Account, edited: Bool) -> some View {
        let value = WorkerOverrides.effective(account, field)
        let shown = WorkerOverrides.display(value, field, bundle: bundle)
        let source = WorkerOverrides.source(value, bundle: bundle)
        let own = value.source == .set
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: shown)
                .typeStyle(.body)
                .fontWeight(own ? .semibold : .regular)
                .italic(!own)
                .foregroundStyle(own ? Palette.textPrimary : Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let source {
                Text(verbatim: source).font(.caption).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // On its own line, so a long source and the tag never squeeze each other.
            if edited { WorkerEditedTag(bundle: bundle).fixedSize() }
        }
        .frame(minWidth: 120, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: WorkerOverrides.spoken(
            provider, tier: WorkerOverrides.text(tier, bundle: bundle), column: WorkerOverrides.text(column, bundle: bundle),
            value: shown, source: source, edited: edited, bundle: bundle)))
        .probedFrame("workers.cell.\(provider.rawValue).\(field.rawValue)")
    }
}
/// "Edited", with a pencil, so an unsaved field reads as one without colour.
private struct WorkerEditedTag: View {
    var bundle: Bundle?
    var body: some View {
        Label(WorkerOverrides.text("setup.workers.edited", bundle: bundle), systemImage: "pencil")
            .labelStyle(.titleAndIcon)
            .font(.caption.bold())
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Palette.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: 1))
    }
}
/// S-176: the draft's changes, old and new effective value side by side, with Cancel and Save.
/// Takes no room while nothing is unsaved.
struct WorkerReview: View {
    let changes: [WorkerChange]
    let issues: [WorkerIssue]
    let refusal: String?
    let saving: Bool
    /// The localisation drawn; the module's own by default.
    var bundle: Bundle?
    let cancel: () -> Void
    let save: () -> Void
    var body: some View {
        if !changes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(WorkerOverrides.text("setup.workers.review", bundle: bundle)).typeStyle(.body).fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    Text(WorkerOverrides.count(changes.count, bundle: bundle)).typeStyle(.body).foregroundStyle(Palette.textSecondary)
                }
                Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 6) {
                    ForEach(changes) { change in
                        GridRow {
                            Text(verbatim: WorkerOverrides.name(change.provider, change.field, bundle: bundle))
                                .typeStyle(.body)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: WorkerOverrides.display(change.old, change.field, bundle: bundle))
                                .typeStyle(.body).foregroundStyle(Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "arrow.right").foregroundStyle(Palette.textSecondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: WorkerOverrides.display(change.new, change.field, bundle: bundle))
                                    .typeStyle(.body).fontWeight(.semibold)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let source = WorkerOverrides.source(change.new, bundle: bundle) {
                                    Text(verbatim: source).font(.caption).foregroundStyle(Palette.textSecondary)
                                }
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: WorkerOverrides.spoken(change, bundle: bundle)))
                    }
                }
                ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                    ConfigRefusalLine(text: WorkerOverrides.message(issue, bundle: bundle))
                }
                if let refusal { ConfigRefusalLine(text: WorkerOverrides.refused(refusal, bundle: bundle)) }
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    if saving {
                        Text(WorkerOverrides.text("setup.workers.saving", bundle: bundle)).typeStyle(.body)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    Button(action: cancel) { Text(WorkerOverrides.text("setup.workers.cancel", bundle: bundle)) }
                        .buttonStyle(WorkerCancelButtonStyle())
                        .disabled(saving)
                        .accessibilityIdentifier("workers.cancel")
                    Button(action: save) { Text(WorkerOverrides.text("setup.workers.save", bundle: bundle)) }
                        .buttonStyle(WorkerSaveButtonStyle())
                        .disabled(saving || !issues.isEmpty)
                        .accessibilityIdentifier("workers.save")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .probedFrame("workers.review")
        }
    }
}
/// Save: the accent's own capsule, so it reads as the review's main action beside Cancel.
private struct WorkerSaveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.accentColor, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}
/// Cancel: the surface's own capsule with a rule, so it stays legible on the review's raised ground.
private struct WorkerCancelButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Palette.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.textSecondary.opacity(0.5), lineWidth: 1))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}
/// The stored policy's revisions, behind the section's disclosure.
private struct WorkerStoredValues: View {
    let settings: WorkerSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Provider.allCases, id: \.self) { provider in
                LabeledContent(provider.displayName, value: WorkerOverrides.revision(settings[provider].policy.revision))
                    .typeStyle(.detail)
            }
        }
    }
}
private struct WorkerPreview: View {
    let account: WorkerSettings.Account
    let mechanical: Bool
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("now", at: now)
            if let allowance = account.policy.allowance {
                if allowance.start < allowance.end && allowance.factor > 1 {
                    row("before", at: max(allowance.start, allowance.end - 1))
                    row("after", at: allowance.end)
                } else {
                    Text(label("invalid"))
                }
            }
        }
    }
    private func row(_ key: String, at date: Date) -> some View {
        let request = WorkerPolicy.Request(tier: mechanical ? .fast : .default,
                                           boundedMechanical: mechanical, capabilities: account.preview)
        let choice = account.policy.resolve(request, at: date)
        return HStack(spacing: 12) {
            Capsule().fill(choice.factor > 1 ? Palette.tier1 : Palette.tier2).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(label(key)).font(.caption.bold()).foregroundStyle(Palette.textSecondary)
                if let model = choice.model, let units = choice.units {
                    HStack {
                        Text(model).bold()
                        Text(choice.effort ?? label("automatic"))
                        Spacer()
                        Text(WorkerStrings.count(units)).monospacedDigit()
                        if choice.factor > 1 { Text("×" + choice.factor.formatted()).bold() }
                    }
                }
                Text(label(choice.reason.rawValue)).font(.callout)
                if choice.effortFallback { Text(label("fallback")).font(.callout) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
    }
}
