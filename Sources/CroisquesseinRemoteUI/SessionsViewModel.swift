import CroisquesseinRemote
import Foundation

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

extension RemoteSessionsState.Status {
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

extension RemoteSessionsState.Lease {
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

extension RemoteSessionsState.Account {
    /// The account's hue, which a session row wears down its edge and on its mark.
    public var hue: PaletteRole {
        switch self {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        }
    }
}

/// One session as the Sessions view draws it, on the Studio's Mac or on a remote client. A remote
/// row has no output tail and no worktree.
public struct SessionRowModel: Identifiable, Equatable, Sendable {
    /// The execution's identity, so a resumed item's sessions stay apart.
    public let id: String
    public let item: String
    public let provider: RemoteSessionsState.Account
    public let status: RemoteSessionsState.Status
    /// Seconds from the start to the end, or to the snapshot's "now" while running. Nil when the
    /// start is not recorded.
    public let elapsed: TimeInterval?
    public let tokens: Int?
    public let diffstat: RemoteSessionsState.Diffstat?
    public let lease: RemoteSessionsState.Lease
    /// The tail's last lines, at most the model's `tailLines`, oldest first. Empty remotely.
    public let tail: [String]
    /// The session's worktree on this Mac. Nil remotely.
    public let worktree: URL?
    /// The account the item is travelling to during a hand-off (S-38), or nil.
    public let handoffTo: RemoteSessionsState.Account?

    package init(_ row: RemoteSessionsState.Row, tail: [String] = [], worktree: URL? = nil) {
        id = row.execution
        item = row.item
        provider = row.provider
        status = row.status
        elapsed = row.elapsed
        tokens = row.tokens
        diffstat = row.diffstat
        lease = row.lease
        handoffTo = row.handoffTo
        self.tail = tail
        self.worktree = worktree
    }

    public var name: String { provider.displayName }

    /// The account as the row names it: "Handing off to Codex" while the item travels, else the
    /// account it runs on, which is the new one once a hand-off has arrived (S-38).
    public func accountText(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let handoffTo else { return name }
        return String(format: SessionsStrings.string("sessions.handoff.to", bundle: bundle), locale: locale,
                      handoffTo.displayName)
    }

    public var hue: PaletteRole { provider.hue }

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

/// The Sessions view's rows, newest first. On the Studio's Mac each row carries its output tail
/// and worktree, with Stop cleanly and Open worktree beside it; a remote client shows display
/// fields and counters only, with Stop cleanly asked of the Studio (S-105) and no tail or worktree.
public struct SessionsViewModel: Equatable, Sendable {
    /// How many of the tail's last lines a row shows: short, as SPEC.md's Sessions row asks.
    public static let defaultTailLines = 3

    public let rows: [SessionRowModel]
    public let tailLines: Int
    /// True for a remote client's rows.
    public let isRemote: Bool

    package init(rows: [SessionRowModel], tailLines: Int = SessionsViewModel.defaultTailLines, isRemote: Bool) {
        self.rows = rows
        self.tailLines = max(1, tailLines)
        self.isRemote = isRemote
    }

    /// A remote client's rows, read from the Studio.
    public init(remote: RemoteSessionsState) {
        self.init(rows: remote.rows.map { SessionRowModel($0) }, isRemote: true)
    }

    /// Whether the output panel, Stop cleanly and Open worktree are drawn: on the Studio's Mac only.
    public var showsLocalDetail: Bool { !isRemote }

    /// How many sessions are running.
    public var runningCount: Int { rows.filter { $0.status == .running }.count }

    /// The first row for `item`.
    public func row(_ item: String) -> SessionRowModel? {
        rows.first { $0.item == item }
    }

    /// The empty list's headline and detail: a remote client says where nothing is running.
    public func emptyText(bundle: Bundle? = nil) -> (title: String, detail: String) {
        isRemote
            ? (SessionsStrings.string("sessions.remote.empty", bundle: bundle),
               SessionsStrings.string("sessions.remote.empty.detail", bundle: bundle))
            : (SessionsStrings.string("sessions.empty", bundle: bundle),
               SessionsStrings.string("sessions.empty.detail", bundle: bundle))
    }
}

/// Strings in the `Sessions` table, `Resources/Sessions.xcstrings`.
public enum SessionsStrings {
    package static let resources = Bundle.module
    public static let table = "Sessions"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "Stop S-902 on Codex cleanly", for VoiceOver on a remote row's Stop cleanly (S-105).
    public static func stopLabel(item: String, account: String, bundle: Bundle? = nil,
                                 locale: Locale = .current) -> String {
        String(format: string("sessions.remote.stop.label", bundle: bundle), locale: locale, item, account)
    }

    /// "S-902 on Codex": whose stop a notice reports once its row has gone (S-105).
    public static func stopSubject(item: String, account: String, bundle: Bundle? = nil,
                                   locale: Locale = .current) -> String {
        String(format: string("sessions.remote.stop.subject", bundle: bundle), locale: locale, item, account)
    }

    /// "2 running", with each locale's plurals.
    public static func runningCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("sessions.count.running", bundle: bundle), locale: locale, count)
    }
}
