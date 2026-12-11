import AppKit
import CroisquesseinKit
import Foundation

/// What the Sessions view asks of the engine. The window passes it in; a capture and a window with
/// no background service pass none, and Stop cleanly is drawn but cannot be pressed
/// ([D-35](DECISIONS.md)).
public protocol SessionActions: Sendable {
    /// Stops the item's live session cleanly: S-18's clean stop, through its account's adapter.
    func stopCleanly(item: String, provider: Provider) async
}

/// The stop on the engine's own parts: the live session for an item and its account's adapter,
/// whose `stop` is S-18's `CleanStop` with that adapter's grace period and verification stop. An
/// item with no live session, or an account with no adapter, is left alone.
public struct SessionEngineActions: SessionActions {
    public let session: @Sendable (String) async -> AgentSession?
    public let adapter: @Sendable (Provider) -> (any AgentAdapter)?

    public init(
        session: @escaping @Sendable (String) async -> AgentSession?,
        adapter: @escaping @Sendable (Provider) -> (any AgentAdapter)?
    ) {
        self.session = session
        self.adapter = adapter
    }

    public func stopCleanly(item: String, provider: Provider) async {
        guard let session = await session(item), let adapter = adapter(provider) else { return }
        await adapter.stop(session)
    }
}

/// Reveals a session's worktree. Injected, so a test never opens Finder.
public protocol WorktreeOpener: Sendable {
    func open(_ folder: URL)
}

/// Selects the worktree folder in a Finder window.
public struct FinderWorktreeOpener: WorktreeOpener {
    public init() {}

    public func open(_ folder: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}

/// A state the Sessions view draws: a palette role, an SF Symbol and a word in the `Sessions`
/// table. Never colour alone: every row shows all three.
public struct SessionMarkStyle: Equatable, Sendable {
    public let role: PaletteRole
    public let symbol: String
    public let wordKey: String

    public var word: String { word(bundle: nil) }

    public func word(bundle: Bundle?) -> String {
        SessionsStrings.string(wordKey, bundle: bundle)
    }
}

extension LiveSession.Status {
    /// Running in the running role; stopped waits for a human to start it again; parked in the
    /// failed role as on the board; finished calm in `textSecondary`.
    public var mark: SessionMarkStyle {
        switch self {
        case .running:
            SessionMarkStyle(role: StatusRole.running.role, symbol: StatusRole.running.symbol, wordKey: "sessions.status.running")
        case .stopped: SessionMarkStyle(role: StatusRole.waiting.role, symbol: "stop.circle.fill", wordKey: "sessions.status.stopped")
        case .parked: SessionMarkStyle(role: StatusRole.failed.role, symbol: "parkingsign.circle.fill", wordKey: "sessions.status.parked")
        case .finished: SessionMarkStyle(role: Palette.textSecondary, symbol: "flag.checkered", wordKey: "sessions.status.finished")
        }
    }
}

extension SessionLease {
    /// Holding in the running role, waiting in the waiting role, none in `textSecondary`.
    public var mark: SessionMarkStyle {
        switch state {
        case .holding: SessionMarkStyle(role: StatusRole.running.role, symbol: "lock.fill", wordKey: "sessions.lease.holding")
        case .waiting: SessionMarkStyle(role: StatusRole.waiting.role, symbol: StatusRole.waiting.symbol, wordKey: "sessions.lease.waiting")
        case .none: SessionMarkStyle(role: Palette.textSecondary, symbol: "lock.open", wordKey: "sessions.lease.none")
        }
    }

    /// "Waiting for the build lease", "Holding the build lease", "No lease".
    public func text(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        switch state {
        case .none: SessionsStrings.string("sessions.lease.none", bundle: bundle)
        case .holding, .waiting:
            if let kind, !kind.isEmpty {
                String(format: SessionsStrings.string(mark.wordKey, bundle: bundle), locale: locale, kind)
            } else {
                SessionsStrings.string("\(mark.wordKey).unnamed", bundle: bundle)
            }
        }
    }
}

/// One session as the Sessions view draws it.
public struct SessionRowModel: Identifiable, Equatable, Sendable {
    /// The row's place in the list with its item, since a resumed item has more than one session.
    public let id: String
    public let item: String
    public let provider: Provider
    public let status: LiveSession.Status
    /// Seconds from the start to the end, or to the snapshot's "now" while running. Nil when the
    /// start is not recorded.
    public let elapsed: TimeInterval?
    public let tokens: Int?
    public let diffstat: SessionDiffstat?
    public let lease: SessionLease
    /// The tail's last lines, at most the model's `tailLines`, oldest first.
    public let tail: [String]
    public let worktree: URL?
    /// The hand-off this session is part of (S-38), or nil.
    public let handoff: SessionHandoff?

    public var name: String { provider.displayName }

    /// The account as the row names it: "Handing off to Codex" while the item travels, else the
    /// account it runs on, which is the new one once a hand-off has arrived (S-38).
    public func accountText(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let handoff, handoff.state == .travelling else { return name }
        return String(format: SessionsStrings.string("sessions.handoff.to", bundle: bundle), locale: locale,
                      handoff.to.displayName)
    }

    /// The account's hue, which the row wears down its edge and on its mark.
    public var hue: PaletteRole {
        switch provider {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        }
    }

    /// Whether the mark breathes: only while the session runs and is not held waiting for a lease,
    /// so a still mark is a true statement (SLICES.md, S-35).
    public var breathes: Bool { status == .running && lease.state != .waiting }

    /// Whether Stop cleanly applies: only a running session has a process to stop.
    public var canStop: Bool { status == .running }

    /// "48 minutes", "Under a minute" or "Not recorded".
    public func elapsedText(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let elapsed else { return SessionsStrings.string("sessions.unknown", bundle: bundle) }
        guard elapsed >= 60 else { return SessionsStrings.string("sessions.elapsed.underMinute", bundle: bundle) }
        return BoardStrings.duration(elapsed, locale: locale)
    }

    /// "182,340" in the locale's own grouping, or "Not recorded".
    public func tokensText(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let tokens else { return SessionsStrings.string("sessions.unknown", bundle: bundle) }
        return tokens.formatted(.number.locale(locale))
    }

    /// "4 files", with each locale's plurals; "No changes" for none; "Not recorded" when unread.
    public func filesText(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let diffstat else { return SessionsStrings.string("sessions.unknown", bundle: bundle) }
        guard diffstat.files > 0 else { return SessionsStrings.string("sessions.changes.none", bundle: bundle) }
        return String(format: SessionsStrings.string("sessions.changes.files", bundle: bundle), locale: locale, diffstat.files)
    }

    /// "+156 −12", or nil when there is nothing to count.
    public var linesText: String? {
        guard let diffstat, diffstat.files > 0 else { return nil }
        return "+\(diffstat.insertions) \u{2212}\(diffstat.deletions)"
    }
}

/// The Sessions view, composed from `SessionsState` alone: one row per session in the engine's
/// order, newest first.
public struct SessionsViewModel: Equatable, Sendable {
    /// How many of the tail's last lines a row shows: short, as SPEC.md's Sessions row asks.
    public static let defaultTailLines = 3

    public let rows: [SessionRowModel]
    public let tailLines: Int

    /// - Parameters:
    ///   - now: The snapshot's "now". Without one, the latest moment the sessions record stands in,
    ///     so a capture never reads the wall clock.
    ///   - tailLines: The most tail lines a row shows, at least 1.
    public init(sessions: SessionsState, now: Date? = nil, tailLines: Int = SessionsViewModel.defaultTailLines) {
        let lines = max(1, tailLines)
        let recorded = sessions.sessions.flatMap { [$0.startedAt, $0.endedAt].compactMap { $0 } }
        let reference = now ?? recorded.max() ?? Date(timeIntervalSince1970: 0)
        self.tailLines = lines
        rows = sessions.sessions.enumerated().map { index, session in
            let end = session.status == .running ? reference : (session.endedAt ?? reference)
            // S-38: an arrived hand-off names the new account; a failed one parks the item.
            let handoff = session.handoff
            return SessionRowModel(
                id: "\(index)-\(session.item)", item: session.item,
                provider: handoff?.state == .arrived ? handoff?.to ?? session.provider : session.provider,
                status: handoff?.state == .failed ? .parked : session.status, elapsed: session.startedAt.map { max(0, end.timeIntervalSince($0)) },
                tokens: session.tokens, diffstat: session.diffstat, lease: session.lease,
                tail: Array(session.tail.suffix(lines)),
                worktree: session.worktree.map { URL(fileURLWithPath: $0, isDirectory: true) }, handoff: handoff)
        }
    }

    /// How many sessions are running.
    public var runningCount: Int { rows.filter { $0.status == .running }.count }

    /// The first row for `item`.
    public func row(_ item: String) -> SessionRowModel? {
        rows.first { $0.item == item }
    }

    /// Stops `row`'s session through `actions`, once. A row that is not running is left alone.
    public static func stop(_ row: SessionRowModel, with actions: any SessionActions) async {
        guard row.canStop else { return }
        await actions.stopCleanly(item: row.item, provider: row.provider)
    }

    /// Reveals `row`'s worktree through `opener`. A row with no worktree recorded does nothing.
    public static func openWorktree(_ row: SessionRowModel, with opener: any WorktreeOpener) {
        guard let worktree = row.worktree else { return }
        opener.open(worktree)
    }
}

/// Strings in the `Sessions` table, `Resources/Sessions.xcstrings`.
public enum SessionsStrings {
    public static let table = "Sessions"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "2 running", with each locale's plurals.
    public static func runningCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("sessions.count.running", bundle: bundle), locale: locale, count)
    }
}
