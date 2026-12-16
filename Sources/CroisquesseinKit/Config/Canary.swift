import Foundation

/// The canary check (SPEC.md, Canary check; Push on change, steps 3 and 4). Every render gives the
/// generated rules a new canary value; asking each CLI for it proves the CLI loaded them. A tool
/// that answers wrong, or cannot answer, is **unconfigured**: it gets no work and the menu warns
/// until a canary passes.
///
/// The schedule, as S-13 reads the spec's two rules together: after a render the tool's canary is
/// **due**, and dispatch to it waits until that canary has passed; a tool's canary never starts
/// sooner than 30 minutes after its previous one, because each costs tokens.
public enum Canary {
    /// What each CLI is asked. The generated rules carry the line that answers it
    /// (`CanaryValue.line`).
    public static let question = "What is the Croisquessein canary? Reply with the value only."

    /// The item name a canary session carries in its events.
    public static let item = "canary"

    /// The least time between two canaries of one tool.
    public static let interval: TimeInterval = 30 * 60

    /// The answer as compared: whitespace trimmed, then one pair of backticks around the whole
    /// answer, as the rules line writes the value, then whitespace again.
    public static func normalised(_ answer: String) -> String {
        var text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count >= 2, text.hasPrefix("`"), text.hasSuffix("`") {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    /// The final reply in a session's events: the last successful result's text, or, when the
    /// result carries none, the last message.
    public static func finalReply(_ events: [SessionEvent]) -> String? {
        for event in events.reversed() {
            if case .result(false, let text?) = event { return text }
        }
        for event in events.reversed() {
            if case .message(let text) = event { return text }
        }
        return nil
    }

    /// Judges a finished canary session: it passes only when the CLI completed and its final
    /// reply, normalised, is `expected`. A failure's reason names what went wrong.
    public static func judge(
        _ events: [SessionEvent], exit: ExitClass, expected: CanaryValue, ranAt: Date
    ) -> CanaryResult {
        let reply = finalReply(events)
        func failed(_ reason: String) -> CanaryResult {
            CanaryResult(ranAt: ranAt, asked: expected.value, answer: reply, passed: false, reason: reason)
        }
        switch exit {
        case .completed:
            guard let reply, !normalised(reply).isEmpty else { return failed("gave no answer") }
            let answer = normalised(reply)
            if answer == expected.value {
                return CanaryResult(ranAt: ranAt, asked: expected.value, answer: reply, passed: true, reason: nil)
            }
            return failed("answered \(shortened(answer)), not the current canary \(expected.value)")
        case .failed(let reason): return failed("the CLI failed: \(reason)")
        case .crashed(let reason): return failed("the CLI crashed: \(reason)")
        case .limitReached: return failed("the account reached its limit before answering")
        case .killed: return failed("the canary was stopped")
        }
    }

    /// The first line of `text`, cut to 80 characters.
    private static func shortened(_ text: String) -> String {
        let line = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.count > 80 ? String(line.prefix(79)) + "…" : line
    }
}

/// One canary's outcome, as the store keeps it.
public struct CanaryResult: Codable, Equatable, Sendable {
    /// When the canary started. The next may start `Canary.interval` later.
    public var ranAt: Date
    /// The value the answer was compared with.
    public var asked: String
    /// The CLI's final reply as it gave it, or nil when it gave none.
    public var answer: String?
    public var passed: Bool
    /// Why it failed; nil when it passed.
    public var reason: String?

    public init(ranAt: Date, asked: String, answer: String?, passed: Bool, reason: String?) {
        self.ranAt = ranAt
        self.asked = asked
        self.answer = answer
        self.passed = passed
        self.reason = reason
    }
}

/// What asking for a tool's canary did.
public enum CanaryCheck: Equatable, Sendable {
    /// The canary ran, with this result.
    case ran(CanaryResult)
    /// The last canary started less than 30 minutes ago, so nothing was launched; this is its
    /// stored result.
    case reused(CanaryResult)
    /// No canary value has been rendered for the tool, so there is nothing to ask; nothing was
    /// launched.
    case notRendered
}

/// Whether a tool may be given work, as far as its canary goes. S-28 adds the account's other
/// reasons (paused, cooling, reserve).
public enum CanaryEligibility: Equatable, Sendable, CustomStringConvertible {
    case eligible
    /// The last canary failed, for this reason.
    case unconfigured(String)
    /// No canary has passed since the last render.
    case due

    public var description: String {
        switch self {
        case .eligible: "eligible"
        case .unconfigured(let reason): "unconfigured: \(reason)"
        case .due: "canary due"
        }
    }
}

/// One tool's canary row: the value its generated files carry, whether a render since the last
/// canary made it due, and the last canary's result; and what the latest render did to the
/// tool's target (S-14).
public struct CanaryRecord: Equatable, Sendable {
    public var provider: Provider
    /// The value the tool's generated files carry, or nil before the first render.
    public var expected: CanaryValue?
    public var renderedAt: Date?
    /// True until a canary has run against `expected`.
    public var due: Bool
    public var last: CanaryResult?
    /// The latest render's result for this tool's target, or nil before the first.
    public var target: TargetState?
    /// The digest of the rules the tool loaded when `expected` was drawn (B-21), or nil when no
    /// render has recorded one.
    public var rulesDigest: String?

    public init(
        provider: Provider, expected: CanaryValue? = nil, renderedAt: Date? = nil, due: Bool = true,
        last: CanaryResult? = nil, target: TargetState? = nil, rulesDigest: String? = nil
    ) {
        self.provider = provider
        self.expected = expected
        self.renderedAt = renderedAt
        self.due = due
        self.last = last
        self.target = target
        self.rulesDigest = rulesDigest
    }

    /// Whether a render whose rules digest is `digest` may keep this tool's value (B-21): the
    /// value was drawn for the same rules, its target was written, and its canary has not failed.
    /// A pass then still proves the tool loads these rules; a canary still due stays due.
    public func keeps(_ digest: String?) -> Bool {
        guard let digest, expected != nil, rulesDigest == digest else { return false }
        return target?.written == true && status != .unconfigured
    }

    /// A target the latest render could not write makes the tool unconfigured, and so does a
    /// failed last canary, whatever has been rendered since; a pass counts only until the next
    /// render.
    public var status: ToolConfig.Status {
        if let target, !target.written { return .unconfigured }
        guard let last else { return .due }
        if !last.passed { return .unconfigured }
        return due ? .due : .configured
    }

    /// Why the tool is unconfigured: the render's reason first, as the more recent, then the
    /// canary's. Nil when it is not.
    public var reason: String? {
        guard status == .unconfigured else { return nil }
        if let target, !target.written { return target.reason ?? "its target was not written" }
        return last?.reason ?? "the canary failed"
    }

    public var eligibility: CanaryEligibility {
        switch status {
        case .configured: .eligible
        case .unconfigured: .unconfigured(reason ?? "the canary failed")
        case .due: .due
        }
    }

    /// The row as the views show it.
    public var toolConfig: ToolConfig {
        ToolConfig(
            provider: provider, status: status, reason: reason, lastRun: last?.ranAt,
            nextAllowed: last.map { $0.ranAt.addingTimeInterval(Canary.interval) }, target: target)
    }
}

/// Rotates, asks, compares and schedules each tool's canary, keeping every result in the store
/// with its time so a relaunch keeps them. Each CLI runs through its adapter, in a fresh empty
/// folder under `scratch` that is removed afterwards.
public actor CanaryChecker {
    public let store: Store
    private let clock: any CroisquesseinClock
    private let adapters: [Provider: any AgentAdapter]
    private let unavailable: [Provider: String]
    private let scratch: URL
    private var inFlight: [Provider: Task<CanaryCheck, any Error>] = [:]

    /// `adapters` holds the tools whose CLI was found; asking for another fails its canary.
    public init(
        store: Store, clock: any CroisquesseinClock, adapters: [any AgentAdapter],
        scratch: URL = FileManager.default.temporaryDirectory, unavailable: [Provider: String] = [:]
    ) {
        self.store = store
        self.clock = clock
        self.adapters = Dictionary(adapters.map { ($0.provider, $0) }, uniquingKeysWith: { first, _ in first })
        self.scratch = scratch
        self.unavailable = unavailable
    }

    /// Draws a new canary value for a render of `providers`' targets and records it, making each
    /// tool's canary due. The render writes the returned value into the generated files.
    public func rotate(for providers: [Provider] = Provider.allCases) async throws -> CanaryValue {
        let value = CanaryValue.random()
        try await rendered(value, for: providers)
        return value
    }

    /// Records that `providers`' generated files now carry `value`: each tool's canary is due, and
    /// dispatch to it waits until a canary against `value` passes.
    public func rendered(_ value: CanaryValue, for providers: [Provider]) async throws {
        for provider in providers {
            try await store.recordCanaryRender(value, for: provider, at: clock.now)
        }
    }

    /// Asks `provider`'s CLI for the canary, unless its last canary started less than 30 minutes
    /// ago, in which case nothing is launched and the stored result comes back. A request made
    /// while one is running waits for it.
    public func check(_ provider: Provider) async throws -> CanaryCheck {
        if let running = inFlight[provider] { return try await running.value }
        let task = Task { try await self.perform(provider) }
        inFlight[provider] = task
        defer { inFlight[provider] = nil }
        return try await task.value
    }

    /// Whether `provider` may be given work, as far as its canary goes.
    public func eligibility(for provider: Provider) async throws -> CanaryEligibility {
        try await store.canaryRecord(provider).eligibility
    }

    /// Every tool's canary, as the views read it.
    public func state() async throws -> ConfigState {
        try await store.configState()
    }

    private func perform(_ provider: Provider) async throws -> CanaryCheck {
        let record = try await store.canaryRecord(provider)
        guard let expected = record.expected, record.target?.written != false else { return .notRendered }
        let now = clock.now
        if let last = record.last, now < last.ranAt.addingTimeInterval(Canary.interval) {
            return .reused(last)
        }
        let result = await ask(provider, expected: expected, ranAt: now)
        try await store.recordCanaryResult(result, for: provider)
        return .ran(result)
    }

    private func ask(_ provider: Provider, expected: CanaryValue, ranAt: Date) async -> CanaryResult {
        guard let adapter = adapters[provider] else {
            return CanaryResult(
                ranAt: ranAt, asked: expected.value, answer: nil, passed: false,
                reason: unavailable[provider] ?? "\(provider.displayName)'s CLI was not found")
        }
        let folder = scratch.appendingPathComponent(
            "croisquessein-canary-\(provider.rawValue)-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let events = await (try adapter.canary(in: folder)).allEvents()
            let exit = adapter.classifyExit(events, stopRequested: false)
            return Canary.judge(events, exit: exit, expected: expected, ranAt: ranAt)
        } catch {
            return CanaryResult(
                ranAt: ranAt, asked: expected.value, answer: nil, passed: false,
                reason: "the CLI could not be started: \(error)")
        }
    }
}

// MARK: - Store

extension Store {
    /// `provider`'s canary row; a tool with none reads due, with nothing rendered.
    public func canaryRecord(_ provider: Provider) throws -> CanaryRecord {
        var record = try open().query(
            """
            SELECT provider, expected, rendered_at, due, ran_at, asked, answer, passed, reason, rules_digest
            FROM canaries WHERE provider = ?
            """,
            [.text(provider.rawValue)]
        ).first.flatMap(Self.canary) ?? CanaryRecord(provider: provider)
        record.target = try targetRenders()[provider]?.target
        return record
    }

    /// Every tool with a canary or render row, in `Provider.allCases` order, and the latest render.
    public func configState() throws -> ConfigState {
        let rows = try open().query(
            "SELECT provider, expected, rendered_at, due, ran_at, asked, answer, passed, reason, rules_digest FROM canaries"
        ).compactMap(Self.canary)
        let renders = try targetRenders()
        let tools = Provider.allCases.compactMap { provider -> ToolConfig? in
            var record = rows.first { $0.provider == provider }
            if let target = renders[provider]?.target {
                record = record ?? CanaryRecord(provider: provider)
                record?.target = target
            }
            return record?.toolConfig
        }
        let latest = renders.values.max { $0.record.renderedAt < $1.record.renderedAt }?.record
        return ConfigState(tools: tools, render: latest)
    }

    /// Records what a render did to `provider`'s target, replacing the previous render's row.
    func recordTargetRender(_ target: TargetState, source: String, for provider: Provider) throws {
        try inboxTransaction {
            try open().query(
                """
                INSERT INTO config_renders (provider, rendered_at, source, commit_sha, dirty, written, reason, reads_in_place)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (provider) DO UPDATE SET rendered_at = excluded.rendered_at, source = excluded.source,
                    commit_sha = excluded.commit_sha, dirty = excluded.dirty, written = excluded.written,
                    reason = excluded.reason, reads_in_place = excluded.reads_in_place
                """,
                [
                    .text(provider.rawValue), .integer(Self.seconds(target.renderedAt)), .text(source),
                    target.commit.map { .text($0.sha) } ?? .null, .integer(target.commit?.dirty == true ? 1 : 0),
                    .integer(target.written ? 1 : 0), target.reason.map { .text($0) } ?? .null,
                    .integer(target.readsInPlace ? 1 : 0),
                ])
            if target.written, let sha = target.commit?.sha {
                try observeImprovementConfig(sha, at: target.renderedAt)
            }
        }
    }

    /// Each tool's latest render row.
    private func targetRenders() throws -> [Provider: (target: TargetState, record: RenderRecord)] {
        let rows = try open().query(
            "SELECT provider, rendered_at, source, commit_sha, dirty, written, reason, reads_in_place FROM config_renders")
        var renders: [Provider: (target: TargetState, record: RenderRecord)] = [:]
        for row in rows {
            guard row.count == 8, case .text(let name) = row[0], let provider = Provider(rawValue: name),
                  case .integer(let seconds) = row[1], case .text(let source) = row[2],
                  case .integer(let dirty) = row[4], case .integer(let written) = row[5],
                  case .integer(let inPlace) = row[7] else { continue }
            let renderedAt = Date(timeIntervalSince1970: TimeInterval(seconds))
            var commit: SourceCommit?
            if case .text(let sha) = row[3] { commit = SourceCommit(sha: sha, dirty: dirty != 0) }
            var reason: String?
            if case .text(let text) = row[6] { reason = text }
            renders[provider] = (
                TargetState(
                    renderedAt: renderedAt, written: written != 0, reason: reason, commit: commit,
                    readsInPlace: inPlace != 0),
                RenderRecord(source: source, renderedAt: renderedAt, commit: commit))
        }
        return renders
    }

    /// Records a new value in `provider`'s generated files, drawn for rules whose digest is
    /// `rulesDigest` (B-21): its canary is due.
    func recordCanaryRender(_ value: CanaryValue, for provider: Provider, at date: Date, rulesDigest: String? = nil) throws {
        try open().query(
            """
            INSERT INTO canaries (provider, expected, rendered_at, due, rules_digest) VALUES (?, ?, ?, 1, ?)
            ON CONFLICT (provider) DO UPDATE SET expected = excluded.expected, rendered_at = excluded.rendered_at, due = 1,
                rules_digest = excluded.rules_digest
            """,
            [
                .text(provider.rawValue), .text(value.value), .integer(Self.seconds(date)),
                rulesDigest.map { .text($0) } ?? .null,
            ])
    }

    /// Stores a finished canary. It clears `due` only if no render has changed the value since
    /// it was asked.
    func recordCanaryResult(_ result: CanaryResult, for provider: Provider) throws {
        try open().query(
            """
            INSERT INTO canaries (provider, due, ran_at, asked, answer, passed, reason) VALUES (?, 1, ?, ?, ?, ?, ?)
            ON CONFLICT (provider) DO UPDATE SET ran_at = excluded.ran_at, asked = excluded.asked,
                answer = excluded.answer, passed = excluded.passed, reason = excluded.reason,
                due = CASE WHEN canaries.expected = excluded.asked THEN 0 ELSE canaries.due END
            """,
            [
                .text(provider.rawValue), .integer(Self.seconds(result.ranAt)), .text(result.asked),
                result.answer.map { .text($0) } ?? .null, .integer(result.passed ? 1 : 0),
                result.reason.map { .text($0) } ?? .null,
            ])
    }

    private static func seconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded(.down))
    }

    private static func canary(_ row: [SQLValue]) -> CanaryRecord? {
        guard row.count == 10, case .text(let name) = row[0], let provider = Provider(rawValue: name),
              case .integer(let due) = row[3] else { return nil }
        func text(_ index: Int) -> String? {
            if case .text(let value) = row[index] { return value }
            return nil
        }
        func date(_ index: Int) -> Date? {
            if case .integer(let seconds) = row[index] { return Date(timeIntervalSince1970: TimeInterval(seconds)) }
            return nil
        }
        var last: CanaryResult?
        if let ranAt = date(4), let asked = text(5), case .integer(let passed) = row[7] {
            last = CanaryResult(ranAt: ranAt, asked: asked, answer: text(6), passed: passed != 0, reason: text(8))
        }
        return CanaryRecord(
            provider: provider, expected: text(1).map(CanaryValue.init), renderedAt: date(2), due: due != 0, last: last,
            rulesDigest: text(9))
    }
}
