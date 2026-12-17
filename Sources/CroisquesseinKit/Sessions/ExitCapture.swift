import Foundation
import os

/// Settings → Runs, the capture part (S-21): where run folders go, how much of the stream's tail
/// to keep, and which commands count as the session's tests and builds.
public struct CaptureSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under, as JSON.
    public static let settingKey = "runs.capture"
    /// SPEC.md names no tail length; Croisquessein's own choice (D-37).
    public static let defaultTailLines = 200
    /// The most lines a tail keeps: what `SessionTranscript` holds.
    public static let maximumTailLines = SessionTranscript.capacity
    /// The reference setup's test, verification and build commands (SLICES.md, S-21), one per
    /// line. They name no path of the maintainer's (D-37).
    public static let defaultTestCommands = "test/run.sh\nverify-app.sh\nbuild-lease.sh"

    /// The runs folder as the user wrote it; `~/` means their home. Empty means the default,
    /// `Runs` inside Croisquessein's Application Support folder.
    public var runsFolder: String
    /// How many of the stream's last lines a capture keeps.
    public var tailLines: Int
    /// Text a shell command must contain to count as a test or build, one pattern per line: its
    /// output is the session's "last test and build output". Blank lines match nothing.
    public var testCommands: String

    public init(
        runsFolder: String = "", tailLines: Int = CaptureSettings.defaultTailLines,
        testCommands: String = CaptureSettings.defaultTestCommands
    ) {
        self.runsFolder = runsFolder
        self.tailLines = tailLines
        self.testCommands = testCommands
    }

    private enum CodingKeys: String, CodingKey {
        case runsFolder, tailLines, testCommands
    }

    /// Settings stored before a field existed read it as its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        runsFolder = try container.decodeIfPresent(String.self, forKey: .runsFolder) ?? ""
        tailLines = try container.decodeIfPresent(Int.self, forKey: .tailLines) ?? Self.defaultTailLines
        testCommands = try container.decodeIfPresent(String.self, forKey: .testCommands) ?? Self.defaultTestCommands
    }

    /// The tail length, kept between 1 and `maximumTailLines`.
    public var tailLength: Int { min(max(1, tailLines), Self.maximumTailLines) }

    /// The runs folder: `runsFolder` with `~` resolved against `home`, or `Runs` in `support`
    /// (Croisquessein's Application Support folder) when it is empty.
    public func runsRoot(support: URL, home: URL) -> URL {
        let text = runsFolder.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return support.appendingPathComponent("Runs", isDirectory: true) }
        if text == "~" { return home }
        if text.hasPrefix("~/") { return home.appendingPathComponent(String(text.dropFirst(2)), isDirectory: true) }
        return URL(fileURLWithPath: text, isDirectory: true)
    }

    /// The patterns in `testCommands`: each line, trimmed, blank lines dropped.
    public var testCommandPatterns: [String] {
        testCommands.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Whether `command` contains one of the patterns.
    public func isTestCommand(_ command: String) -> Bool {
        testCommandPatterns.contains { command.contains($0) }
    }
}

/// The last lines a CLI printed, exactly as printed, oldest first: the stream's tail. It keeps at
/// most `capacity` lines, so a long session holds no more than a tail needs.
public final class SessionTranscript: Sendable {
    /// The most lines kept.
    public static let capacity = 2000
    private let state = OSAllocatedUnfairLock(initialState: [String]())

    public init() {}

    public func append(_ line: String) {
        state.withLock { lines in
            lines.append(line)
            if lines.count > Self.capacity { lines.removeFirst(lines.count - Self.capacity) }
        }
    }

    public var lines: [String] { state.withLock { $0 } }
}

/// Captures everything a session leaves when its CLI exits (SPEC.md, Execution → Capture on
/// exit): exit class, receipt and its traps, diffstat, the stream's tail, the last test and build
/// output, tokens, duration, account and config commit. It stores the record and writes the same
/// values to the run folder. A session that crashed is captured the same way, with whatever it
/// printed before it ended. A session a runaway monitor watched (S-23) also keeps the lease use
/// its checks saw and the rule that stopped it.
public struct ExitCapture: Sendable {
    public let git: Git
    public let store: Store
    public let clock: any CroisquesseinClock
    public let settings: CaptureSettings
    public let runFolder: RunFolder
    private let sizingItem: QueueItem?
    var runningLease: ItemLease?
    var delivery: StageDelivery?

    public init(
        git: Git, store: Store, clock: any CroisquesseinClock, settings: CaptureSettings, runFolder: RunFolder,
        sizingItem: QueueItem? = nil
    ) {
        self.git = git
        self.store = store
        self.clock = clock
        self.settings = settings
        self.runFolder = runFolder
        self.sizingItem = sizingItem
    }

    func refreshProcessIdentity(_ session: AgentSession) async {
        guard let runningLease, let current = session.processIdentity?.refreshedWhileOwned() else { return }
        do {
            try await store.refreshRunningExecutable(current, lease: runningLease)
        } catch {
            NSLog("Croisquessein could not refresh the process identity for %@: %@", session.item, String(describing: error))
        }
    }

    /// Captures a session that has exited. `events` is every event it gave, ending with `.exit`;
    /// `lines` what it printed (its transcript); `exit` its class as its adapter read it. The
    /// worktree is snapshotted first (a no-op when S-20's exit snapshot already holds it), so the
    /// diffstat runs from `baseCommit` to exactly what the session left, untracked files included.
    /// The record's end is the clock's time now. `lease` and `runaway` are what a runaway monitor
    /// saw (S-23): the strongest lease use and the rule that stopped the session; `tokenChecks` its
    /// token total at each check (B-25), kept only when there was one.
    public func capture(
        item: String, account: Provider, worktree: URL, baseCommit: String?, events: [SessionEvent], lines: [String],
        exit: ExitClass, startedAt: Date, lease: LeaseRecord? = nil, runaway: RunawayStop? = nil,
        tokenChecks: [TokenCheck] = []
    ) async throws -> SessionRecord {
        let endedAt = clock.now
        let summary = Self.summarize(events: events, lines: lines, settings: settings)
        let config = try await store.configState()
        let improvementSettings = try await store.improvementSettings()
        let refusedPush = RefusedPush.detect(events: events, worktree: worktree, settings: improvementSettings.refusedPush)
        var record = SessionRecord(
            item: item, account: account, session: summary.session, startedAt: startedAt, endedAt: endedAt,
            exit: exit, receipt: summary.receipt, traps: summary.receipt.map(Self.traps) ?? "",
            worktree: worktree.path, baseCommit: baseCommit, tail: summary.tail,
            lastOutput: summary.lastOutput, tokens: summary.tokens,
            configCommit: config.tool(account)?.target?.commit ?? config.render?.commit, lease: lease,
            runaway: runaway, toolCalls: summary.toolCalls, refusedPush: refusedPush,
            tokenChecks: tokenChecks.isEmpty ? nil : tokenChecks)
        for case .usage(let usage) in events { record.attemptUsage = usage }
        let observedUsage = events.contains { if case .tokens = $0 { true } else { false } }
        let identity: AttemptIdentity
        if let runningLease {
            identity = try await store.checkpoint(record, lease: runningLease, observedUsage: observedUsage)
        } else {
            // Direct fixture captures do not dispatch through a service lease.
            identity = try await store.attemptIdentity(
                repository: sizingItem?.repository, item: item, run: runFolder.url.lastPathComponent,
                account: account, row: sizingItem)
        }
        (record.diffstat, record.snapshot, record.checkpointHead) = await checkpoint(
            item: item, worktree: worktree, base: baseCommit, prepared: identity.stage == "implement")
        // Read back as written, so the returned, stored and filed records are the same value.
        let written = try SessionRecord.decoded(try runFolder.write(record).encoded())
        try await store.finishCapture(
            written, identity: identity, observedUsage: observedUsage, sizingItem: sizingItem,
            leaseUpdate: runningLease.map(SessionLeaseUpdate.captured), delivered: await delivery?.result == .confirmed)
        return written
    }

    /// Captures `session` once it has exited: reads its events to the end, classifies them with
    /// `adapter`, and captures the result.
    public func capture(
        _ session: AgentSession, adapter: any AgentAdapter, worktree: URL, baseCommit: String?, startedAt: Date,
        stopRequested: Bool = false
    ) async throws -> SessionRecord {
        let events = await session.allEvents()
        return try await capture(
            item: session.item, account: adapter.provider, worktree: worktree, baseCommit: baseCommit, events: events,
            lines: session.transcript?.lines ?? [], exit: adapter.classifyExit(events, stopRequested: stopRequested),
            startedAt: startedAt)
    }

    // MARK: - From the events

    /// What the events and lines alone give.
    public struct Summary: Equatable, Sendable {
        public var session: String?
        public var receipt: String?
        public var tail: [String]
        public var lastOutput: CapturedOutput?
        public var tokens: TokenCounts
        /// Every tool call the events hold (S-60).
        public var toolCalls: Int = 0
    }

    /// The CLI's session id, the receipt (the last message), the tail of `lines`, the output of the
    /// last tool call whose command `settings` counts as a test or build, and every token report
    /// summed by kind, and how many tool calls it made.
    public static func summarize(events: [SessionEvent], lines: [String], settings: CaptureSettings) -> Summary {
        var session: String?
        var receipt: String?
        var tokens = TokenCounts.zero
        var commands: [String: String] = [:]
        var lastOutput: CapturedOutput?
        var toolCalls = 0
        for event in events {
            switch event {
            case .started(let id, _): session = session ?? id
            case .message(let text): receipt = text
            case .tokens(let counts): tokens = tokens + counts
            case .toolCall(let id, _, let arguments):
                toolCalls += 1
                if let command = command(in: arguments), settings.isTestCommand(command) { commands[id] = command }
            case .toolResult(let id, let isError, let output):
                if let command = commands[id] {
                    lastOutput = CapturedOutput(command: command, output: output ?? "", isError: isError)
                }
            default: break
            }
        }
        return Summary(
            session: session, receipt: receipt, tail: Array(lines.suffix(settings.tailLength)),
            lastOutput: lastOutput, tokens: tokens, toolCalls: toolCalls)
    }

    /// The shell command a tool call ran: its arguments' `command` field, as both CLIs give it
    /// (Claude Code's `Bash`, Codex's `command`). Nil for a tool call that ran none.
    static func command(in arguments: String) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] else {
            return nil
        }
        return object["command"] as? String
    }

    /// The receipt's traps section, verbatim: the first Markdown heading whose text contains
    /// "Traps" (any case), and every line after it up to the next heading of the same or a higher
    /// level, with trailing blank lines dropped. Empty when the receipt has no such heading.
    public static func traps(in receipt: String) -> String {
        let lines = receipt.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { heading($0).map { $0.text.localizedCaseInsensitiveContains("traps") } ?? false }),
              let level = heading(lines[start])?.level
        else { return "" }
        var end = lines.index(after: start)
        while end < lines.endIndex {
            if let next = heading(lines[end]), next.level <= level { break }
            end += 1
        }
        var section = Array(lines[start..<end])
        while let last = section.last, last.trimmingCharacters(in: .whitespaces).isEmpty { section.removeLast() }
        return section.joined(separator: "\n")
    }

    /// An ATX heading's level and text: `## Traps` is level 2, text `Traps`.
    static func heading(_ line: String) -> (level: Int, text: String)? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3 else { return nil }
        let hashes = trimmed.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count) else { return nil }
        let rest = trimmed.dropFirst(hashes.count)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        return (hashes.count, rest.trimmingCharacters(in: .whitespaces))
    }

    // MARK: - From the worktree

    /// `git diff --stat` from `base` (the worktree's `HEAD` when nil) to the worktree's content
    /// now. The worktree is snapshotted first, so the content is the snapshot ref's tree, or its
    /// `HEAD` when nothing differs from it. Empty when the folder is not a git worktree.
    private func checkpoint(
        item: String, worktree: URL, base: String?, prepared: Bool
    ) async -> (String, String?, String?) {
        let snapshotter = Snapshotter(git: git, clock: clock)
        do {
            _ = try await snapshotter.snapshot(item, worktree: worktree, reason: .exit)
            let head = try await git.commit("HEAD", in: worktree)
            var snapshot = try await snapshotter.latest(item, in: worktree)
            // A clean implementation may have committed everything before the first snapshot.
            if prepared, snapshot == nil, let head {
                try await git.run(["update-ref", Snapshotter.ref(for: item), head, ""], in: worktree)
                snapshot = head
            }
            guard let tip = snapshot ?? head, let from = base ?? head else { return ("", nil, nil) }
            // Keep full paths for code-health effect checks. Git's default stat width elides long paths.
            let stat = try await git.run(
                ["-c", "core.quotePath=false", "diff", "--stat=4096,4096", "--no-color", from, tip],
                in: worktree).joined(separator: "\n")
            return (stat, snapshot, head)
        } catch {
            return ("", nil, nil)
        }
    }
}

// MARK: - Store

extension Store {
    /// Settings → Runs' capture settings, or the defaults until the user sets them.
    public func captureSettings() throws -> CaptureSettings {
        guard let text = try setting(CaptureSettings.settingKey) else { return CaptureSettings() }
        return try JSONDecoder().decode(CaptureSettings.self, from: Data(text.utf8))
    }

    public func setCaptureSettings(_ settings: CaptureSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: CaptureSettings.settingKey)
    }
}
