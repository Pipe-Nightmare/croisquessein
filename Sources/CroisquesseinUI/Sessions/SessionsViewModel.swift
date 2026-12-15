import AppKit
import CroisquesseinKit
import CroisquesseinRemote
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

extension SessionsViewModel {
    /// The Sessions view on the Studio's Mac, composed from `SessionsState` alone: one row per
    /// session in the engine's order, newest first, with its tail and worktree.
    ///
    /// - Parameters:
    ///   - now: The snapshot's "now". Without one, the latest moment the sessions record stands in,
    ///     so a capture never reads the wall clock.
    ///   - tailLines: The most tail lines a row shows, at least 1.
    public init(sessions: SessionsState, now: Date? = nil, tailLines: Int = SessionsViewModel.defaultTailLines) {
        let lines = max(1, tailLines)
        // The same projection the Studio sends remote clients, plus what stays on this Mac.
        let rows = zip(sessions.sessions, RemoteSessionsState.rows(sessions.sessions, now: now)).map { session, row in
            SessionRowModel(row, tail: Array(session.tail.suffix(lines)),
                            worktree: session.worktree.map { URL(fileURLWithPath: $0, isDirectory: true) })
        }
        self.init(rows: rows, tailLines: lines, isRemote: false)
    }

    /// Stops `row`'s session through `actions`, once. A row that is not running, or a remote row,
    /// is left alone.
    public static func stop(_ row: SessionRowModel, with actions: any SessionActions) async {
        guard row.canStop, let provider = Provider(rawValue: row.provider.rawValue) else { return }
        await actions.stopCleanly(item: row.item, provider: provider)
    }

    /// Reveals `row`'s worktree through `opener`. A row with no worktree recorded does nothing.
    public static func openWorktree(_ row: SessionRowModel, with opener: any WorktreeOpener) {
        guard let worktree = row.worktree else { return }
        opener.open(worktree)
    }
}
