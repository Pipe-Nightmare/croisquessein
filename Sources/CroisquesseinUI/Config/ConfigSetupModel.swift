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
            ConfigFieldGroup(id: Self.workSourceAnchor, title: workString(WorkSourceSettingsSection.Strings.titleKey), fields: [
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
            ConfigFieldGroup(id: Self.promptsAnchor, title: PromptSettingsSection.Strings.string(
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
    /// S-175: the anchors of the queue and decisions commands and of the prompt templates.
    static let workSourceAnchor = "config.workSource"
    static let promptsAnchor = "config.prompts"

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

// MARK: Routes and search (S-175)

/// S-175: the parts of Configuration a search reaches, in page order.
public enum ConfigArea: String, CaseIterable, Sendable {
    case tools, sources, prompts, execution, landing, integrations

    /// The area's heading as the page shows it, which a search also matches.
    public func title(bundle: Bundle? = nil) -> String {
        switch self {
        case .tools: WorkspaceStrings.text("workspace.config.tools", bundle: bundle)
        case .sources: WorkspaceStrings.text("workspace.config.projects", bundle: bundle)
        case .prompts: PromptSettingsSection.Strings.string(PromptSettingsSection.Strings.titleKey, bundle: bundle)
        case .execution: WorkspaceStrings.text(ConfigGroup.execution.titleKey, bundle: bundle)
        case .landing: WorkspaceStrings.text(ConfigGroup.landing.titleKey, bundle: bundle)
        case .integrations: WorkspaceStrings.text(ConfigGroup.integrations.titleKey, bundle: bundle)
        }
    }
}

/// S-175: one setting a search can find: its area, the block of fields that holds it, its label.
public struct ConfigEntry: Identifiable, Equatable, Sendable {
    public let area: ConfigArea
    public let block: String
    public let blockTitle: String
    public let field: String
    public let label: String
    public var id: String { field }
}

/// S-175: what a link asked Configuration to open, read against the setup it holds now.
public enum ConfigTarget: Equatable, Sendable {
    /// A tool's health card: the Inbox and Accounts open a failed check here.
    case tool(Provider)
    /// Execution, Landing or Integrations.
    case group(ConfigGroup)
    /// The Tools and rules or Project sources heading.
    case area(String)
    /// A titled block of fields: the work source, the prompts, one run section.
    case block(String)
    /// One field, inside its block.
    case field(String, block: String)
    /// A target this setup no longer holds: a removed project's checkout, a section that went.
    case vanished(String)
}

extension ConfigTarget {
    /// The id the page scrolls to; nil for a target that has gone. `live` is whether the run
    /// groups draw their Settings sections, whose fields have no anchors of their own.
    public func anchor(live: Bool) -> String? {
        switch self {
        case .tool(let provider): "config.tool.\(provider.rawValue)" // ToolHealthSection.anchor
        case .group(let group): group.anchor
        case .area(let anchor), .block(let anchor): anchor
        case .field(let id, let block): live && ConfigRunSection(anchor: block) != nil ? block : id
        case .vanished: nil
        }
    }

    /// The field or block of fields a setup panel rings.
    var fieldTarget: String? {
        switch self {
        case .block(let id), .field(let id, _): id
        default: nil
        }
    }

    /// The run section a live group rings: the block itself, or the one holding the field.
    var runSection: ConfigRunSection? {
        switch self {
        case .block(let id), .field(_, let id): ConfigRunSection(anchor: id)
        default: nil
        }
    }
}

extension ConfigRunSection {
    /// The section whose anchor is `anchor`, or nil.
    init?(anchor: String) {
        guard let section = Self.allCases.first(where: { $0.anchor == anchor }) else { return nil }
        self = section
    }
}

extension ConfigGroup {
    /// The search area that holds this group.
    var area: ConfigArea {
        switch self {
        case .execution: .execution
        case .landing: .landing
        case .integrations: .integrations
        }
    }
}

/// S-175: the settings a search finds. Every word typed must appear in a setting's label, its
/// block's title or its area's heading, ignoring case, accents and width; nothing typed finds all.
public struct ConfigSearch: Equatable, Sendable {
    public let text: String
    /// The fields found, by id, and the blocks holding them.
    public let fields: Set<String>
    public let blocks: Set<String>
    public let areas: Set<ConfigArea>
    /// Whether anything was typed.
    public let isActive: Bool

    public static let none = ConfigSearch(text: "", entries: [], locale: .current, bundle: nil)

    init(text: String, entries: [ConfigEntry], locale: Locale, bundle: Bundle?) {
        let fold = { (value: String) in
            value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
        }
        let words = fold(text).split(whereSeparator: \.isWhitespace).map(String.init)
        self.text = text
        isActive = !words.isEmpty
        let titles = Dictionary(uniqueKeysWithValues: ConfigArea.allCases.map { ($0, $0.title(bundle: bundle)) })
        let found = isActive ? entries.filter { entry in
            let haystack = fold([titles[entry.area] ?? "", entry.blockTitle, entry.label].joined(separator: " "))
            return words.allSatisfy(haystack.contains)
        } : []
        fields = Set(found.map(\.field))
        blocks = Set(found.map(\.block))
        areas = Set(found.map(\.area))
    }

    /// How many settings it found.
    public var count: Int { fields.count }
    /// Whether it was typed and found nothing.
    public var foundNothing: Bool { isActive && fields.isEmpty }
    public func hides(field id: String) -> Bool { isActive && !fields.contains(id) }
    public func hides(block id: String) -> Bool { isActive && !blocks.contains(id) }
    public func hides(area: ConfigArea) -> Bool { isActive && !areas.contains(area) }
}

extension ConfigSetupModel {
    /// The scroll anchors of the Tools and rules and Project sources headings.
    public static let toolsAnchor = "config.area.tools"
    public static let projectsAnchor = "config.area.projects"

    /// Every setting on the page, area by area, as Configuration draws them.
    public func entries(bundle: Bundle? = nil, locale: Locale = .current) -> [ConfigEntry] {
        let projects = projectGroups(bundle: bundle)
        let parts: [(ConfigArea, [ConfigFieldGroup])] = [
            (.tools, toolGroups(bundle: bundle)),
            (.sources, projects.filter { $0.id != Self.promptsAnchor }),
            (.prompts, projects.filter { $0.id == Self.promptsAnchor }),
            (.execution, runGroups(.execution, bundle: bundle, locale: locale)),
            (.landing, runGroups(.landing, bundle: bundle, locale: locale)),
            (.integrations, runGroups(.integrations, bundle: bundle, locale: locale)),
        ]
        return parts.flatMap { area, groups in
            groups.flatMap { group in
                group.fields.map { ConfigEntry(area: area, block: group.id, blockTitle: group.title, field: $0.id, label: $0.label) }
            }
        }
    }

    /// The settings `text` finds.
    public func search(_ text: String, bundle: Bundle? = nil, locale: Locale = .current) -> ConfigSearch {
        ConfigSearch(text: text, entries: entries(bundle: bundle, locale: locale), locale: locale, bundle: bundle)
    }

    /// What `item`, the window's selection in Configuration, names now: nil for nothing, and
    /// `.vanished` for an id this setup does not hold. Without a stored setup nothing can be
    /// checked, so only tools and groups resolve.
    public func target(_ item: String?) -> ConfigTarget? {
        guard let item, !item.isEmpty else { return nil }
        if let provider = ConfigViewModel.focus(item) { return .tool(provider) }
        // Accounts' remote builds link names the group without its anchor.
        if let group = ConfigGroup(anchor: item) ?? ConfigGroup(rawValue: item) { return .group(group) }
        if item == Self.toolsAnchor || item == Self.projectsAnchor { return .area(item) }
        let groups = toolGroups() + projectGroups() + ConfigGroup.allCases.flatMap { runGroups($0) }
        if groups.contains(where: { $0.id == item }) { return .block(item) }
        if let group = groups.first(where: { $0.fields.contains { $0.id == item } }) { return .field(item, block: group.id) }
        return known ? .vanished(item) : nil
    }
}

/// Strings in the `PolishSetup` table, `Resources/PolishSetup.xcstrings` (S-175): Settings'
/// related links, Configuration's search, Back and a target that has gone.
public enum PolishSetupStrings {
    public static let table = "PolishSetup"
    public static let keys = [
        "setup.related", "setup.related.footer", "setup.link.limits", "setup.where.accounts",
        "setup.where.configuration", "setup.link.open", "setup.back", "setup.search.prompt", "setup.search.label",
        "setup.search.count", "setup.search.none", "setup.search.none.detail", "setup.search.clear",
        "setup.vanished.title", "setup.vanished.named", "setup.vanished.unnamed", "setup.vanished.all",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// A link's spoken name: "Open Prompts in Configuration".
    public static func open(_ title: String, in place: String, bundle: Bundle? = nil) -> String {
        String(format: text("setup.link.open", bundle: bundle), title, place)
    }

    /// "Back to Settings", "Back to Projects".
    public static func back(to title: String, bundle: Bundle? = nil) -> String {
        String(format: text("setup.back", bundle: bundle), title)
    }

    /// "No settings match", "1 setting matches", "4 settings match".
    public static func found(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("setup.search.count", bundle: bundle), locale: locale, count)
    }

    /// "No setting matches “gamma”".
    public static func foundNothing(_ text: String, bundle: Bundle? = nil) -> String {
        String(format: Self.text("setup.search.none", bundle: bundle), text)
    }

    /// Why the page shows no target: "example/gamma is no longer in Configuration. …", or the
    /// sentence for a link that gave no name.
    public static func vanished(_ label: String?, bundle: Bundle? = nil) -> String {
        guard let label, !label.isEmpty else { return text("setup.vanished.unnamed", bundle: bundle) }
        return String(format: text("setup.vanished.named", bundle: bundle), label)
    }
}
