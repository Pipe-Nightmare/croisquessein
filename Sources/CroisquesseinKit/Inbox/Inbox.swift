import Foundation

/// Builds the Inbox from current sources. Closing a source removes its entry on the next read.
public struct Inbox: Sendable {
    /// A current milestone with its identity and timestamp from the run. The last related item,
    /// if the run supplies one, provides the milestone's session evidence.
    public struct Digest: Sendable {
        public let run: String
        public let number: Int
        public let at: Date
        public let digest: MilestoneDigest
        public let item: String?

        public init(run: String, number: Int, at: Date, digest: MilestoneDigest, item: String? = nil) {
            self.run = run
            self.number = number
            self.at = at
            self.digest = digest
            self.item = item
        }

        fileprivate var reason: String {
            var reasons: [String] = []
            if digest.intervalReached { reasons.append("Milestone interval reached after \(digest.sinceGate) items.") }
            if let version = digest.emptiedVersion { reasons.append("No work remains in \(version).") }
            if let stop = digest.imminentStop { reasons.append(stop.reason) }
            return reasons.joined(separator: " ")
        }
    }

    public let store: Store
    public let git: Git

    public init(store: Store, git: Git = .user) {
        self.store = store
        self.git = git
    }

    public func state(queue: QueueState, digests: [Digest] = []) async throws -> InboxState {
        let (outcomes, parks, canaries, candidates, status) = try await store.inboxSources()
        let rows = Dictionary(queue.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let outcomeByItem = Dictionary(uniqueKeysWithValues: outcomes.map { ($0.item, $0) })
        var latestParks: [String: ParkedItem] = [:]
        for park in parks { latestParks[park.item] = park }

        var entries: [InboxItem] = []
        for action in outcomes {
            // A safety park written after a built outcome replaces it.
            if let park = latestParks[action.item], park.parkedAt >= action.at { continue }
            let kind: InboxItem.Kind
            switch action.step {
            case .heldForAcceptance: kind = .built
            case .awaitingMerge where action.pullRequest?.needsAutoMerge == true: kind = .awaitingMerge
            case .parked where action.reason.hasPrefix(ResumePolicy.handoffLimitReason + ":"): kind = .handoffLimit
            default: continue
            }
            // A built result carries its branch, its project's policy and the built items it waits
            // on (S-146); a merge-bound one its branch and pull request.
            let row = rows[action.item]
            let waits = kind == .built ? (row?.waitsOnItems ?? []).filter {
                outcomeByItem[$0]?.step == .heldForAcceptance
            } : []
            entries.append(try await entry(
                for: action.item, kind: kind, at: action.at, reason: action.reason, rows: rows,
                repository: action.repository, attempt: action.execution,
                result: kind == .handoffLimit ? nil : ResultFacts(
                    branch: action.branch, acceptance: kind == .built ? row?.acceptance ?? [] : [],
                    builtDependencies: waits, pullRequest: action.pullRequest?.number)))
        }
        for park in latestParks.values {
            if let outcome = outcomeByItem[park.item], outcome.at > park.parkedAt { continue }
            let kind: InboxItem.Kind = park.reason == Tiers.parkReason ? .tierFailure : .runawayStop
            let reason = [park.reason, park.detail].filter { !$0.isEmpty }.joined(separator: " · ")
            // The park names no execution. The item's latest outcome before it does, when one does.
            let attempt = outcomeByItem[park.item].flatMap { $0.at <= park.parkedAt ? $0.execution : nil }
            entries.append(try await entry(for: park.item, kind: kind, at: park.parkedAt, reason: reason,
                                           rows: rows, park: park, attempt: attempt))
        }

        // A decision the source lists more than once is one request (S-142): the first listing's
        // title, with every item any listing cites.
        var decisions: [OwedDecision] = []
        var decisionIndex: [String: Int] = [:]
        for decision in queue.decisions {
            let id = "decision:\(decision.repository):\(decision.id)"
            if let index = decisionIndex[id] {
                let cited = decisions[index].citedBy
                decisions[index].citedBy = cited + decision.citedBy.filter { !cited.contains($0) }
            } else {
                decisionIndex[id] = decisions.count
                decisions.append(decision)
            }
        }
        for decision in decisions {
            let id = "decision:\(decision.repository):\(decision.id)"
            let related = outcomes.filter {
                $0.decision == decision.id && $0.outcome == .deferred && $0.cause == nil
                    && (rows[$0.item].map { $0.repository == decision.repository } ?? decision.citedBy.contains($0.item))
            }.max { ($0.at, $0.item) < ($1.at, $1.item) }
            let linkedItem = related?.item ?? decision.citedBy.first
            let at = related?.at ?? queue.decisionsRead.readAt
            let proof = try await evidence(for: linkedItem, at: at)
            let reason = related?.reason ?? decision.title
            entries.append(InboxItem(
                id: id, kind: .deferredDecision, subject: decision.id,
                title: reason == decision.title ? nil : decision.title, repository: decision.repository, at: at,
                reason: reason, lastOutput: proof.output, snapshotDiff: proof.diff,
                blockedItems: Set(decision.citedBy).count, attempt: related?.execution))
        }

        for digest in digests {
            let proof = try await evidence(for: digest.item, at: digest.at)
            entries.append(InboxItem(
                id: "digest:\(digest.run):\(digest.number)", kind: .gateDigest, subject: digest.run, at: digest.at,
                reason: digest.reason, lastOutput: proof.output, snapshotDiff: proof.diff))
        }
        for (provider, result) in canaries {
            entries.append(InboxItem(
                id: "canary:\(provider.rawValue)", kind: .failedCanary, subject: provider.displayName, at: result.ranAt,
                reason: result.reason ?? "", lastOutput: result.answer))
        }
        entries += candidates.map { candidate in
            let request = FilingRequest(candidate)
            let evidence = request.sightings.map { sighting in
                let detail: String
                switch sighting.evidence {
                case .note(let note):
                    detail = note.evidence
                case .flag(let flag):
                    if let figure = flag.figure, let median = flag.median {
                        detail = "\(flag.signal): \(figure) / \(median)"
                    } else {
                        detail = flag.signal
                    }
                }
                return "\(sighting.item) · \(detail)"
            }.joined(separator: "\n\n")
            return InboxItem(
                id: candidate.inboxID, kind: .improvementCandidate, subject: request.target,
                repository: request.repository, at: candidate.raisedAt, reason: request.proposal,
                lastOutput: evidence, sightingCount: request.sightings.count)
        }
        return InboxState(entries: entries, actionStatus: status)
    }

    private func entry(
        for item: String, kind: InboxItem.Kind, at: Date, reason: String, rows: [String: QueueItem],
        park: ParkedItem? = nil, repository: String? = nil, attempt: String? = nil, result: ResultFacts? = nil
    ) async throws -> InboxItem {
        let proof = try await evidence(for: item, at: at, park: park)
        let row = rows[item]
        return InboxItem(
            id: "item:\(item)", kind: kind, subject: item, title: row?.title, repository: row?.repository ?? repository,
            at: at, reason: reason, lastOutput: proof.output, snapshotDiff: proof.diff,
            blockedItems: rows.values.count { $0.waitsOnItems.contains(item) }, attempt: attempt,
            branch: result?.branch, acceptance: result?.acceptance ?? [],
            builtDependencies: result?.builtDependencies ?? [], pullRequest: result?.pullRequest)
    }

    /// What a built or merge-bound result's request carries beyond its evidence (S-146).
    private struct ResultFacts {
        let branch: String?
        let acceptance: [QueueItem.Disposition]
        let builtDependencies: [String]
        let pullRequest: Int?
    }

    private func evidence(
        for item: String?, at: Date?, park: ParkedItem? = nil
    ) async throws -> (output: String?, diff: String?) {
        guard let item, let session = try await store.inboxSession(item: item, at: at, folder: park?.folder) else {
            return (nil, nil)
        }
        let folder = URL(fileURLWithPath: session.worktree)
        let output = session.lastOutput?.output.nilIfBlank ?? session.tail.last?.nilIfBlank
        // The parked commit pins the evidence. Otherwise read the item's S-20 snapshot ref.
        let ref = park?.snapshot ?? Snapshotter.ref(for: item)
        guard let commit = try? await git.commit(ref, in: folder), commit.allSatisfy(\.isHexDigit) else {
            return (output, nil)
        }
        let lines = try? await git.run(["show", "--format=", "--no-color", "--no-ext-diff", "--no-textconv", "--stat", "--patch", commit, "--"], in: folder)
        return (output, lines?.joined(separator: "\n").nilIfBlank)
    }
}

extension Store {
    /// Reads these sources on the same store turn, before any snapshot diff is fetched.
    fileprivate func inboxSources() throws
        -> ([OutcomeAction], [ParkedItem], [(Provider, CanaryResult)], [ImprovementCandidate], [String: InboxActionStatus])
    {
        let outcomes = try latestOutcomes()
        let parks = try parkedItems()
        let failed = try Provider.allCases.compactMap { provider -> (Provider, CanaryResult)? in
            guard let last = try canaryRecord(provider).last, !last.passed else { return nil }
            return (provider, last)
        }
        return try (outcomes, parks, failed, improvementCandidates(), candidateActionStatuses())
    }

    /// A runaway record names its exact folder. Other sources attach the last session before the
    /// source was written. The timestamp and row id together break same-second ties.
    func inboxSession(item: String, at: Date?, folder: String?) throws -> SessionRecord? {
        var statement = "SELECT record FROM sessions WHERE item = ?"
        var bindings: [SQLValue] = [.text(item)]
        if let folder {
            statement += " AND folder = ?"
            bindings.append(.text(folder))
        } else if let at {
            statement += " AND ended_at <= ?"
            bindings.append(.integer(Int64(at.timeIntervalSince1970.rounded(.down))))
        }
        statement += " ORDER BY ended_at DESC, id DESC LIMIT 1"
        guard let row = try open().query(statement, bindings).first, case .text(let text) = row.first else {
            return nil
        }
        return try SessionRecord.decoded(Data(text.utf8))
    }
}

private extension String {
    var nilIfBlank: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}
