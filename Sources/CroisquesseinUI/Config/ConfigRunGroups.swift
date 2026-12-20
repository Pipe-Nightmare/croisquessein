import CroisquesseinKit
import Foundation
import SwiftUI

/// S-155: Configuration's three groups for how work runs and lands. Each owns the Settings sections
/// WORKSPACE.md registers to it, in that order; Settings no longer mounts any of them, so each has
/// one editable owner.
public enum ConfigGroup: String, CaseIterable, Identifiable, Sendable {
    case execution
    case landing
    case integrations

    public var id: String { rawValue }

    /// The sections this group edits.
    public var sections: [ConfigRunSection] { ConfigRunSection.allCases.filter { $0.group == self } }

    /// The navigation item, and scroll anchor, that opens Configuration at this group.
    public var anchor: String { "config.group.\(rawValue)" }

    /// The group `item` names, or nil.
    public init?(anchor item: String?) {
        guard let group = Self.allCases.first(where: { $0.anchor == item }) else { return nil }
        self = group
    }

    var titleKey: String { "workspace.config.\(rawValue)" }
    var detailKey: String { "workspace.config.\(rawValue).detail" }

    /// The part of Configuration that draws only this group.
    var part: ConfigPart {
        switch self {
        case .execution: .execution
        case .landing: .landing
        case .integrations: .integrations
        }
    }
}

/// S-155: one Settings section Configuration mounts, by the name WORKSPACE.md registers it under.
public enum ConfigRunSection: String, CaseIterable, Identifiable, Sendable {
    case run, runWorker, workerPolicy, environment, runCapture, runResume, runaway
    case pullRequest, runOutcome, mergeQueue, held
    case remoteCI, improvement

    public var id: String { rawValue }

    /// The section's type name in source.
    public var typeName: String {
        switch self {
        case .run: "RunSettingsSection"
        case .runWorker: "RunWorkerSettingsSection"
        case .workerPolicy: "WorkerPolicySection"
        case .environment: "EnvironmentSettingsSection"
        case .runCapture: "RunCaptureSettingsSection"
        case .runResume: "RunResumeSettingsSection"
        case .runaway: "RunawaySettingsSection"
        case .pullRequest: "PullRequestSettingsSection"
        case .runOutcome: "RunOutcomeSettingsSection"
        case .mergeQueue: "MergeQueueSettingsSection"
        case .held: "HeldSettingsSection"
        case .remoteCI: "RemoteCISettingsSection"
        case .improvement: "ImprovementSettingsSection"
        }
    }

    public var group: ConfigGroup {
        switch self {
        case .run, .runWorker, .workerPolicy, .environment, .runCapture, .runResume, .runaway: .execution
        case .pullRequest, .runOutcome, .mergeQueue, .held: .landing
        case .remoteCI, .improvement: .integrations
        }
    }

    /// The scroll anchor of the section's fields.
    var anchor: String { "config.run.\(rawValue)" }
}

/// S-155: the stored settings Configuration's Execution, Landing and Integrations groups edit, and
/// the setters that store them. Each setter takes the value at once and keeps the validation it had
/// in Settings: runaway thresholds out of range are kept as typed with their reasons and not sent,
/// and a merge queue row is checked before it is sent, the service's refusal kept beside it. The
/// pull request and outcome editors bind the same `outcomeSettings`, so a save from either keeps the
/// other's fields.
@MainActor public protocol RunSettingsEditor: AnyObject, Sendable {
    var stopSettings: StopSettings { get }
    var workerPoolSettings: WorkerPoolSettings { get }
    var workerSettings: WorkerSettings { get }
    var environmentSettings: EnvironmentSettings { get }
    var captureSettings: CaptureSettings { get }
    var resumeSettings: ResumeSettings { get }
    var runawaySettings: RunawaySettings { get }
    var runawayRefusals: [RunawaySettingsRefusal] { get }
    var outcomeSettings: OutcomeSettings { get }
    var mergeQueues: MergeQueueState { get }
    var mergeQueueRefusal: String? { get }
    var heldSettings: HeldSettings { get }
    var remoteCISettings: RemoteCISettings { get }
    var improvementSettings: ImprovementSettings { get }
    /// The projects whose remote build runner kind can be set.
    var checkouts: [Checkout] { get }

    func setStopSettings(_ settings: StopSettings) -> Task<Void, Never>
    func setWorkerPoolSettings(_ settings: WorkerPoolSettings) -> Task<Void, Never>
    func setWorkerSettings(_ settings: WorkerSettings) -> Task<Void, Never>
    func setEnvironmentSettings(_ settings: EnvironmentSettings) -> Task<Void, Never>
    func setCaptureSettings(_ settings: CaptureSettings) -> Task<Void, Never>
    func setResumeSettings(_ settings: ResumeSettings) -> Task<Void, Never>
    func setRunawaySettings(_ settings: RunawaySettings) -> Task<Void, Never>
    func setOutcomeSettings(_ settings: OutcomeSettings) -> Task<Void, Never>
    func setMergeQueueSettings(_ settings: MergeQueueSettings) -> Task<Void, Never>
    func setHeldSettings(_ settings: HeldSettings) -> Task<Void, Never>
    func setRemoteCISettings(_ settings: RemoteCISettings) -> Task<Void, Never>
    func setImprovementSettings(_ settings: ImprovementSettings) -> Task<Void, Never>
    /// S-176: why the last model and effort save was refused, or nil once stored.
    var workerSettingsRefusal: String? { get }
}
extension RunSettingsEditor {
    /// The menu model reports a failed write as the service being unavailable, never as a refusal.
    public var workerSettingsRefusal: String? { nil }
}

private struct RunSettingsEditorKey: EnvironmentKey {
    static let defaultValue: (any RunSettingsEditor)? = nil
}

extension EnvironmentValues {
    /// S-155: what Configuration's Execution, Landing and Integrations editors read and store. Nil
    /// (the default, and in a capture) until the app passes its settings; the groups then show the
    /// snapshot's stored values and cannot be changed.
    public var runSettingsEditor: (any RunSettingsEditor)? {
        get { self[RunSettingsEditorKey.self] }
        set { self[RunSettingsEditorKey.self] = newValue }
    }
}

/// S-155: one group's editors in the window: the Settings sections themselves, bound to the app's
/// stored settings, each in a form that sizes to its rows so the page scrolls as one, with a rule
/// between sections so one section's footer never reads as the next one's heading.
///
/// S-175: a search collapses the sections it does not find, keeping their state, and the section a
/// link opened wears the accent ring.
struct RunGroupForm: View {
    let group: ConfigGroup
    let editor: any RunSettingsEditor
    var hidden: Set<ConfigRunSection> = []
    var target: ConfigRunSection?

    var body: some View {
        let first = group.sections.first { !hidden.contains($0) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(group.sections) { section in
                VStack(alignment: .leading, spacing: 14) {
                    if section != first { Divider() }
                    Form {
                        RunSectionEditor(section: section, editor: editor)
                    }
                    .formStyle(.columns)
                    // B-45: a columns form asks for its unwrapped width, so long footers made the
                    // whole page wider than the window and cut both edges off. Take the page's.
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .padding(target == section ? 10 : 0)
                    .overlay {
                        if target == section {
                            RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous)
                                .strokeBorder(Color.accentColor, lineWidth: ConfigLayout.ringWidth)
                        }
                    }
                }
                .collapsed(hidden.contains(section), gap: section == first ? 0 : 14)
                .probedFrame(section.anchor)
                .id(section.anchor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        // S-191: where each group and section lands in the window, for the minimum-width check.
        .probedFrame(group.anchor)
        .accessibilityIdentifier(group.anchor)
    }
}

/// S-155: one Settings section, bound to `editor` as `SettingsView` bound it before.
struct RunSectionEditor: View {
    let section: ConfigRunSection
    let editor: any RunSettingsEditor

    var body: some View {
        switch section {
        case .run: RunSettingsSection(settings: binding(\.stopSettings) { editor.setStopSettings($0) })
        case .runWorker:
            RunWorkerSettingsSection(settings: binding(\.workerPoolSettings) { editor.setWorkerPoolSettings($0) })
        case .workerPolicy:
            // S-176: a draft, stored once on Save.
            WorkerPolicySection(settings: editor.workerSettings, save: Self.storeWorkers(editor))
        case .environment:
            EnvironmentSettingsSection(settings: binding(\.environmentSettings) { editor.setEnvironmentSettings($0) })
        case .runCapture:
            RunCaptureSettingsSection(settings: binding(\.captureSettings) { editor.setCaptureSettings($0) })
        case .runResume: RunResumeSettingsSection(settings: binding(\.resumeSettings) { editor.setResumeSettings($0) })
        case .runaway:
            RunawaySettingsSection(
                settings: binding(\.runawaySettings) { editor.setRunawaySettings($0) }, refusals: editor.runawayRefusals)
        case .pullRequest:
            PullRequestSettingsSection(settings: binding(\.outcomeSettings) { editor.setOutcomeSettings($0) })
        case .runOutcome:
            RunOutcomeSettingsSection(settings: binding(\.outcomeSettings) { editor.setOutcomeSettings($0) })
        case .mergeQueue:
            MergeQueueSettingsSection(state: editor.mergeQueues) { settings in
                await editor.setMergeQueueSettings(settings).value
                return editor.mergeQueueRefusal
            }
        case .held: HeldSettingsSection(settings: binding(\.heldSettings) { editor.setHeldSettings($0) })
        case .remoteCI:
            RemoteCISettingsSection(
                settings: binding(\.remoteCISettings) { editor.setRemoteCISettings($0) },
                repositories: editor.checkouts.map(\.repository))
        case .improvement:
            ImprovementSettingsSection(settings: binding(\.improvementSettings) { editor.setImprovementSettings($0) })
        }
    }

    /// S-176: stores reviewed model and effort settings through `editor` in one write, answering
    /// its refusal, or nil once they are stored.
    static func storeWorkers(_ editor: any RunSettingsEditor) -> (WorkerSettings) async -> String? {
        { settings in
            await editor.setWorkerSettings(settings).value
            return editor.workerSettingsRefusal
        }
    }
    /// A binding that reads `editor`'s value and hands every edit to `set`.
    private func binding<Value>(
        _ keyPath: KeyPath<any RunSettingsEditor, Value>, set: @escaping (Value) -> Task<Void, Never>
    ) -> Binding<Value> {
        Binding(get: { editor[keyPath: keyPath] }, set: { _ = set($0) })
    }
}

// MARK: The stored values, as a capture and a window without settings draw them

extension ConfigSetupModel {
    /// S-155: `group`'s stored values, one titled block per section, each labelled as its Settings
    /// section labels it. A capture draws these; so does a window that cannot change them.
    public func runGroups(_ group: ConfigGroup, bundle: Bundle? = nil, locale: Locale = .current) -> [ConfigFieldGroup] {
        group.sections.map { section in
            ConfigFieldGroup(id: section.anchor, title: Self.title(section, bundle: bundle),
                             fields: fields(section, bundle: bundle, locale: locale))
        }
    }

    /// The line under `group`: how many variables or merge queues it holds, or nothing.
    public func runFooter(_ group: ConfigGroup, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        switch group {
        case .execution: WorkspaceStrings.variables(variableCount, bundle: bundle, locale: locale)
        case .landing: WorkspaceStrings.mergeQueues(setup.landing.mergeQueues.settings.rows.count, bundle: bundle, locale: locale)
        case .integrations: ""
        }
    }

    /// The distinct variable names passed to either tool beyond its defaults.
    public var variableCount: Int {
        let environment = setup.execution.environment
        return Set(EnvironmentPolicy.variableNames(in: environment.claudeCodeVariables)
            + EnvironmentPolicy.variableNames(in: environment.codexVariables)).count
    }

    static func title(_ section: ConfigRunSection, bundle: Bundle?) -> String {
        let run = { (key: String) in RunSettingsSection.Strings.string(key, bundle: bundle) }
        return switch section {
        case .run: run(RunSettingsSection.Strings.titleKey)
        case .runWorker: run("runSettings.workers.title")
        case .workerPolicy: WorkerStrings.text("title", bundle: bundle ?? .module)
        case .environment: EnvironmentSettingsSection.Strings.string(EnvironmentSettingsSection.Strings.titleKey, bundle: bundle)
        case .runCapture: run(RunCaptureSettingsSection.Strings.titleKey)
        case .runResume: run(RunResumeSettingsSection.Strings.titleKey)
        case .runaway: RunawaySettingsSection.Strings.string(RunawaySettingsSection.Strings.titleKey, bundle: bundle)
        case .pullRequest: PullRequestSettingsSection.Strings.string(PullRequestSettingsSection.Strings.title, bundle: bundle)
        case .runOutcome: run(RunOutcomeSettingsSection.Strings.titleKey)
        case .mergeQueue: MergeQueueSettingsSection.Strings.string("title", bundle: bundle)
        case .held: HeldSettingsSection.Strings.string(HeldSettingsSection.Strings.titleKey, bundle: bundle)
        case .remoteCI: RemoteCISettingsSection.Strings.string(RemoteCISettingsSection.Strings.titleKey, bundle: bundle)
        case .improvement: ImprovementSettingsSection.Strings.string(ImprovementSettingsSection.Strings.titleKey, bundle: bundle)
        }
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private func fields(_ section: ConfigRunSection, bundle: Bundle?, locale: Locale) -> [ConfigField] {
        let execution = setup.execution
        let landing = setup.landing
        let integrations = setup.integrations
        let number = { (value: Double) in value.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) }
        let count = { (value: Int) in value.formatted(.number.locale(locale)) }
        let id = { (name: String) in "\(section.rawValue).\(name)" }
        switch section {
        case .run:
            typealias S = RunSettingsSection.Strings
            return [
                ConfigField(id: id("grace"), label: S.string(S.graceKey, bundle: bundle), value: number(execution.stop.gracePeriod)),
                ConfigField(id: id("verificationStop"), label: S.string(S.verificationKey, bundle: bundle),
                            value: execution.stop.verificationStopCommand, prompt: S.string(S.verificationPromptKey, bundle: bundle)),
            ]
        case .runWorker:
            return [ConfigField(
                id: id("third"), label: RunSettingsSection.Strings.string("runSettings.workers.third", bundle: bundle),
                value: WorkspaceStrings.text(execution.workerPool.allowThirdWorker ? "workspace.config.on" : "workspace.config.off",
                                             bundle: bundle))]
        case .workerPolicy:
            let label = { (key: String) in WorkerStrings.text(key, bundle: bundle ?? .module) }
            return Provider.allCases.flatMap { provider -> [ConfigField] in
                let policy = execution.worker[provider].policy
                let name = { (key: String) in "\(provider.displayName) · \(label(key))" }
                let pid = { (key: String) in id("\(provider.rawValue).\(key)") }
                let allowance = policy.allowance.map { "\($0.model) ×\(number($0.factor))" }
                // S-176: an empty fast field names what it inherits, drawn as a prompt is.
                let account = execution.worker[provider]
                let inherited = { (field: WorkerField) -> String in
                    let value = WorkerOverrides.effective(account, field)
                    guard value.source == .inherited, !value.value.isEmpty else { return label("automatic") }
                    return String(format: WorkerOverrides.text("setup.workers.inherits", bundle: bundle), value.value)
                }
                let fastEffort = WorkerOverrides.effective(account, .fastEffort).source == .inherited ? "" : policy.fastEffort
                return [
                    ConfigField(id: pid("default"), label: name("default"), value: policy.capable),
                    ConfigField(id: pid("effort"), label: name("effort"), value: policy.effort, prompt: label("automatic")),
                    ConfigField(id: pid("fast"), label: name("fast"), value: policy.fast, prompt: inherited(.fastModel)),
                    ConfigField(id: pid("fastEffort"), label: name("fastEffort"), value: fastEffort,
                                prompt: inherited(.fastEffort)),
                    ConfigField(id: pid("exclude"), label: name("exclude"), value: policy.excluded.joined(separator: ", ")),
                    ConfigField(id: pid("promotion"), label: name("promotion"),
                                value: allowance ?? WorkspaceStrings.text("workspace.config.off", bundle: bundle)),
                ]
            }
        case .environment:
            typealias S = EnvironmentSettingsSection.Strings
            let environment = execution.environment
            let variables = S.string(S.variablesPromptKey, bundle: bundle)
            let paths = S.string(S.pathsPromptKey, bundle: bundle)
            return [
                ConfigField(id: id("claudeCode.variables"), label: S.string(S.claudeVariablesKey, bundle: bundle),
                            value: environment.claudeCodeVariables, prompt: variables),
                ConfigField(id: id("claudeCode.paths"), label: S.string(S.claudePathsKey, bundle: bundle),
                            value: environment.claudeCodePaths, prompt: paths),
                ConfigField(id: id("codex.variables"), label: S.string(S.codexVariablesKey, bundle: bundle),
                            value: environment.codexVariables, prompt: variables),
                ConfigField(id: id("codex.paths"), label: S.string(S.codexPathsKey, bundle: bundle),
                            value: environment.codexPaths, prompt: paths),
            ]
        case .runCapture:
            typealias S = RunCaptureSettingsSection.Strings
            let capture = execution.capture
            return [
                ConfigField(id: id("runsFolder"), label: S.string(S.runsFolderKey, bundle: bundle), value: capture.runsFolder,
                            prompt: S.string(S.runsFolderPromptKey, bundle: bundle)),
                ConfigField(id: id("tail"), label: S.string(S.tailKey, bundle: bundle), value: count(capture.tailLines)),
                ConfigField(id: id("testCommands"), label: S.string(S.testCommandsKey, bundle: bundle),
                            value: capture.testCommands, prompt: S.string(S.testCommandsPromptKey, bundle: bundle)),
            ]
        case .runResume:
            typealias S = RunResumeSettingsSection.Strings
            return [
                ConfigField(id: id("waitLimit"), label: S.string(S.waitLimitKey, bundle: bundle),
                            value: count(execution.resume.waitLimitMinutes)),
                ConfigField(id: id("handoffLimit"), label: S.string(S.handoffLimitKey, bundle: bundle),
                            value: count(execution.resume.handoffLimit)),
            ]
        case .runaway:
            typealias S = RunawaySettingsSection.Strings
            let runaway = execution.runaway
            return [
                ConfigField(id: id("leaseCommand"), label: S.string(S.leaseCommandKey, bundle: bundle),
                            value: runaway.leaseStatusCommand, prompt: S.string(S.notSetKey, bundle: bundle)),
                ConfigField(id: id("quietMinutes"), label: S.string(S.quietMinutesKey, bundle: bundle),
                            value: number(runaway.noProgressMinutes)),
                ConfigField(id: id("repeatLimit"), label: S.string(S.repeatLimitKey, bundle: bundle), value: count(runaway.repeatLimit)),
                ConfigField(id: id("burnMultiple"), label: S.string(S.burnMultipleKey, bundle: bundle),
                            value: number(runaway.burnMultiple), note: S.defaults(bundle: bundle, locale: locale)),
            ]
        case .pullRequest:
            typealias S = PullRequestSettingsSection.Strings
            let outcomes = landing.outcomes
            let placeholder = S.string(S.placeholder, bundle: bundle)
            return [
                ConfigField(id: id("command"), label: S.string(S.command, bundle: bundle),
                            value: outcomes.pullRequestStatusCommand, prompt: placeholder),
                ConfigField(id: id("updateCommand"), label: S.string(S.updateCommand, bundle: bundle),
                            value: outcomes.pullRequestUpdateCommand, prompt: placeholder),
                ConfigField(id: id("updateLimit"), label: S.string(S.updateLimit, bundle: bundle),
                            value: count(outcomes.pullRequestUpdateLimit)),
            ]
        case .runOutcome:
            typealias S = RunOutcomeSettingsSection.Strings
            return Outcome.allCases.map { outcome in
                ConfigField(id: id(outcome.rawValue), label: S.string(S.patternKey(outcome), bundle: bundle),
                            value: landing.outcomes[keyPath: OutcomeSettings.keyPath(outcome)],
                            prompt: OutcomeSettings.defaultPatterns(outcome))
            }
        case .mergeQueue:
            typealias S = MergeQueueSettingsSection.Strings
            return landing.mergeQueues.settings.rows.map { row in
                let issue = landing.mergeQueues.issues[row.repository]
                return ConfigField(
                    id: id(row.repository), label: row.repository, value: "\(row.key) · \(row.home)",
                    note: S.string(issue.map(S.issueKey) ?? "ready", bundle: bundle))
            }
        case .held:
            typealias S = HeldSettingsSection.Strings
            let held = landing.held
            return [
                ConfigField(id: id("instruction"), label: S.string(S.instructionKey, bundle: bundle), value: held.instruction,
                            prompt: S.string(S.instructionPromptKey, bundle: bundle)),
                ConfigField(id: id("patterns"), label: S.string(S.patternsKey, bundle: bundle), value: held.trackerPatterns,
                            prompt: HeldSettings.defaultTrackerPatterns),
                ConfigField(id: id("batchSize"), label: S.string(S.batchSizeKey, bundle: bundle), value: count(held.batchSize)),
                ConfigField(id: id("landingPrompt"), label: S.string(S.landingPromptKey, bundle: bundle),
                            value: held.landingPrompt, prompt: HeldSettings.defaultLandingPrompt),
            ]
        case .remoteCI:
            typealias S = RemoteCISettingsSection.Strings
            let remote = integrations.remoteCI
            let repositories = Set(setup.checkouts.map(\.repository)).union(remote.repositoryRunners.keys).sorted()
            return [
                ConfigField(id: id("command"), label: S.string(S.commandKey, bundle: bundle), value: remote.command,
                            prompt: S.string(S.notSetKey, bundle: bundle)),
                ConfigField(id: id("interval"), label: WorkspaceStrings.text("workspace.config.remote.interval", bundle: bundle),
                            value: count(remote.intervalMinutes)),
                ConfigField(id: id("threshold"), label: WorkspaceStrings.text("workspace.config.remote.threshold", bundle: bundle),
                            value: count(remote.threshold)),
            ] + repositories.map { repository in
                ConfigField(id: id("runner.\(repository)"), label: "\(repository) · \(S.string(S.runnerKindKey, bundle: bundle))",
                            value: remote.repositoryRunners[repository] ?? "", prompt: RemoteCISettings.defaultRunnerKind)
            }
        case .improvement:
            typealias S = ImprovementSettingsSection.Strings
            let improvements = integrations.improvements
            let notes = improvements.receiptNotes
            let text = { (key: String) in S.string(key, bundle: bundle) }
            return [
                ConfigField(id: id("filingCommand"), label: text(S.filingCommandKey), value: improvements.filingCommand,
                            prompt: RemoteCISettingsSection.Strings.string(RemoteCISettingsSection.Strings.notSetKey, bundle: bundle)),
                ConfigField(id: id("factor"), label: text(S.factorKey), value: ImprovementSettingsSection.factorText(improvements.flagFactor)),
                ConfigField(id: id("sightings"), label: text(S.sightingsKey), value: count(improvements.noteSightings)),
                ConfigField(id: id("windowDays"), label: text(S.windowKey), value: count(improvements.sightingWindowDays)),
                ConfigField(id: id("consecutiveItems"), label: text(S.consecutiveKey), value: count(improvements.consecutiveFlagItems)),
                ConfigField(id: id("turnsPerMilestone"), label: text(S.turnsPerMilestoneKey), value: count(improvements.turnsPerMilestone)),
                ConfigField(id: id("muteDays"), label: text(S.muteDaysKey), value: count(improvements.muteDays)),
                ConfigField(id: id("effectItems"), label: text(S.effectItemsKey), value: count(improvements.effectItems)),
                ConfigField(id: id("effectMargin"), label: text(S.effectMarginKey),
                            value: (Double(improvements.effectMarginPercent) / 100).formatted(.percent.locale(locale))),
                ConfigField(id: id("noteLimit"), label: text(S.limitKey), value: count(notes.limit)),
                ConfigField(id: id("heading"), label: text(S.headingKey), value: notes.heading),
                ConfigField(id: id("pushPatterns"), label: text(S.pushPatternsKey), value: improvements.refusedPush.patterns),
                ConfigField(id: id("instructionFiles"), label: text(S.instructionFilesKey),
                            value: improvements.refusedPush.instructionFiles),
            ]
        }
    }
}

// MARK: Strings (S-155)

extension WorkspaceStrings {
    /// S-155's keys in the `Workspace` table: the Execution, Landing and Integrations groups.
    public static let runGroupKeys = [
        "workspace.config.execution", "workspace.config.execution.detail", "workspace.config.execution.variables",
        "workspace.config.landing", "workspace.config.landing.detail", "workspace.config.landing.queues",
        "workspace.config.integrations", "workspace.config.integrations.detail", "workspace.config.on",
        "workspace.config.off", "workspace.config.remote.interval", "workspace.config.remote.threshold",
    ]

    /// "No variables passed beyond the defaults", "1 variable passed…", "3 variables passed…".
    public static func variables(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.config.execution.variables", bundle: bundle), locale: locale, count)
    }

    /// "No merge queues followed", "1 merge queue followed", "2 merge queues followed".
    public static func mergeQueues(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.config.landing.queues", bundle: bundle), locale: locale, count)
    }
}
