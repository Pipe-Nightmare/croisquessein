import CroisquesseinRemote
import CryptoKit
import Foundation

extension RemoteSessionsState {
    /// The active sessions only: a finished session leaves the list. The fields are listed one
    /// by one, so the tail, worktree and anything added to `LiveSession` later stay on the host.
    /// `stops` (S-105) and `dispatches` (S-126) are the reading client's own.
    package init(snapshot: CroisquesseinSnapshot, host: StudioIdentity, stops: [StopReceipt] = [],
                 dispatches: [DispatchReceipt] = []) {
        let active = snapshot.sessions.sessions.filter { $0.status != .finished }
        let rows = Self.rows(active, now: snapshot.now) { text in
            text.contains("/") || text.contains("\\") || text.contains(where: \.isNewline) ? "…" : text
        }
        self.init(host: host, rows: rows, now: snapshot.now, stops: stops, dispatches: dispatches)
    }

    /// One row per session, in the engine's order, with distinct execution identities. Elapsed
    /// times run to `now`, or without one to the latest recorded moment, so no reader needs a clock.
    package static func rows(
        _ sessions: [LiveSession], now: Date?, label: (String) -> String = { $0 }
    ) -> [Row] {
        let recorded = sessions.flatMap { [$0.startedAt, $0.endedAt].compactMap { $0 } }
        let reference = now ?? recorded.max() ?? Date(timeIntervalSince1970: 0)
        return zip(sessions, executions(sessions)).map { session, execution in
            Row(session, execution: execution, now: reference, label: label)
        }
    }

    /// The distinct execution identity of each of `sessions`, in order: what a Sessions read
    /// shows and what a remote stop names (S-105), so both come from this one place.
    package static func executions(_ sessions: [LiveSession]) -> [String] {
        var used = Set<String>()
        return sessions.enumerated().map { index, session in
            var execution = Self.execution(session, index: index)
            while !used.insert(execution).inserted { execution += "·" }
            return execution
        }
    }

    /// Hashes the item, account and start, so a stale row never names a later execution of the
    /// same item and the reader learns nothing it is not already shown.
    static func execution(_ session: LiveSession, index: Int) -> String {
        execution(item: session.item, provider: session.provider,
                  start: session.startedAt.map(ISO8601Text.text) ?? "#\(index)")
    }

    /// The identity a session of `item` on `provider` launched at `startedAt` is shown under: what
    /// a remote dispatch answers with (S-125), so its client can follow it in a Sessions read.
    static func execution(item: String, provider: Provider, startedAt: Date) -> String {
        execution(item: item, provider: provider, start: ISO8601Text.text(startedAt))
    }

    private static func execution(item: String, provider: Provider, start: String) -> String {
        let digest = SHA256.hash(data: Data("\(item)\u{0}\(provider.rawValue)\u{0}\(start)".utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

extension RemoteSessionsState.Row {
    /// An arrived hand-off names the new account; a failed one parks the item (S-38).
    package init(_ session: LiveSession, execution: String, now: Date, label: (String) -> String = { $0 }) {
        let handoff = session.handoff
        let end = session.status == .running ? now : (session.endedAt ?? now)
        let provider = handoff?.state == .arrived ? handoff?.to ?? session.provider : session.provider
        let status: RemoteSessionsState.Status = handoff?.state == .failed
            ? .parked : RemoteSessionsState.Status(rawValue: session.status.rawValue) ?? .stopped
        self.init(
            execution: execution, item: label(session.item),
            provider: RemoteSessionsState.Account(rawValue: provider.rawValue) ?? .claudeCode,
            status: status, elapsed: session.startedAt.map { max(0, end.timeIntervalSince($0)) },
            tokens: session.tokens,
            diffstat: session.diffstat.map { .init(files: $0.files, insertions: $0.insertions, deletions: $0.deletions) },
            lease: RemoteSessionsState.Lease(
                state: RemoteSessionsState.Lease.State(rawValue: session.lease.state.rawValue) ?? .none,
                kind: session.lease.kind.map(label)),
            handoffTo: handoff?.state == .travelling
                ? handoff.flatMap { RemoteSessionsState.Account(rawValue: $0.to.rawValue) } : nil)
    }
}
