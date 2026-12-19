import CroisquesseinRemote
import Foundation

/// The agent's current session rows. The monitor owns the event stream. This actor alone reads
/// its live progress, reusing the check's tree and lease status. Snapshot requests read memory.
public actor LiveSessions {
    private struct Active {
        let session: AgentSession
        let supervision: RunawaySupervision
        let tailLength: Int
    }

    private struct Entry {
        var row: LiveSession
        var active: Active?

        var snapshot: LiveSession {
            guard let active else { return row }
            var live = row
            live.tail = Array((active.session.transcript?.lines ?? []).suffix(active.tailLength))
            if let total = active.session.usage?.counts.total, total > 0 { live.tokens = total }
            return live
        }
    }

    private let git: Git
    private var entries: [UUID: Entry] = [:]
    private var newestFirst: [UUID] = []

    public init(git: Git) { self.git = git }

    public var state: SessionsState {
        SessionsState(sessions: newestFirst.compactMap { entries[$0]?.snapshot })
    }

    /// Starts showing `session` under `id`. A worker that already has a row under `id` has ended
    /// that session: an interrupted one handed off or resumed, or an implementation followed by its
    /// finish. Its row moves into the new row's `earlier`, with its own output, and the new row
    /// starts with none, so the replacement never shows the old session's tail as its own (S-147).
    func begin(
        id: UUID, session: AgentSession, supervision: RunawaySupervision, provider: Provider,
        startedAt: Date, worktree: URL, tailLength: Int, run: String? = nil, repository: String? = nil
    ) {
        let previous = entries[id]
        var handoff = previous?.row.handoff
        handoff?.state = .arrived
        var earlier: [LiveSession] = []
        if let previous {
            var ended = previous.snapshot
            if previous.active != nil { ended.status = .finished }
            ended.handoff = handoff
            ended.lease = .none
            earlier = ended.earlier
            ended.earlier = []
            earlier.insert(ended, at: 0)
        }
        entries[id] = Entry(
            row: LiveSession(
                item: session.item, provider: provider, status: .running, startedAt: startedAt,
                worktree: worktree.path, handoff: handoff, run: run ?? previous?.row.run,
                repository: repository ?? previous?.row.repository, checkpoint: previous?.row.checkpoint,
                earlier: earlier),
            active: Active(session: session, supervision: supervision, tailLength: tailLength))
        newestFirst.removeAll { $0 == id }
        newestFirst.insert(id, at: 0)
    }

    func observe(id: UUID, supervision: RunawaySupervision, worktree: URL, baseCommit: String?) async {
        for await progress in supervision.progress {
            guard case .check = progress, let reading = supervision.liveReading,
                  entries[id]?.active?.supervision === supervision else { continue }
            entries[id]?.row.lease = Self.lease(reading.lease)
            if let tree = reading.content,
               let lines = try? await git.run(
                ["diff", "--shortstat", "--no-color", baseCommit ?? "HEAD", tree], in: worktree),
               entries[id]?.active?.supervision === supervision {
                entries[id]?.row.diffstat = Self.diffstat(lines.first ?? "")
            }
        }
    }

    /// Refuses stale, ambiguous or already stopping rows. The adapter is the one that launched
    /// this exact supervision, including when the item has been handed off.
    func stop(item: String, provider: Provider) async -> (id: UUID, report: StopReport)? {
        let matches = entries.filter { $0.value.row.item == item && $0.value.row.provider == provider && $0.value.active != nil }
        guard matches.count == 1, let (id, entry) = matches.first, let active = entry.active,
              let report = await active.supervision.stop() else { return nil }
        return (id, report)
    }

    /// Stops the session a remote client named by its execution identity (S-105). The lookup
    /// runs over the rows a Sessions read shows, inside this actor, so the identity resolves to
    /// the one execution it was read from: a later execution of the same item has another and is
    /// never reached. Nil for an unknown, ended or already stopping execution.
    func stop(execution: String) async -> (id: UUID, report: StopReport)? {
        let listed = newestFirst.filter { entries[$0].map { $0.row.status != .finished } ?? false }
        let executions = RemoteSessionsState.executions(listed.compactMap { entries[$0]?.row })
        guard let index = executions.firstIndex(of: execution), let active = entries[listed[index]]?.active,
              let report = await active.supervision.stop() else { return nil }
        return (listed[index], report)
    }

    func handoff(id: UUID, to provider: Provider, record: SessionRecord, at time: Date) {
        close(id: id, record: record, status: .stopped)
        entries[id]?.row.handoff = SessionHandoff(to: provider, state: .travelling, startedAt: time)
    }

    /// Parks the session for a human, with `reason` when Croisquessein stopped it (S-147).
    func park(id: UUID, record: SessionRecord, reason: String? = nil) {
        close(id: id, record: record, status: .parked)
        if let reason { entries[id]?.row.reason = reason }
        if entries[id]?.row.handoff?.state == .travelling { entries[id]?.row.handoff?.state = .failed }
    }

    func finish(id: UUID) {
        guard entries[id]?.row.status != .parked else { return }
        entries[id] = nil
        newestFirst.removeAll { $0 == id }
    }

    private func close(id: UUID, record: SessionRecord, status: LiveSession.Status) {
        guard var entry = entries[id] else { return }
        entry.row.status = status
        entry.row.endedAt = record.endedAt
        entry.row.lease = .none
        entry.row.tokens = record.tokens.total
        entry.row.tail = record.tail
        entry.row.exit = record.exit.name
        switch record.exit {
        case .failed(let reason), .crashed(let reason): entry.row.reason = reason
        case .completed, .limitReached, .killed: entry.row.reason = nil
        }
        entry.row.checkpoint = record.checkpointHead
        entry.active = nil
        entries[id] = entry
    }

    private static func lease(_ status: LeaseStatus) -> SessionLease {
        guard case .read(let leases) = status else { return .none }
        if let held = leases.first(where: { $0.state == .holding }) {
            return SessionLease(state: .holding, kind: held.kind, since: held.since)
        }
        if let waiting = leases.first(where: { $0.state == .waiting }) {
            return SessionLease(state: .waiting, kind: waiting.kind, since: waiting.since)
        }
        return .none
    }

    /// Shortstat fields are optional (for example an insertion-only or binary change).
    private static func diffstat(_ line: String) -> SessionDiffstat {
        var result = SessionDiffstat(files: 0)
        for field in line.split(separator: ",") {
            let words = field.split(separator: " ")
            guard words.count >= 2, let count = Int(words[0]) else { continue }
            if words[1].hasPrefix("file") { result.files = count }
            if words[1].hasPrefix("insertion") { result.insertions = count }
            if words[1].hasPrefix("deletion") { result.deletions = count }
        }
        return result
    }
}
