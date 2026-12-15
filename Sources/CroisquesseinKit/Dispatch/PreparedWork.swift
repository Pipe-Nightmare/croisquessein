import Foundation

/// A checkout verified against the configured repository, after taking the reservation.
/// No tracker parsing or templating happens until the checkout is known.
struct PreparedWork {
    let worktree: WorktreeRecord
    let head: String
    let owners: [String]
    let evidence: URL

    private static func paths(of item: QueueItem) -> [String] {
        item.ownedPaths + [item.brief].compactMap { $0.map { String($0.prefix { $0 != "#" }) } }
    }

    static func validatePaths(_ item: QueueItem) throws {
        guard item.id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*\z"#, options: .regularExpression) != nil else {
            throw BriefRefusal.unsafePath(item.id)
        }
        for path in paths(of: item) {
            guard !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\\"),
                  !path.contains(where: { $0.isNewline || $0 == "\0" }),
                  !path.split(separator: "/").contains("..") else {
                throw BriefRefusal.unsafePath(path)
            }
        }
    }

    static func prepare(
        _ item: QueueItem, in checkout: URL, manager: WorktreeManager, run: RunFolder,
        source: WorkSource?, queue: QueueState?, repair: RepairItem?, failedLandingBranch: String?
    ) async throws -> PreparedWork {
        try validatePaths(item)
        let git = manager.git
        if try await manager.store.liveWorktree(item: item.id, repository: checkout.path) != nil {
            // WorktreeManager fetches on creation, but returns existing checkouts unchanged.
            try await git.run(["fetch", "--quiet", "origin"], in: checkout)
        }
        let record = try await manager.worktree(for: item.id, in: checkout)
        let folder = URL(fileURLWithPath: record.path, isDirectory: true)
        let expected = manager.root.resolvingSymlinksInPath()
            .appendingPathComponent("\(checkout.lastPathComponent)-\(item.id)", isDirectory: true)
        guard folder.resolvingSymlinksInPath().path == expected.path,
              record.branch == WorktreeManager.branch(for: item.id),
              repair == nil || repair?.branch == record.branch else { throw BriefRefusal.changedCheckout }
        for path in paths(of: item) {
            // A new file or glob need not exist, so resolve its ancestors independently.
            var target = expected
            for part in path.split(separator: "/") {
                target.appendPathComponent(String(part))
                let resolved = target.resolvingSymlinksInPath().path
                guard resolved == expected.path || resolved.hasPrefix(expected.path + "/") else {
                    throw BriefRefusal.unsafePath(path)
                }
            }
        }
        let common = try await git.run(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: checkout)
        let state = try await git.run(
            ["rev-parse", "--show-toplevel", "--path-format=absolute", "--git-common-dir",
             "HEAD", "refs/remotes/origin/master", "--abbrev-ref", "HEAD"],
            in: folder)
        guard state.count == 5, URL(fileURLWithPath: state[0]).resolvingSymlinksInPath().path == expected.path,
              common == [state[1]], state[4] == record.branch else { throw BriefRefusal.changedCheckout }
        let head = state[2], base = state[3]
        if let revision = item.sourceRevision, revision.lowercased() != base {
            // The selected row is no longer safe to dispatch. Refresh the board for a new
            // selection, including the producer's new ownership and dependency information.
            if let fresh = await source?.refresh() {
                guard fresh.queueRead.failure == nil, fresh.order?.eligible.contains(item.id) == true,
                      let row = fresh.items.first(where: { $0.id == item.id && $0.repository == item.repository }),
                      row.ownedPaths == item.ownedPaths, row.waitsOnItems == item.waitsOnItems,
                      row.waitsOnDecisions == item.waitsOnDecisions else { throw BriefRefusal.changedScope }
            }
            throw BriefRefusal.changedBase
        }
        if repair == nil {
            guard base == record.baseCommit else { throw BriefRefusal.changedBase }
            if head != base {
                // The failed push left this item's commit ahead of an unchanged upstream.
                guard failedLandingBranch == record.branch,
                      try await git.run(["merge-base", base, head], in: folder) == [base]
                else { throw BriefRefusal.changedBase }
            }
        }
        let owners = try await manager.store.otherOwners(of: item, queue: queue)
        return PreparedWork(
            worktree: record, head: head, owners: owners,
            evidence: try run.newEvidenceFolder(item: item.id))
    }

    func instructions(for item: QueueItem) -> String {
        """
        ## Prepared work
        - Item: \(item.repository) / \(item.id) (\(item.lane))
        - Skill: \(item.skill ?? "class template")
        - Source: \(item.brief ?? "queue row") at \(item.sourceRevision ?? worktree.baseCommit)
        - Base: \(worktree.base) \(worktree.baseCommit)
        - Branch: \(worktree.branch) at \(head)
        - Checkout: \(worktree.path)
        - Allowed paths: \(item.ownedPaths.isEmpty ? "derive from the item brief" : item.ownedPaths.joined(separator: ", "))
        - Other live owners: \(owners.isEmpty ? "none" : owners.joined(separator: ", "))
        - Bounds: this item only. Respect other owners and all configured limits.
        - Writes: commit only in this checkout; outside it, write only evidence and build output. Never edit, commit or push another repository, and never \
        the user's configuration, memory or problem register (such as ~/.claude/PROBLEMS.md), even where other \
        instructions ask you to record something there. Report a blocker outside this checkout, such as a \
        permission prompt, a missing drive or a machine fault, in your final message and outcome instead.
        - Instructions and checks: follow the checkout's applicable AGENTS.md, CLAUDE.md and item checks.
        - Landing: \(item.landing). Follow the repository's landing procedure.
        - Evidence: \(evidence.path)
        - Receipt: \(evidence.appendingPathComponent(RunFolder.receiptFile).path)
        """
    }
}

extension Store {
    func otherOwners(of item: QueueItem, queue: QueueState?) throws -> [String] {
        try open().query("""
            SELECT item FROM leases WHERE repository = ? AND item <> ? AND released_at IS NULL ORDER BY item
            """, [.text(item.repository), .text(item.id)]).compactMap { row in
                guard case .text(let id) = row.first else { return nil }
                let owner = queue?.items.first { $0.repository == item.repository && $0.id == id }
                guard let paths = owner?.ownedPaths, !paths.isEmpty else { return id }
                return "\(id) (\(paths.joined(separator: ", ")))"
            }
    }
}
