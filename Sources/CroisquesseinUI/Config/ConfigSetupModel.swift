import CroisquesseinKit
import Foundation

/// S-154: one change Configuration hands to the engine, as the service request that stores it.
public enum ConfigSetupChange: Equatable, Sendable {
    case searchPath(CLISearchPath)
    case source(ConfigSettings)
    case workSource(WorkSourceSettings)
    case worktrees(WorktreeSettings)
    case prompts(PromptSettings)
    case checkout(repository: String, folder: String)

    public var request: ServiceRequest {
        switch self {
        case .searchPath(let path): .setCLISearchPath(path)
        case .source(let settings): .setConfigSettings(settings)
        case .workSource(let settings): .setWorkSourceSettings(settings)
        case .worktrees(let settings): .setWorktreeSettings(settings)
        case .prompts(let settings): .setPromptSettings(settings)
        case .checkout(let repository, let folder): .setCheckout(repository: repository, folder: folder)
        }
    }
}

/// S-154: one editable value in Tools and rules or Project sources: its label, the stored value as
/// text and the prompt an empty field shows. `ConfigSetupModel.change` turns typed text into the
/// change that stores it.
public struct ConfigField: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let value: String
    public let prompt: String
    /// A line under the field: a checkout's warning, or that a project has none yet.
    public let note: String?

    public init(id: String, label: String, value: String, prompt: String = "", note: String? = nil) {
        self.id = id
        self.label = label
        self.value = value
        self.prompt = prompt
        self.note = note
    }
}

/// S-154: a titled group of fields.
public struct ConfigFieldGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let fields: [ConfigField]
}

/// One CLI as discovery found it under the search path.
public struct ConfigCLIRow: Identifiable, Equatable, Sendable {
    public let provider: Provider
    public let mark: ConfigMark
    public let text: String
    public var id: Provider { provider }
}

/// S-154: Configuration's Tools and rules and Project sources, read from the snapshot's setup.
/// Labels come from the tables the Settings sections used, so each reads as it did there.
public struct ConfigSetupModel: Equatable, Sendable {
    /// The setup as stored, or the defaults when the snapshot carries none.
    public let setup: ConfigSetup
    /// Whether the snapshot carried a setup: without one nothing can be edited.
    public let known: Bool

    public init(config: ConfigState) {
        setup = config.setup ?? ConfigSetup()
        known = config.setup != nil
    }

    // MARK: Tools and rules

    /// Where each CLI was found, in `Provider.allCases` order.
    public func clis(bundle: Bundle? = nil) -> [ConfigCLIRow] {
        Provider.allCases.map { provider in
            let status = setup.cli(provider)?.status ?? .checking
            return ConfigCLIRow(provider: provider, mark: Self.mark(status), text: Self.text(status, bundle: bundle))
        }
    }

    static func mark(_ status: CLIStatus) -> ConfigMark {
        switch status {
        case .found: ConfigMark(role: StatusRole.landed.role, symbol: StatusRole.landed.symbol, wordKey: "config.tool.configured")
        case .versionUnreadable: ConfigMark(role: StatusRole.waiting.role, symbol: StatusRole.waiting.symbol, wordKey: "config.tool.due")
        case .notFound: ConfigMark(role: StatusRole.failed.role, symbol: StatusRole.failed.symbol, wordKey: "config.canary.failed")
        case .checking: ConfigMark(role: StatusRole.waiting.role, symbol: "circle.dashed", wordKey: "config.tool.notRendered")
        }
    }

    /// "Found at /opt/homebrew/bin/codex, version 0.0.2", "Not found in any folder searched".
    public static func text(_ status: CLIStatus, bundle: Bundle? = nil) -> String {
        switch status {
        case .found(let path, let version):
            String(format: WorkspaceStrings.text("workspace.config.cli.found", bundle: bundle), path, version)
        case .versionUnreadable(let path, _):
            String(format: WorkspaceStrings.text("workspace.config.cli.unreadable", bundle: bundle), path)
        case .notFound: WorkspaceStrings.text("workspace.config.cli.notFound", bundle: bundle)
        case .checking: WorkspaceStrings.text("workspace.config.cli.checking", bundle: bundle)
        }
    }

    /// The search path, the rules source, the generated files and the settle time.
    public func toolGroups(bundle: Bundle? = nil) -> [ConfigFieldGroup] {
        let config = setup.settings
        let configString = { (key: String) in ConfigSettingsSection.Strings.string(key, bundle: bundle ?? .module) }
        return [
            ConfigFieldGroup(id: ConfigRepair.cliSearchPath.anchor, title: CLISettingsSection.Strings.string(
                CLISettingsSection.Strings.titleKey, bundle: bundle), fields: [
                    ConfigField(id: "cli.searchPath", label: CLISettingsSection.Strings.string(
                        CLISettingsSection.Strings.searchPathKey, bundle: bundle),
                                value: setup.searchPath.text, prompt: CLISearchPath.standard.text),
                ]),
            ConfigFieldGroup(id: ConfigRepair.rulesSource.anchor, title: configString(ConfigSettingsSection.Strings.titleKey), fields: [
                ConfigField(id: "source.folder", label: configString(ConfigSettingsSection.Strings.sourceFolderKey),
                            value: config.sourceFolder ?? ""),
                ConfigField(id: "source.sharedRules", label: configString(ConfigSettingsSection.Strings.sharedRulesFileKey),
                            value: config.sharedRulesFile),
                ConfigField(id: "source.codexOverride", label: configString(ConfigSettingsSection.Strings.codexOverrideFileKey),
                            value: config.codexOverrideFile ?? "", prompt: configString(ConfigSettingsSection.Strings.noneKey)),
                ConfigField(id: "source.skills", label: configString(ConfigSettingsSection.Strings.skillsFolderKey),
                            value: config.skillsFolder),
            ]),
            ConfigFieldGroup(id: ConfigRepair.generatedFiles.anchor,
                             title: WorkspaceStrings.text("workspace.config.generated", bundle: bundle), fields: [
                ConfigField(id: "target.codexRules", label: configString(ConfigSettingsSection.Strings.codexRulesFileKey),
                            value: config.codexRulesFile),
                ConfigField(id: "target.codexSkills", label: configString(ConfigSettingsSection.Strings.codexSkillsFolderKey),
                            value: config.codexSkillsFolder),
                ConfigField(id: "target.claudeCanary", label: configString(ConfigSettingsSection.Strings.claudeCanaryFileKey),
                            value: config.claudeCanaryFile),
            ]),
            ConfigFieldGroup(id: "config.refresh", title: WorkspaceStrings.text("workspace.config.refresh", bundle: bundle), fields: [
                ConfigField(id: "source.settle", label: configString(ConfigSettingsSection.Strings.settleSecondsKey),
                            value: Self.seconds(config.settleSeconds)),
            ]),
        ]
    }

    /// "Renders 60 seconds after the source settles", in the locale's plural forms.
    public func refresh(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        WorkspaceStrings.settle(Int(setup.settings.settleSeconds.rounded()), bundle: bundle, locale: locale)
    }

    // MARK: Project sources

    /// The queue and decisions commands, the decision writer, worktrees and prompt templates.
    public func projectGroups(bundle: Bundle? = nil) -> [ConfigFieldGroup] {
        let work = setup.workSource
        let workString = { (key: String) in WorkSourceSettingsSection.Strings.string(key, bundle: bundle) }
        let notSet = workString(WorkSourceSettingsSection.Strings.notSetKey)
        let promptNotSet = PromptSettingsSection.Strings.string(PromptSettingsSection.Strings.notSetKey, bundle: bundle)
        return [
            ConfigFieldGroup(id: "config.workSource", title: workString(WorkSourceSettingsSection.Strings.titleKey), fields: [
                ConfigField(id: "work.queue", label: workString(WorkSourceSettingsSection.Strings.queueCommandKey),
                            value: work.queueCommand, prompt: notSet),
                ConfigField(id: "work.decisions", label: workString(WorkSourceSettingsSection.Strings.decisionsCommandKey),
                            value: work.decisionsCommand, prompt: notSet),
            ]),
            ConfigFieldGroup(id: "config.decisionWriter", title: InboxStrings.string("inbox.settings.title", bundle: bundle), fields: [
                ConfigField(id: "work.writer", label: InboxStrings.string("inbox.settings.command", bundle: bundle),
                            value: work.decisionToolCommand, prompt: InboxStrings.string("inbox.settings.unset", bundle: bundle)),
            ]),
            ConfigFieldGroup(id: "config.checkouts", title: CheckoutSettingsSection.Strings.string(
                CheckoutSettingsSection.Strings.titleKey, bundle: bundle), fields: setup.checkouts.map { row in
                    let note: String? =
                        if let warning = row.warning { CheckoutSettingsSection.Strings.warning(warning, bundle: bundle) }
                        else if !row.isSet { CheckoutSettingsSection.Strings.string(CheckoutSettingsSection.Strings.missingKey, bundle: bundle) }
                        else { nil }
                    return ConfigField(
                        id: Self.checkoutPrefix + row.repository, label: row.repository, value: row.folder,
                        prompt: CheckoutSettingsSection.Strings.string(CheckoutSettingsSection.Strings.folderPromptKey, bundle: bundle),
                        note: note)
                }),
            ConfigFieldGroup(id: "config.worktrees", title: WorktreeSettingsSection.Strings.string(
                WorktreeSettingsSection.Strings.titleKey, bundle: bundle), fields: [
                    ConfigField(id: "worktree.root", label: WorktreeSettingsSection.Strings.string(
                        WorktreeSettingsSection.Strings.rootKey, bundle: bundle), value: setup.worktrees.root,
                                prompt: WorktreeSettingsSection.Strings.string(WorktreeSettingsSection.Strings.defaultRootKey, bundle: bundle)),
                ]),
            ConfigFieldGroup(id: "config.prompts", title: PromptSettingsSection.Strings.string(
                PromptSettingsSection.Strings.titleKey, bundle: bundle), fields: Self.promptClasses.map { itemClass in
                    ConfigField(id: Self.promptPrefix + itemClass.settingName,
                                label: PromptSettingsSection.Strings.label(itemClass, bundle: bundle),
                                value: setup.prompts[itemClass], prompt: promptNotSet)
                }),
        ]
    }

    /// Projects with a checkout folder.
    public var checkoutCount: Int { setup.checkouts.filter(\.isSet).count }
    /// Item classes with a prompt template.
    public var promptCount: Int { Self.promptClasses.filter { !setup.prompts[$0].isEmpty }.count }

    // MARK: Changes

    /// The classes with a template, as Settings → Prompts listed them: every class but a decision
    /// owed, which goes to the gate and never to a worker.
    static let promptClasses = QueueItem.ItemClass.allCases.filter { $0 != .decisionOwed }
    static let checkoutPrefix = "checkout."
    static let promptPrefix = "prompt."

    /// Why typed text cannot be stored as it is.
    public enum Refusal: Error, Equatable, Sendable {
        /// The settle time was not a number of seconds from 0.
        case seconds(typed: String)

        public func text(bundle: Bundle? = nil) -> String {
            switch self {
            case .seconds(let typed): String(format: WorkspaceStrings.text("workspace.config.refusal.seconds", bundle: bundle), typed)
            }
        }
    }

    /// The change that stores `text` in field `id`, nil when it is the stored value already (or no
    /// field has that id), or the refusal when the text cannot be stored.
    public func change(_ id: String, to text: String) -> Result<ConfigSetupChange, Refusal>? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        var config = setup.settings
        var work = setup.workSource
        var worktrees = setup.worktrees
        var prompts = setup.prompts
        switch id {
        case "cli.searchPath":
            let path = CLISearchPath(text: text)
            return path == setup.searchPath ? nil : .success(.searchPath(path))
        case "source.folder": config.sourceFolder = trimmed.isEmpty ? nil : trimmed
        case "source.sharedRules": config.sharedRulesFile = trimmed
        case "source.codexOverride": config.codexOverrideFile = trimmed.isEmpty ? nil : trimmed
        case "source.skills": config.skillsFolder = trimmed
        case "target.codexRules": config.codexRulesFile = trimmed
        case "target.codexSkills": config.codexSkillsFolder = trimmed
        case "target.claudeCanary": config.claudeCanaryFile = trimmed
        case "source.settle":
            guard let seconds = Double(trimmed), seconds >= 0, seconds.isFinite else { return .failure(.seconds(typed: text)) }
            config.settleSeconds = seconds
        case "work.queue": work.queueCommand = trimmed
        case "work.decisions": work.decisionsCommand = trimmed
        case "work.writer": work.decisionToolCommand = trimmed
        case "worktree.root": worktrees.root = trimmed
        case _ where id.hasPrefix(Self.checkoutPrefix):
            let repository = String(id.dropFirst(Self.checkoutPrefix.count))
            let stored = setup.checkouts.first { $0.repository == repository }?.folder ?? ""
            return trimmed == stored ? nil : .success(.checkout(repository: repository, folder: trimmed))
        case _ where id.hasPrefix(Self.promptPrefix):
            let name = String(id.dropFirst(Self.promptPrefix.count))
            guard let itemClass = QueueItem.ItemClass.allCases.first(where: { $0.settingName == name }) else { return nil }
            prompts[itemClass] = text
        default: return nil
        }
        if config != setup.settings { return .success(.source(config)) }
        if work != setup.workSource { return .success(.workSource(work)) }
        if worktrees != setup.worktrees { return .success(.worktrees(worktrees)) }
        if prompts != setup.prompts { return .success(.prompts(prompts)) }
        return nil
    }

    /// Seconds as typed: "60", "2.5".
    static func seconds(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }
}

extension WorkspaceStrings {
    /// S-154's keys in the `Workspace` table: Configuration's tool health, tools and rules, project
    /// sources, and the Settings shortcut to them.
    public static let configKeys = [
        "workspace.config.health", "workspace.config.health.detail", "workspace.config.attention",
        "workspace.config.rerun", "workspace.config.rerun.label", "workspace.config.rerun.render",
        "workspace.config.rerun.refused", "workspace.config.repair.cliSearchPath",
        "workspace.config.repair.generatedFiles", "workspace.config.repair.rulesSource", "workspace.config.repair.label",
        "workspace.config.tools", "workspace.config.tools.detail", "workspace.config.cli.found",
        "workspace.config.cli.unreadable", "workspace.config.cli.notFound", "workspace.config.cli.checking",
        "workspace.config.generated", "workspace.config.refresh", "workspace.config.refresh.settle",
        "workspace.config.projects", "workspace.config.projects.detail", "workspace.config.projects.count",
        "workspace.config.prompts.count", "workspace.config.refusal.seconds", "workspace.config.unknown",
        "workspace.config.shortcut", "workspace.config.shortcut.detail", "workspace.config.shortcut.open",
    ]

    /// "Every tool can take work", "1 tool needs attention", "2 tools need attention".
    public static func attention(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.config.attention", bundle: bundle), locale: locale, count)
    }

    /// "Renders as soon as the source changes", "Renders 1 second after…", "Renders 60 seconds after…".
    public static func settle(_ seconds: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.config.refresh.settle", bundle: bundle), locale: locale, seconds)
    }

    /// "No projects have a checkout", "1 project has a checkout", "2 projects have a checkout".
    public static func checkouts(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.config.projects.count", bundle: bundle), locale: locale, count)
    }

    /// "No prompt templates set", "1 prompt template set", "4 prompt templates set".
    public static func prompts(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.config.prompts.count", bundle: bundle), locale: locale, count)
    }

    /// Rerun check's spoken name: "Rerun Codex's check".
    public static func rerun(_ provider: Provider, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.config.rerun.label", bundle: bundle), provider.displayName)
    }

    /// A repair action's spoken name: "Codex: Fix the CLI search path".
    public static func repair(_ repair: ConfigRepair, for provider: Provider, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.config.repair.label", bundle: bundle), provider.displayName,
               text(repair.titleKey, bundle: bundle))
    }

    /// Why a rerun was not sent, with the result that stays: "Not rerun: … The last result stays
    /// until a check passes."
    public static func rerunRefused(_ reason: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.config.rerun.refused", bundle: bundle), reason)
    }
}
