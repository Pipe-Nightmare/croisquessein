import Foundation

/// Sweeps only the worktrees Croisquessein registered. A dispatch lease and a sweep claim
/// exclude each other, so a new session cannot begin while its checkout is being removed.
struct WorktreeSweeper: Sendable {
    let store: Store
    let git: Git
    let clock: any CroisquesseinClock
    var liveSessions: LiveSessions? = nil
    var leaseStatus: (any LeaseStatusAdapter)? = nil
    var report: @Sendable (String) -> Void = { NSLog("%@", $0) }

    /// Revisit the store at startup and daily, and after an item finishes (a closed dependent
    /// may have been keeping another item's worktree alive).
    func sweep(after worked: WorktreeRecord? = nil) async {
        do {
            let settings = try await store.worktreeSettings()
            let records = try await store.worktrees()
            let manager = WorktreeManager(git: git, store: store, root: store.fileURL.deletingLastPathComponent(), clock: clock)
            let snapshotter = Snapshotter(git: git, clock: clock)
            let byItem = Dictionary(grouping: records, by: \.item)
            let byBase = Dictionary(grouping: records, by: \.base)
            let candidates = records.filter { record in
                guard record.removedAt == nil else { return false }
                guard let worked else { return true }
                return record.repository == worked.repository
                    && (record.item == worked.item || record.branch == worked.base)
            }
            for record in candidates {
                guard !Task.isCancelled else { return }
                guard try await store.claimWorktreeSweep(record) else { continue }
                do {
                    let dependents = byBase[record.branch, default: []].filter {
                        $0.repository == record.repository && $0.item != record.item
                    }
                    try await sweep(
                        record, matching: byItem, dependents: dependents, manager: manager,
                        snapshotter: snapshotter, abandonAfter: settings.abandonAfter)
                } catch {
                    report("Kept worktree \(record.path): \(error)")
                }
                await store.finishWorktreeSweep(item: record.item)
            }
        } catch {
            report("Could not sweep worktrees: \(error)")
        }
    }

    private func sweep(
        _ record: WorktreeRecord, matching records: [String: [WorktreeRecord]], dependents: [WorktreeRecord],
        manager: WorktreeManager, snapshotter: Snapshotter, abandonAfter: Duration
    ) async throws {
        let outcome = try await store.latestOutcome(item: record.item)
        let sessions = try await store.sessions(item: record.item)
        let lastSession = sessions.filter { $0.worktree == record.path }.max { $0.endedAt < $1.endedAt }
        let closed = outcome?.step == .closed
        let recent = max(lastSession?.endedAt ?? record.createdAt, record.createdAt)
        if closed {
            // Outcome history is keyed by item ID. Where IDs collide across repositories,
            // only the checkout of the session that produced the outcome can be swept.
            guard outcome?.branch == record.branch, (outcome?.at ?? .distantPast) >= recent,
                  records[record.item]?.count == 1
                    || sessions.max(by: { $0.endedAt < $1.endedAt })?.worktree == record.path
            else { return }
        } else {
            // A landing in flight or a receipt claiming landing with no confirmation is
            // still awaiting a result. Age never turns that claim into an abandoned checkout.
            guard outcome?.outcome != .landed, outcome?.step != .followingQueue, outcome?.step != .awaitingMerge,
                  clock.now.timeIntervalSince(recent) >= abandonAfter.timeInterval
            else { return }
            if let lastSession {
                let settings = try await store.outcomeSettings()
                guard settings.read(lastSession.receipt).outcome != .landed else { return }
            }
        }

        for dependent in dependents {
            guard let end = try await store.latestOutcome(item: dependent.item), end.step == .closed,
                  end.branch == dependent.branch, end.at >= dependent.createdAt,
                  records[dependent.item]?.count == 1
            else { return }
        }
        if await liveSessions?.state.running.contains(where: { $0.worktree == record.path }) == true { return }

        let repository = URL(fileURLWithPath: record.repository, isDirectory: true)
        let folder = URL(fileURLWithPath: record.path, isDirectory: true)
        guard try await ownsCheckout(record, in: repository) else {
            report("Kept worktree \(record.path): its registered Git checkout could not be verified")
            return
        }
        if let leaseStatus {
            let status = await leaseStatus.status(worktree: folder)
            guard status == .read([]) || status == .notSet else { return }
        }
        try Task.checkCancellation()
        let removal = if closed {
            try await manager.removeIfLanded(record.item, in: repository, landed: true)
        } else {
            try await manager.removeIfAbandoned(
                record.item, in: repository, lastSession: lastSession?.endedAt,
                after: abandonAfter, snapshotter: snapshotter)
        }
        if case .dirty(let files) = removal {
            report("Kept landed worktree \(record.path): uncommitted changes in \(files.joined(separator: ", "))")
        }
    }

    /// Require a linked checkout registered in this repository on the recorded branch. A
    /// missing, moved, locked or replaced checkout cannot authorize a forced removal.
    private func ownsCheckout(_ record: WorktreeRecord, in repository: URL) async throws -> Bool {
        let location = URL(fileURLWithPath: record.path, isDirectory: true)
        let path = location.resolvingSymlinksInPath().path
        guard path != repository.resolvingSymlinksInPath().path,
              try location.appendingPathComponent(".git").resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              try location.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isSymbolicLink == false
        else { return false }
        let entries = try await git.run(["worktree", "list", "--porcelain", "-z"], in: repository)
            .joined(separator: "\n").components(separatedBy: "\0\0")
        let registeredHere = entries.contains { entry in
            let fields = entry.split(separator: "\0")
            guard let first = fields.first, first.hasPrefix("worktree "),
                  fields.contains("branch refs/heads/\(record.branch)"),
                  !fields.contains(where: { $0 == "locked" || $0.hasPrefix("locked ") })
            else { return false }
            let registered = URL(fileURLWithPath: String(first.dropFirst("worktree ".count)), isDirectory: true)
            return path == registered.resolvingSymlinksInPath().path
        }
        guard registeredHere else { return false }
        let arguments = ["rev-parse", "--path-format=absolute", "--git-common-dir"]
        let common = try await git.run(arguments, in: repository)
        return try await git.run(arguments, in: location) == common
    }
}

extension Store {
    /// The lease uses the work source's name, while worktrees store the checkout's path.
    /// In the absence of a stable shared key, protect even an ambiguous same-ID lease.
    func claimWorktreeSweep(_ record: WorktreeRecord) throws -> Bool {
        guard !worktreeSweeps.contains(record.item),
              try liveWorktree(item: record.item, repository: record.repository) == record,
              try open().query(
                "SELECT 1 FROM leases WHERE item = ? AND released_at IS NULL LIMIT 1", [.text(record.item)]
              ).isEmpty
        else { return false }
        worktreeSweeps.insert(record.item)
        return true
    }

    func finishWorktreeSweep(item: String) {
        worktreeSweeps.remove(item)
    }
}
