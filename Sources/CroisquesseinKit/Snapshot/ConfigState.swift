import Foundation

/// The config part of what the views read: each tool's canary (S-13), and the source and each
/// target's render state (S-14).
public struct ConfigState: Codable, Equatable, Sendable {
    /// One entry per tool whose canary has been rendered or run, in `Provider.allCases` order.
    public var tools: [ToolConfig]
    /// The latest render: the source it read and the commit it recorded. Nil before the first.
    public var render: RenderRecord?
    /// S-154: the technical setup Configuration edits, as stored. Nil in a service's state answer and
    /// in a state file that does not say; a snapshot from an open store carries it.
    public var setup: ConfigSetup?

    public init(tools: [ToolConfig] = [], render: RenderRecord? = nil, setup: ConfigSetup? = nil) {
        self.tools = tools
        self.render = render
        self.setup = setup
    }

    /// The tools whose last canary failed, in order: the ones the menu warns about. Empty when
    /// every tool's canary passed or has not run.
    public var unconfigured: [ToolConfig] {
        tools.filter { $0.status == .unconfigured }
    }

    /// The tools whose canary must pass before their next item, in order.
    public var due: [ToolConfig] {
        tools.filter { $0.status == .due }
    }

    /// The entry for `provider`, or nil when its canary has never been rendered or run.
    public func tool(_ provider: Provider) -> ToolConfig? {
        tools.first { $0.provider == provider }
    }

    private enum CodingKeys: String, CodingKey {
        case tools, render, setup
    }

    /// A state file written before S-14 has no render, and one written before S-154 no setup.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tools = try container.decodeIfPresent([ToolConfig].self, forKey: .tools) ?? []
        render = try container.decodeIfPresent(RenderRecord.self, forKey: .render)
        setup = try container.decodeIfPresent(ConfigSetup.self, forKey: .setup)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tools, forKey: .tools)
        try container.encodeIfPresent(render, forKey: .render)
        try container.encodeIfPresent(setup, forKey: .setup)
    }
}

/// S-154: what Configuration's Tools and rules and Project sources show and edit, read from the
/// same snapshot as each tool's check; S-155 adds the Execution, Landing and Integrations groups.
/// Every part is optional in a state file, which names only what it shows; a missing part reads as
/// its default.
public struct ConfigSetup: Codable, Equatable, Sendable {
    /// The folders searched for each CLI.
    public var searchPath: CLISearchPath
    /// Where each CLI was found under `searchPath`, as the app's locator last looked. Empty until
    /// it has looked: the service never runs `--version` to answer a snapshot.
    public var clis: [CLIEntry]
    /// The config source, its generated targets and how long it must settle before a render.
    public var settings: ConfigSettings
    /// The queue and decisions commands and the decision writer.
    public var workSource: WorkSourceSettings
    /// Where worktrees are made.
    public var worktrees: WorktreeSettings
    /// Each item class's prompt template.
    public var prompts: PromptSettings
    /// Each project's main checkout: stored rows, then each project the queue names with none.
    public var checkouts: [Checkout]
    /// S-155: Configuration → Execution: worker pool and policy, environment allowlist, clean stop,
    /// capture, resume and runaway thresholds.
    public var execution: ExecutionSetup
    /// S-155: Configuration → Landing: outcome recognition and pull request commands, merge queue
    /// status locations and held results.
    public var landing: LandingSetup
    /// S-155: Configuration → Integrations: the remote build queue and improvement filing.
    public var integrations: IntegrationSetup

    public init(
        searchPath: CLISearchPath = .standard, clis: [CLIEntry] = [], settings: ConfigSettings = ConfigSettings(),
        workSource: WorkSourceSettings = WorkSourceSettings(), worktrees: WorktreeSettings = WorktreeSettings(),
        prompts: PromptSettings = PromptSettings(), checkouts: [Checkout] = [],
        execution: ExecutionSetup = ExecutionSetup(), landing: LandingSetup = LandingSetup(),
        integrations: IntegrationSetup = IntegrationSetup()
    ) {
        self.searchPath = searchPath
        self.clis = clis
        self.settings = settings
        self.workSource = workSource
        self.worktrees = worktrees
        self.prompts = prompts
        self.checkouts = checkouts
        self.execution = execution
        self.landing = landing
        self.integrations = integrations
    }

    /// `provider`'s CLI as last located, or nil before the locator has looked.
    public func cli(_ provider: Provider) -> CLIEntry? {
        clis.first { $0.provider == provider }
    }

    private enum CodingKeys: String, CodingKey {
        case searchPath, clis, settings, workSource, worktrees, prompts, checkouts, execution, landing, integrations
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        searchPath = try container.decodeIfPresent(CLISearchPath.self, forKey: .searchPath) ?? .standard
        clis = try container.decodeIfPresent([CLIEntry].self, forKey: .clis) ?? []
        settings = try container.decodeIfPresent(ConfigSettings.self, forKey: .settings) ?? ConfigSettings()
        workSource = try container.decodeIfPresent(WorkSourceSettings.self, forKey: .workSource) ?? WorkSourceSettings()
        worktrees = try container.decodeIfPresent(WorktreeSettings.self, forKey: .worktrees) ?? WorktreeSettings()
        prompts = try container.decodeIfPresent(PromptSettings.self, forKey: .prompts) ?? PromptSettings()
        checkouts = try container.decodeIfPresent([Checkout].self, forKey: .checkouts) ?? []
        execution = try container.decodeIfPresent(ExecutionSetup.self, forKey: .execution) ?? ExecutionSetup()
        landing = try container.decodeIfPresent(LandingSetup.self, forKey: .landing) ?? LandingSetup()
        integrations = try container.decodeIfPresent(IntegrationSetup.self, forKey: .integrations) ?? IntegrationSetup()
    }
}

/// The source commit a render recorded: `git rev-parse HEAD` of the source, and whether the
/// source had uncommitted changes then. A dirty commit names no fixed version of the rules.
public struct SourceCommit: Codable, Equatable, Sendable, CustomStringConvertible {
    public var sha: String
    public var dirty: Bool

    public init(sha: String, dirty: Bool) {
        self.sha = sha
        self.dirty = dirty
    }

    /// As the generated header writes it: the sha, then "(dirty)" when there were changes.
    public var description: String { dirty ? "\(sha) (dirty)" : sha }
}

/// One render of the source, as the views and later records read it.
public struct RenderRecord: Codable, Equatable, Sendable {
    /// The source folder's path.
    public var source: String
    public var renderedAt: Date
    /// Nil when the source is not in a git repository.
    public var commit: SourceCommit?

    public init(source: String, renderedAt: Date, commit: SourceCommit?) {
        self.source = source
        self.renderedAt = renderedAt
        self.commit = commit
    }

    private enum CodingKeys: String, CodingKey {
        case source, renderedAt, commit
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decode(String.self, forKey: .source)
        renderedAt = try ISO8601Text.date(
            try container.decode(String.self, forKey: .renderedAt), key: CodingKeys.renderedAt, in: container)
        commit = try container.decodeIfPresent(SourceCommit.self, forKey: .commit)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(source, forKey: .source)
        try container.encode(ISO8601Text.text(renderedAt), forKey: .renderedAt)
        try container.encodeIfPresent(commit, forKey: .commit)
    }
}

/// What the latest render did to one tool's target.
public struct TargetState: Codable, Equatable, Sendable {
    public var renderedAt: Date
    /// True when the tool's generated files were written and it is waiting on its canary.
    public var written: Bool
    /// Why the target was not written; nil when it was.
    public var reason: String?
    /// The commit the render recorded for this tool.
    public var commit: SourceCommit?
    /// True for Claude Code, which reads its rules from the source in place: a later edit can
    /// reach a session that started before it, so the commit is the source's at render time,
    /// never a version the session is known to have seen.
    public var readsInPlace: Bool

    public init(renderedAt: Date, written: Bool, reason: String? = nil, commit: SourceCommit? = nil, readsInPlace: Bool) {
        self.renderedAt = renderedAt
        self.written = written
        self.reason = reason
        self.commit = commit
        self.readsInPlace = readsInPlace
    }

    private enum CodingKeys: String, CodingKey {
        case renderedAt, written, reason, commit, readsInPlace
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        renderedAt = try ISO8601Text.date(
            try container.decode(String.self, forKey: .renderedAt), key: CodingKeys.renderedAt, in: container)
        written = try container.decode(Bool.self, forKey: .written)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        commit = try container.decodeIfPresent(SourceCommit.self, forKey: .commit)
        readsInPlace = try container.decodeIfPresent(Bool.self, forKey: .readsInPlace) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ISO8601Text.text(renderedAt), forKey: .renderedAt)
        try container.encode(written, forKey: .written)
        try container.encodeIfPresent(reason, forKey: .reason)
        try container.encodeIfPresent(commit, forKey: .commit)
        try container.encode(readsInPlace, forKey: .readsInPlace)
    }
}

/// One tool's canary as the views show it.
public struct ToolConfig: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// The last canary passed and nothing has been rendered since.
        case configured
        /// The last canary failed, or the last render could not write the tool's target
        /// (`reason` says why). The tool gets no work, and the menu warns, until a render writes
        /// it and a canary passes.
        case unconfigured
        /// No canary has passed since the last render, or none has run yet. The tool gets no work
        /// until one passes.
        case due
    }

    public var provider: Provider
    public var status: Status
    /// Why the tool is unconfigured. Nil otherwise.
    public var reason: String?
    /// When the last canary was started, or nil when none has run.
    public var lastRun: Date?
    /// The earliest the next canary may start: 30 minutes after `lastRun`. Nil when none has run.
    public var nextAllowed: Date?
    /// What the latest render did to this tool's target, or nil before the first render (S-14).
    public var target: TargetState?

    public init(
        provider: Provider, status: Status, reason: String? = nil, lastRun: Date? = nil, nextAllowed: Date? = nil,
        target: TargetState? = nil
    ) {
        self.provider = provider
        self.status = status
        self.reason = reason
        self.lastRun = lastRun
        self.nextAllowed = nextAllowed
        self.target = target
    }

    private enum CodingKeys: String, CodingKey {
        case provider, status, reason, lastRun, nextAllowed, target
    }

    /// Dates are ISO 8601 text, so a hand-written state file can set them.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try container.decode(Provider.self, forKey: .provider)
        status = try container.decode(Status.self, forKey: .status)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        lastRun = try container.decodeIfPresent(String.self, forKey: .lastRun).map {
            try ISO8601Text.date($0, key: CodingKeys.lastRun, in: container)
        }
        nextAllowed = try container.decodeIfPresent(String.self, forKey: .nextAllowed).map {
            try ISO8601Text.date($0, key: CodingKeys.nextAllowed, in: container)
        }
        target = try container.decodeIfPresent(TargetState.self, forKey: .target)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(provider, forKey: .provider)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(reason, forKey: .reason)
        try container.encodeIfPresent(lastRun.map(ISO8601Text.text), forKey: .lastRun)
        try container.encodeIfPresent(nextAllowed.map(ISO8601Text.text), forKey: .nextAllowed)
        try container.encodeIfPresent(target, forKey: .target)
    }
}
