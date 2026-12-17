import Foundation

/// Settings → Held results (S-73, SPEC.md → Held results): the instruction every brief ends with,
/// asking a worker whose only change records tracker state to commit it and stop with outcome
/// *held*, and the patterns naming the tracker files such a change may touch. Stored as JSON under
/// `held.results` in the `settings` table.
public struct HeldSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under.
    public static let settingKey = "held.results"

    /// The instruction a brief carries until the user changes it.
    public static let defaultInstruction = "If your only change records tracker state, such as a blocker you found, "
        + "commit it on your branch, do not open a pull request, and end with outcome held."

    public static let defaultBatchSize = 3
    public static let defaultLandingPrompt = "Land branch {branch} using the repository’s own landing procedure. "
        + "It contains held tracker updates for {items}. Report the landing outcome."

    private static let legacyTrackerPatterns = [
        "ISSUES.md", "DECISIONS.md", "SLICES.md", "ROADMAP.md", "ROADMAP-LINKS.md", "LANES.md", "FIX-BACKLOG.md",
    ].joined(separator: "\n")

    /// The tracker files of the reference setup, one per line.
    public static let defaultTrackerPatterns = legacyTrackerPatterns + "\n" + [
        "docs/slices/v*/S-*.md", "docs/issues/[BH]-*.md", "docs/decisions/D-*.md",
        "docs/lanes/*.md", "docs/features/F-*.md",
    ].joined(separator: "\n")

    /// The text added to every brief. Empty adds nothing.
    public var instruction: String
    /// One pattern per line, each matched against a changed path from the repository's root, as
    /// `fnmatch` does without flags: `ISSUES.md` matches only the root file, `backlog/*` every
    /// path under `backlog/`.
    public var trackerPatterns: String
    public var batchSize: Int
    public var landingPrompt: String

    public init(
        instruction: String = HeldSettings.defaultInstruction,
        trackerPatterns: String = HeldSettings.defaultTrackerPatterns,
        batchSize: Int = HeldSettings.defaultBatchSize,
        landingPrompt: String = HeldSettings.defaultLandingPrompt
    ) {
        self.instruction = instruction
        self.trackerPatterns = trackerPatterns
        self.batchSize = max(1, batchSize)
        self.landingPrompt = landingPrompt
    }

    private enum CodingKeys: String, CodingKey {
        case instruction, trackerPatterns, batchSize, landingPrompt
    }

    /// Settings stored before a field existed read it as its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        instruction = try container.decodeIfPresent(String.self, forKey: .instruction) ?? Self.defaultInstruction
        let savedPatterns = try container.decodeIfPresent(String.self, forKey: .trackerPatterns)
        trackerPatterns = savedPatterns == Self.legacyTrackerPatterns
            ? Self.defaultTrackerPatterns
            : savedPatterns ?? Self.defaultTrackerPatterns
        batchSize = max(1, try container.decodeIfPresent(Int.self, forKey: .batchSize) ?? Self.defaultBatchSize)
        landingPrompt = try container.decodeIfPresent(String.self, forKey: .landingPrompt) ?? Self.defaultLandingPrompt
    }

    /// The instruction trimmed, or nil when it is empty or only white space.
    public var briefInstruction: String? {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The patterns: each line, trimmed, blank lines dropped.
    public var patterns: [String] {
        trackerPatterns.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Whether `path`, relative to the repository's root, is a tracker file.
    public func isTracker(_ path: String) -> Bool {
        patterns.contains { fnmatch($0, path, 0) == 0 }
    }
}

/// One held result (S-73): a worker's tracker-only commits, kept on its branch for one combined
/// landing (S-74). Its worktree stays, since only a landed item's is removed.
public struct HeldResult: Codable, Equatable, Sendable {
    public var item: String
    /// The main checkout's path, as `WorktreeRecord.repository` holds it; the worktree's path when
    /// Croisquessein has no record of it.
    public var repository: String
    public var branch: String
    /// The branch's commits `origin/master` lacks, oldest first, so they cherry-pick in order.
    public var commits: [String]
    /// The paths the commits change, every one a tracker file.
    public var paths: [String]
    public var worktree: String
    public var heldAt: Date

    public init(
        item: String, repository: String, branch: String, commits: [String], paths: [String], worktree: String,
        heldAt: Date
    ) {
        self.item = item
        self.repository = repository
        self.branch = branch
        self.commits = commits
        self.paths = paths
        self.worktree = worktree
        self.heldAt = heldAt
    }
}

/// Checks a *held* outcome (SPEC.md → Held results): fetches, then diffs the item's branch against
/// `origin/master` from where they part, in its worktree. When every changed path is a tracker file
/// the result is stored held with its branch and commits; a path that is not parks it naming that
/// path, as an outcome that cannot be trusted is parked (S-41); an empty diff parks it with nothing
/// to hold.
public struct HeldResults: Sendable {
    public let store: Store
    public let git: Git
    public let settings: HeldSettings

    public init(store: Store, git: Git, settings: HeldSettings) {
        self.store = store
        self.git = git
        self.settings = settings
    }

    /// The step for `item`'s held outcome, its result stored when it is held.
    public func hold(_ item: String, worktree: URL, branch: String, at now: Date) async throws -> OutcomeAction {
        func parked(_ reason: String) -> OutcomeAction {
            OutcomeAction(item: item, outcome: .held, step: .parked, reason: reason, branch: branch, at: now)
        }
        let paths: [String]
        let commits: [String]
        do {
            // A failed fetch leaves the last known `origin/master`, which still says where the branch parted.
            _ = try? await git.run(["fetch", "--quiet", "origin"], in: worktree)
            paths = try await git.run(
                ["diff", "--name-only", "--no-renames", "\(LandingCheck.target)...HEAD"], in: worktree
            ).filter { !$0.isEmpty }
            commits = try await git.run(["rev-list", "--reverse", "\(LandingCheck.target)..HEAD"], in: worktree)
                .filter { !$0.isEmpty }
        } catch {
            return parked("could not diff \(branch) against \(LandingCheck.target): \(error)")
        }
        guard !paths.isEmpty else { return parked("nothing to hold: \(branch) changes no file") }
        if let other = paths.first(where: { !settings.isTracker($0) }) {
            return parked("held, but \(branch) also changes \(other), not a tracker file")
        }
        let repository = try await store.worktrees().last { $0.path == worktree.path && $0.removedAt == nil }?.repository
        let result = HeldResult(
            item: item, repository: repository ?? worktree.path, branch: branch, commits: commits, paths: paths,
            worktree: worktree.path, heldAt: now)
        try await store.saveHeldResult(result)
        let count = commits.count == 1 ? "1 commit" : "\(commits.count) commits"
        return OutcomeAction(
            item: item, outcome: .held, step: .held,
            reason: "only tracker files change (\(paths.joined(separator: ", "))); \(count) on \(branch) kept for "
                + "one combined landing",
            branch: branch, at: now)
    }
}

// MARK: - Store

extension Store {
    /// Settings → Held results, or the defaults until the user sets them.
    public func heldSettings() throws -> HeldSettings {
        guard let text = try setting(HeldSettings.settingKey) else { return HeldSettings() }
        return try JSONDecoder().decode(HeldSettings.self, from: Data(text.utf8))
    }

    public func setHeldSettings(_ settings: HeldSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: HeldSettings.settingKey)
    }

    /// Stores `result`, replacing the item's earlier one in the same repository: its branch now
    /// holds every commit the earlier one did.
    func saveHeldResult(_ result: HeldResult) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try open().query(
            """
            INSERT OR REPLACE INTO held_results (repository, item, branch, worktree, commits, paths, held_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(result.repository), .text(result.item), .text(result.branch), .text(result.worktree),
                .text(String(decoding: try encoder.encode(result.commits), as: UTF8.self)),
                .text(String(decoding: try encoder.encode(result.paths), as: UTF8.self)),
                .integer(Int64(result.heldAt.timeIntervalSince1970.rounded(.down))),
            ])
    }

    /// Every held result, oldest first.
    public func heldResults() throws -> [HeldResult] {
        let decoder = JSONDecoder()
        return try open().query(
            "SELECT repository, item, branch, worktree, commits, paths, held_at FROM held_results ORDER BY held_at, rowid"
        ).compactMap { row in
            guard row.count == 7, case .text(let repository) = row[0], case .text(let item) = row[1],
                  case .text(let branch) = row[2], case .text(let worktree) = row[3], case .text(let commits) = row[4],
                  case .text(let paths) = row[5], case .integer(let seconds) = row[6] else { return nil }
            return HeldResult(
                item: item, repository: repository, branch: branch,
                commits: try decoder.decode([String].self, from: Data(commits.utf8)),
                paths: try decoder.decode([String].self, from: Data(paths.utf8)), worktree: worktree,
                heldAt: Date(timeIntervalSince1970: TimeInterval(seconds)))
        }
    }

    /// Whether `item`'s latest outcome step closed it: the only state in which S-19's clean-up may
    /// remove its worktree. A held item is not.
    public func isConfirmedLanded(item: String) throws -> Bool {
        try latestOutcome(item: item)?.step == .closed
    }
}

// MARK: - Combined submission (S-138)

extension HeldLandingItem {
    /// Whether this landing carries `item`'s held change, on `branch` when one is given.
    public func carries(item: String, branch: String? = nil) -> Bool {
        members.contains { $0.item == item && (branch == nil || $0.branch == branch) }
    }
}

extension HeldResults {
    /// How `HeldBatch` words a member's confirmed combined landing, before the landing item's id.
    public static let combinedReasonPrefix = "confirmed through held landing item "

    /// The combined landing item a confirmed held member's reason names, or nil.
    public static func combined(in reason: String) -> String? {
        guard reason.hasPrefix(combinedReasonPrefix) else { return nil }
        let id = reason.dropFirst(combinedReasonPrefix.count).trimmingCharacters(in: .whitespaces)
        return id.isEmpty ? nil : id
    }

    /// The combined landing that carries `item`'s held change, from the store's landing items,
    /// preferring the combined one over a lone conflict retry.
    public static func submission(for item: String, branch: String?, in items: [HeldLandingItem]) -> HeldLandingItem? {
        let carrying = items.filter { $0.carries(item: item, branch: branch) }
        return carrying.first(where: \.isCombined) ?? carrying.first
    }
}
