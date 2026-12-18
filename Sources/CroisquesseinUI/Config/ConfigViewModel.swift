import CroisquesseinKit
import Foundation

/// The two things the Config view asks of the engine. The window passes them in; a capture and a
/// window with no background service pass none, and the buttons are drawn but cannot be pressed
/// ([D-35](DECISIONS.md)).
public protocol ConfigActions: Sendable {
    /// Renders the source now: S-14's `ConfigPipeline.render()`.
    func rerender() async
    /// Asks each tool for its canary: S-13's `CanaryChecker.check(_:)`, which launches nothing for
    /// a tool whose last canary started under 30 minutes ago.
    func rerunCanaries() async
    /// S-154: asks one tool for its canary: the request an account card's Run canary sends, so a
    /// check reached from Accounts, the Inbox or Configuration is one check. A canary that started
    /// under 30 minutes ago is reused, never run again. Nil once sent, or why it was refused.
    func runCanary(_ provider: Provider) async -> String?
    /// S-154: stores one change to the tools or project sources. Nil once stored, or why not.
    func apply(_ change: ConfigSetupChange) async -> String?
}

extension ConfigActions {
    /// An engine with no way to run one tool's check refuses it, saying so.
    public func runCanary(_ provider: Provider) async -> String? {
        ConfigStrings.string("config.action.unavailable")
    }

    /// An engine with no store refuses every change, saying so.
    public func apply(_ change: ConfigSetupChange) async -> String? {
        ConfigStrings.string("config.action.unavailable")
    }
}

/// The actions on the engine's own parts: the pipeline watching the source and the canary
/// checker. A part that is nil (no source set, no checker yet) does nothing.
public struct ConfigEngineActions: ConfigActions {
    public let pipeline: ConfigPipeline?
    public let checker: CanaryChecker?

    public init(pipeline: ConfigPipeline?, checker: CanaryChecker?) {
        self.pipeline = pipeline
        self.checker = checker
    }

    public func rerender() async {
        await pipeline?.render()
    }

    public func rerunCanaries() async {
        guard let checker else { return }
        for provider in Provider.allCases {
            // A failure to store the result leaves the stored state as it was; the view reads that.
            _ = try? await checker.check(provider)
        }
    }

    public func runCanary(_ provider: Provider) async -> String? {
        guard let checker else { return ConfigStrings.string("config.action.unavailable") }
        do {
            _ = try await checker.check(provider)
            return nil
        } catch {
            return String(describing: error)
        }
    }
}

/// A button on the Config view.
public enum ConfigAction: String, CaseIterable, Sendable, Identifiable {
    case rerender
    case rerunCanaries

    public var id: String { rawValue }

    public var titleKey: String { "config.action.\(rawValue)" }

    public var symbol: String {
        switch self {
        case .rerender: "arrow.triangle.2.circlepath"
        case .rerunCanaries: "checkmark.seal"
        }
    }

    /// Calls this button's engine action, once.
    public func perform(with actions: any ConfigActions) async {
        switch self {
        case .rerender: await actions.rerender()
        case .rerunCanaries: await actions.rerunCanaries()
        }
    }
}

/// A state the Config view draws: a palette role, an SF Symbol and a word in the `Config` table.
/// Never colour alone: every row shows all three.
public struct ConfigMark: Equatable, Sendable {
    public let role: PaletteRole
    public let symbol: String
    public let wordKey: String

    public var word: String { word(bundle: nil) }

    public func word(bundle: Bundle?) -> String {
        ConfigStrings.string(wordKey, bundle: bundle)
    }
}

/// The source as the latest render recorded it.
public struct ConfigSourceRow: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case clean
        /// Uncommitted changes at the render: the commit names no fixed version of the rules.
        case dirty
        /// Not in a git repository: no commit was recorded.
        case notGit
    }

    public let path: String
    /// The full hash, or nil outside git.
    public let commit: String?
    public let state: State
    /// Seconds from the render to the snapshot's "now".
    public let age: TimeInterval

    public var mark: ConfigMark {
        switch state {
        case .clean: ConfigMark(role: StatusRole.landed.role, symbol: "checkmark.circle.fill", wordKey: "config.source.clean")
        case .dirty: ConfigMark(role: StatusRole.waiting.role, symbol: "pencil.circle.fill", wordKey: "config.source.dirty")
        case .notGit: ConfigMark(role: StatusRole.waiting.role, symbol: "questionmark.folder.fill", wordKey: "config.source.notGit")
        }
    }
}

/// Whether a tool may be given work, as far as its config goes.
public enum ConfigToolStatus: String, Sendable {
    /// Its canary failed, or the render could not write its rules. The eye finds it first.
    case unconfigured
    /// No canary has passed since the last render.
    case due
    /// Its last canary passed and nothing has been rendered since.
    case configured
    /// Nothing rendered or run for it yet.
    case notRendered

    /// Unconfigured sorts first, then due, not rendered and configured.
    var rank: Int {
        switch self {
        case .unconfigured: 0
        case .due: 1
        case .notRendered: 2
        case .configured: 3
        }
    }

    public var mark: ConfigMark {
        switch self {
        case .unconfigured:
            ConfigMark(role: StatusRole.attention.role, symbol: StatusRole.attention.symbol, wordKey: "config.tool.unconfigured")
        case .due: ConfigMark(role: StatusRole.waiting.role, symbol: StatusRole.waiting.symbol, wordKey: "config.tool.due")
        case .configured:
            ConfigMark(role: StatusRole.landed.role, symbol: StatusRole.landed.symbol, wordKey: "config.tool.configured")
        case .notRendered: ConfigMark(role: StatusRole.waiting.role, symbol: "circle.dashed", wordKey: "config.tool.notRendered")
        }
    }
}

/// What the latest render did to one tool's target.
public enum ConfigRenderLine: Equatable, Sendable {
    case written
    /// A path was left alone: the path and why.
    case refused(path: String, refusal: RenderRefusal)
    case failed(String)
    case notRendered

    public var mark: ConfigMark {
        switch self {
        case .written: ConfigMark(role: StatusRole.landed.role, symbol: StatusRole.landed.symbol, wordKey: "config.render.written")
        case .refused: ConfigMark(role: StatusRole.attention.role, symbol: "hand.raised.fill", wordKey: "config.render.refused")
        case .failed: ConfigMark(role: StatusRole.failed.role, symbol: StatusRole.failed.symbol, wordKey: "config.render.failed")
        case .notRendered: ConfigMark(role: StatusRole.waiting.role, symbol: "circle.dashed", wordKey: "config.tool.notRendered")
        }
    }

    /// The line's words: "Written", "Refused: not written by Croisquessein".
    public func text(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        switch self {
        case .refused(_, let refusal):
            String(format: ConfigStrings.string("config.render.refused", bundle: bundle), locale: locale,
                   ConfigStrings.refusal(refusal, bundle: bundle))
        default: mark.word(bundle: bundle)
        }
    }

    /// The refused path or the failure's reason, shown beneath the line.
    public var detail: String? {
        switch self {
        case .refused(let path, _): path
        case .failed(let reason): reason
        case .written, .notRendered: nil
        }
    }

    /// Reads S-14's render reason: `not rendered: <path> is <refusal>` is a refusal, any other
    /// `not rendered: <message>` a failure, and anything else (the missing import) a failure with
    /// the whole reason.
    static func parse(_ target: TargetState?) -> ConfigRenderLine {
        guard let target else { return .notRendered }
        if target.written { return .written }
        let reason = target.reason ?? ""
        let prefix = "not rendered: "
        guard reason.hasPrefix(prefix) else { return .failed(reason.isEmpty ? "not rendered" : reason) }
        let rest = String(reason.dropFirst(prefix.count))
        for refusal in [RenderRefusal.notWrittenByCroisquessein, .notALink] {
            let suffix = " is \(refusal.rawValue)"
            if rest.hasSuffix(suffix), rest.count > suffix.count {
                return .refused(path: String(rest.dropLast(suffix.count)), refusal: refusal)
            }
        }
        return .failed(rest.isEmpty ? "not rendered" : rest)
    }
}

/// The tool's canary, with its times taken from the snapshot's "now".
public struct ConfigCanaryLine: Equatable, Sendable {
    public enum State: String, Sendable {
        case passed
        case failed
        case due
        case notRun
    }

    public let state: State
    /// Seconds from the last canary's start to "now"; nil when none has run.
    public let sinceLastRun: TimeInterval?
    /// Seconds from "now" to the earliest the next canary may start: 0 when it may start now, nil
    /// when none has run.
    public let untilNextAllowed: TimeInterval?

    public var mark: ConfigMark {
        switch state {
        case .passed: ConfigMark(role: StatusRole.landed.role, symbol: StatusRole.landed.symbol, wordKey: "config.canary.passed")
        case .failed: ConfigMark(role: StatusRole.failed.role, symbol: StatusRole.failed.symbol, wordKey: "config.canary.failed")
        case .due: ConfigMark(role: StatusRole.waiting.role, symbol: StatusRole.waiting.symbol, wordKey: "config.canary.due")
        case .notRun: ConfigMark(role: StatusRole.waiting.role, symbol: "circle.dashed", wordKey: "config.canary.notRun")
        }
    }

    /// "Last run 20 minutes ago", or nil when none has run.
    public func lastRunText(bundle: Bundle? = nil, locale: Locale = .current) -> String? {
        sinceLastRun.map { ConfigStrings.format("config.canary.lastRun", bundle, locale, BoardStrings.duration($0, locale: locale)) }
    }

    /// "Next run allowed in 10 minutes", "Can run now", or nil when none has run. A part of a
    /// minute counts as a whole one, so a canary not yet allowed never reads "in 0 minutes".
    public func nextAllowedText(bundle: Bundle? = nil, locale: Locale = .current) -> String? {
        guard let wait = untilNextAllowed else { return nil }
        guard wait > 0 else { return ConfigStrings.string("config.canary.allowedNow", bundle: bundle) }
        let minutes = (wait / 60).rounded(.up) * 60
        return ConfigStrings.format("config.canary.nextAllowed", bundle, locale, BoardStrings.duration(minutes, locale: locale))
    }
}

/// One tool as the Config view draws it.
public struct ConfigToolRow: Identifiable, Equatable, Sendable {
    public let provider: Provider
    public let status: ConfigToolStatus
    public let render: ConfigRenderLine
    public let canary: ConfigCanaryLine
    /// The canary's reason for an unconfigured tool. Nil when the render line already says why.
    public let reason: String?
    /// True for Claude Code, which reads the source's rules in place.
    public let readsInPlace: Bool

    public var id: String { provider.rawValue }
    public var name: String { provider.displayName }

    /// The tool's account hue, beside its name.
    public var accountRole: PaletteRole {
        switch provider {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        }
    }

    /// Whether the row is drawn with the attention role down its edge and round it.
    public var needsAttention: Bool { status == .unconfigured }

    /// Whether the row says it gets no work.
    public var getsNoWork: Bool { status == .unconfigured || status == .due }

    /// S-154: where to correct what stopped this tool, or nil when nothing did.
    public var repair: ConfigRepair? {
        switch render {
        case .refused, .failed: return .generatedFiles
        case .written, .notRendered: break
        }
        guard status == .unconfigured || canary.state == .failed else { return nil }
        let reason = self.reason ?? ""
        let cli = ["CLI search path", "could not report its version", "CLI was not found"]
        return cli.contains { reason.contains($0) } ? .cliSearchPath : .rulesSource
    }

    /// S-154: whether its check may run again now. A check runs only on rendered rules, and never
    /// sooner than 30 minutes after the last one started.
    public var rerun: ConfigRerun {
        switch render {
        case .refused, .failed: return .needsRender
        case .notRendered where status == .notRendered: return .needsRender
        case .written, .notRendered: break
        }
        if let wait = canary.untilNextAllowed, wait > 0 { return .cooling(wait) }
        return .allowed
    }
}

/// S-154: the editor that corrects a failed check, which its Repair action opens.
public enum ConfigRepair: String, CaseIterable, Sendable {
    /// The CLI was not found, or could not report its version: the folders searched for it.
    case cliSearchPath
    /// The render could not write the tool's files: the generated targets.
    case generatedFiles
    /// The tool answered its canary wrongly, or not at all: the rules source.
    case rulesSource

    /// The editor's anchor in Configuration.
    public var anchor: String { "config.\(rawValue)" }
    public var titleKey: String { "workspace.config.repair.\(rawValue)" }
}

/// S-154: whether a tool's check may run again now.
public enum ConfigRerun: Equatable, Sendable {
    case allowed
    /// The 30-minute floor holds for this many more seconds.
    case cooling(TimeInterval)
    /// Nothing is rendered for it to check yet: render first.
    case needsRender

    public var allowed: Bool { self == .allowed }
}

/// A config version observed in the monthly metrics, with each account's first-attempt results.
public struct ConfigHistoryRow: Equatable, Sendable, Identifiable {
    public let commit: String
    public let firstSeenAt: Date?
    public let accounts: [AccountResult]

    public var id: String { commit }

    public struct AccountResult: Equatable, Sendable, Identifiable {
        public let provider: Provider
        public let rate: MetricsRatio?
        public let tooFewItems: Bool

        public var id: Provider { provider }
    }
}

/// The source the latest render read, each tool's render and canary, and commit history.
public struct ConfigViewModel: Equatable, Sendable {
    /// Nil before the first render.
    public let source: ConfigSourceRow?
    /// Every tool, `Provider.allCases` order within each status, unconfigured first.
    public let tools: [ConfigToolRow]
    public let history: [ConfigHistoryRow]

    /// - Parameter now: The snapshot's "now". Without one, the latest moment the state records
    ///   (the render, or a canary's start) stands in, so a capture never reads the wall clock.
    public init(config: ConfigState, now: Date? = nil, metrics: MetricsState = MetricsState()) {
        let recorded = [config.render?.renderedAt].compactMap { $0 }
            + config.tools.flatMap { [$0.lastRun, $0.target?.renderedAt].compactMap { $0 } }
        let reference = now ?? recorded.max() ?? Date(timeIntervalSince1970: 0)
        if let render = config.render {
            let state: ConfigSourceRow.State =
                if let commit = render.commit { commit.dirty ? .dirty : .clean } else { .notGit }
            source = ConfigSourceRow(
                path: render.source, commit: render.commit?.sha, state: state,
                age: max(0, reference.timeIntervalSince(render.renderedAt)))
        } else {
            source = nil
        }
        let rows = Provider.allCases.map { provider in
            Self.row(provider, config.tool(provider), now: reference)
        }
        tools = rows.enumerated()
            .sorted { $0.element.status.rank != $1.element.status.rank
                ? $0.element.status.rank < $1.element.status.rank : $0.offset < $1.offset }
            .map(\.element)
        history = Self.history(metrics)
    }

    private static func history(_ metrics: MetricsState) -> [ConfigHistoryRow] {
        let providers = Provider.allCases
        let periods = providers.map { metrics.account($0)?.period(days: MetricsPeriod.month.rawValue) }
        let commits = periods.compactMap { $0 }.flatMap(\.commits)
        let versions = Dictionary(grouping: commits, by: \.commit)
        return versions.map { commit, records in
            ConfigHistoryRow(
                commit: commit,
                firstSeenAt: records.compactMap(\.firstSeenAt).min(),
                accounts: zip(providers, periods).map { provider, period in
                    let figures = period?.commit(commit)
                    return ConfigHistoryRow.AccountResult(
                        provider: provider, rate: figures?.firstAttempt, tooFewItems: figures?.tooFewItems ?? false)
                })
        }.sorted {
            let left = $0.firstSeenAt ?? .distantPast
            let right = $1.firstSeenAt ?? .distantPast
            return left == right ? $0.commit < $1.commit : left > right
        }
    }

    static func row(_ provider: Provider, _ tool: ToolConfig?, now: Date) -> ConfigToolRow {
        guard let tool else {
            return ConfigToolRow(
                provider: provider, status: .notRendered, render: .notRendered,
                canary: ConfigCanaryLine(state: .notRun, sinceLastRun: nil, untilNextAllowed: nil), reason: nil,
                readsInPlace: provider == .claudeCode)
        }
        let render = ConfigRenderLine.parse(tool.target)
        let renderBlocks = render != .written && render != .notRendered
        let canaryState: ConfigCanaryLine.State =
            switch tool.status {
            case _ where tool.lastRun == nil: .notRun
            case .configured: .passed
            case .due: .due
            // A target the render could not write makes the tool unconfigured whatever its canary
            // did; the canary is due once a render writes it.
            case .unconfigured: renderBlocks ? .due : .failed
            }
        let canary = ConfigCanaryLine(
            state: canaryState,
            sinceLastRun: tool.lastRun.map { max(0, now.timeIntervalSince($0)) },
            untilNextAllowed: tool.nextAllowed.map { max(0, $0.timeIntervalSince(now)) })
        let status: ConfigToolStatus =
            switch tool.status {
            case .unconfigured: .unconfigured
            case .due: .due
            case .configured: .configured
            }
        return ConfigToolRow(
            provider: provider, status: status, render: render, canary: canary,
            reason: status == .unconfigured && !renderBlocks ? tool.reason : nil,
            readsInPlace: tool.target?.readsInPlace ?? (provider == .claudeCode))
    }

    /// The row for `provider`.
    public func tool(_ provider: Provider) -> ConfigToolRow? {
        tools.first { $0.provider == provider }
    }

    /// S-154: the tool a selection names, by its name as the Inbox gives it ("Codex") or its key
    /// ("codex"), or nil.
    public static func focus(_ item: String?) -> Provider? {
        guard let item else { return nil }
        return Provider(rawValue: item) ?? Provider.allCases.first { $0.displayName == item }
    }

    /// S-154: how many tools need attention: unconfigured ones, which get no work until fixed.
    public var attention: Int { tools.filter(\.needsAttention).count }
}

/// Strings in the `Config` table, `Resources/Config.xcstrings`.
public enum ConfigStrings {
    public static let table = "Config"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    static func format(_ key: String, _ bundle: Bundle?, _ locale: Locale, _ argument: String) -> String {
        String(format: string(key, bundle: bundle), locale: locale, argument)
    }

    /// Why a target was refused, in lower case: "not written by Croisquessein".
    public static func refusal(_ refusal: RenderRefusal, bundle: Bundle? = nil) -> String {
        switch refusal {
        case .notWrittenByCroisquessein: string("config.render.notWrittenByCroisquessein", bundle: bundle)
        case .notALink: string("config.render.notALink", bundle: bundle)
        }
    }

    /// "Rendered 12 minutes ago", or "Rendered just now" under a minute.
    public static func rendered(age: TimeInterval, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard age >= 60 else { return string("config.rendered.justNow", bundle: bundle) }
        return format("config.rendered", bundle, locale, BoardStrings.duration(age, locale: locale))
    }
}
