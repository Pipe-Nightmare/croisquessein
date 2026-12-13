import Foundation

/// The original evidence is retained even after more sessions reinforce the same fingerprint.
public struct ImprovementSighting: Codable, Equatable, Sendable {
    public enum Evidence: Codable, Equatable, Sendable {
        case note(ImprovementNote)
        case flag(FrictionFlag)
    }

    public let session: Int64
    public let item: String
    public let repository: String?
    public let observedAt: Date
    public let evidence: Evidence
}

/// An open candidate is one fingerprint and every sighting collected for it.
public struct ImprovementCandidate: Codable, Equatable, Sendable {
    public let fingerprint: ImprovementFingerprint
    public let raisedAt: Date
    public var sightings: [ImprovementSighting]

    public var summary: Summary { Summary(fingerprint: fingerprint, sightingCount: sightings.count) }

    public struct Summary: Codable, Equatable, Sendable {
        public let fingerprint: ImprovementFingerprint
        public let sightingCount: Int
    }
}

private struct CandidateEvidence {
    struct Item: Hashable {
        let id: String
        let repository: String?
    }

    let item: Item
    let itemClass: String?
    let notes: [ImprovementFingerprint: [ImprovementSighting]]
    let flags: [ImprovementFingerprint: [ImprovementSighting]]

    init(
        session: Int64, item: Item, worktree: String, checkout: String?, endedAt: Date, notes: ImprovementNotes?,
        friction: SessionFriction?
    ) {
        self.item = item
        itemClass = friction?.itemClass
        func sighting(_ evidence: ImprovementSighting.Evidence) -> ImprovementSighting {
            ImprovementSighting(
                session: session, item: item.id, repository: item.repository, observedAt: endedAt, evidence: evidence)
        }
        func fingerprint(_ category: ImprovementCategory, _ target: String) -> ImprovementFingerprint? {
            ImprovementFingerprint(category: category, target: target, worktree: worktree, checkout: checkout)
        }

        var literal: [ImprovementFingerprint: [ImprovementSighting]] = [:]
        var measured: [ImprovementFingerprint: [ImprovementSighting]] = [:]
        for note in notes?.notes ?? [] {
            guard let category = ImprovementCategory(rawValue: note.category.lowercased()),
                  let key = fingerprint(category, note.target) else { continue }
            literal[key, default: []].append(sighting(.note(note)))
        }
        for flag in friction?.flags ?? [] {
            guard let key = fingerprint(flag.category, flag.target) else { continue }
            // Branch-protection refusals (S-72) are direct evidence and use the note threshold.
            if flag.category == .rulesAndSkills {
                literal[key, default: []].append(sighting(.flag(flag)))
            } else {
                measured[key, default: []].append(sighting(.flag(flag)))
            }
        }
        self.notes = literal
        flags = measured
    }
}

extension Store {
    /// The candidates that should appear in a milestone or the inbox.
    public func improvementCandidates() throws -> [ImprovementCandidate] {
        try open().query("""
            SELECT record FROM improvement_candidates WHERE record IS NOT NULL AND muted_until IS NULL
            ORDER BY fingerprint
            """).compactMap { row in
                guard case .text(let record) = row.first else { return nil }
                return try JSONDecoder().decode(ImprovementCandidate.self, from: Data(record.utf8))
            }
    }

    /// Reconciles persisted evidence, including sessions captured by earlier versions of the app.
    @discardableResult
    public func refreshImprovementCandidates(at now: Date) throws -> [ImprovementCandidate] {
        let connection = try open()
        try connection.execute("BEGIN IMMEDIATE")
        do {
            try updateImprovementCandidates(at: now)
            let candidates = try improvementCandidates()
            try connection.execute("COMMIT")
            return candidates
        } catch {
            try? connection.execute("ROLLBACK")
            throw error
        }
    }

    /// Called inside the transaction that stores new evidence, so its candidate is committed with it.
    func updateImprovementCandidates(at now: Date) throws {
        let connection = try open()
        let settings = try improvementSettings()
        let cutoff = now.addingTimeInterval(-Double(max(1, settings.sightingWindowDays)) * 86_400)
        let evidence = try candidateEvidence(endedBy: now)
        let notes = Self.noteSightings(in: evidence)
        let flags = Self.flagStreaks(in: evidence, count: max(1, settings.consecutiveFlagItems))
        let fingerprints = Set(notes.keys).union(flags.keys).union(evidence.flatMap { $0.flags.keys })
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for fingerprint in fingerprints {
            let previous = try connection.query(
                """
                SELECT c.record, c.muted_until, f.row_id
                FROM improvement_candidates AS c LEFT JOIN filed_improvements AS f USING (fingerprint)
                WHERE c.fingerprint = ?
                """,
                [.text(fingerprint.key)]
            ).first
            if case .text = previous?[2] { continue }
            let muteEnd = previous.flatMap { row -> Date? in
                guard case .integer(let seconds) = row[1] else { return nil }
                return Date(timeIntervalSince1970: TimeInterval(seconds))
            }
            if let muteEnd, now <= muteEnd { continue }

            let saved: ImprovementCandidate? = if muteEnd == nil, case .text(let record) = previous?.first {
                try decoder.decode(ImprovementCandidate.self, from: Data(record.utf8))
            } else {
                nil
            }
            let recentNotes = (notes[fingerprint] ?? []).filter {
                $0.observedAt >= cutoff && $0.observedAt > (muteEnd ?? .distantPast)
            }
            let recurring = Set(recentNotes.map { CandidateEvidence.Item(id: $0.item, repository: $0.repository) })
                .count >= max(1, settings.noteSightings)
            let flagSightings = (flags[fingerprint] ?? []).flatMap { streak -> [ImprovementSighting] in
                let afterMute = streak.map { $0.filter { $0.observedAt > (muteEnd ?? .distantPast) } }
                return afterMute.allSatisfy { !$0.isEmpty } ? afterMute.flatMap { $0 } : []
            }
            guard saved != nil || recurring || !flagSightings.isEmpty else { continue }

            let raisedAt = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
            var candidate = saved ?? ImprovementCandidate(fingerprint: fingerprint, raisedAt: raisedAt, sightings: [])
            let newSightings: [ImprovementSighting]
            if saved == nil {
                newSightings = recentNotes + flagSightings
            } else {
                newSightings = (notes[fingerprint] ?? []).filter { $0.observedAt >= candidate.raisedAt }
                    + evidence.flatMap { $0.flags[fingerprint] ?? [] }.filter { $0.observedAt >= candidate.raisedAt }
            }
            let earlier = Dictionary(grouping: candidate.sightings, by: \.session)
            candidate.sightings += newSightings.filter { earlier[$0.session]?.contains($0) != true }
            candidate.sightings.sort { ($0.observedAt, $0.session) < ($1.observedAt, $1.session) }
            if candidate == saved { continue }
            try connection.query(
                """
                INSERT INTO improvement_candidates (fingerprint, record) VALUES (?, ?)
                ON CONFLICT (fingerprint) DO UPDATE SET record = excluded.record, muted_until = NULL
                """,
                [.text(fingerprint.key), .text(String(decoding: try encoder.encode(candidate), as: UTF8.self))])
        }
    }

    private func candidateEvidence(endedBy now: Date) throws -> [CandidateEvidence] {
        let rows = try open().query("""
            SELECT s.id, s.item, s.ended_at, json_extract(s.record, '$.worktree'), s.sizing_repository,
                   n.record, f.record
            FROM sessions AS s
            LEFT JOIN improvement_notes AS n ON n.session_id = s.id
            LEFT JOIN friction AS f ON f.session_id = s.id
            WHERE s.ended_at <= ? AND (
                CASE WHEN json_valid(n.record) THEN json_array_length(n.record, '$.notes') > 0
                     ELSE n.record IS NOT NULL END OR f.record IS NOT NULL)
            ORDER BY s.started_at, s.id
            """, [.integer(Int64(now.timeIntervalSince1970.rounded(.down)))])
        guard !rows.isEmpty else { return [] }
        let checkoutsByWorktree = Dictionary(
            try worktrees().map { ($0.path, $0.repository) }, uniquingKeysWith: { first, _ in first })
        let decoder = JSONDecoder()
        return rows.compactMap { row in
            guard case .integer(let id) = row[0], case .text(let item) = row[1],
                  case .integer(let endedAt) = row[2], case .text(let worktree) = row[3] else { return nil }
            let checkout = checkoutsByWorktree[worktree]
            let repository: String? = if case .text(let name) = row[4] { name } else { checkout }
            // Old evidence is optional. A bad row must not roll back a new session or
            // discard the other source of evidence for the same item.
            var notes: ImprovementNotes?
            var friction: SessionFriction?
            if case .text(let text) = row[5] {
                do { notes = try decoder.decode(ImprovementNotes.self, from: Data(text.utf8)) }
                catch { NSLog("Croisquessein: unreadable notes for session %lld: %@", id, String(describing: error)) }
            }
            if case .text(let text) = row[6] {
                do { friction = try SessionFriction.decoded(text) }
                catch { NSLog("Croisquessein: unreadable flags for session %lld: %@", id, String(describing: error)) }
            }
            return CandidateEvidence(
                session: id, item: .init(id: item, repository: repository), worktree: worktree, checkout: checkout,
                endedAt: Date(timeIntervalSince1970: TimeInterval(endedAt)), notes: notes, friction: friction)
        }
    }

    private static func noteSightings(in evidence: [CandidateEvidence]) -> [ImprovementFingerprint: [ImprovementSighting]] {
        evidence.reduce(into: [:]) { result, session in
            for (fingerprint, sightings) in session.notes { result[fingerprint, default: []] += sightings }
        }
    }

    private static func flagStreaks(in evidence: [CandidateEvidence], count: Int)
        -> [ImprovementFingerprint: [[[ImprovementSighting]]]]
    {
        var classes: [String: [CandidateEvidence.Item]] = [:]
        var seen: [String: Set<CandidateEvidence.Item>] = [:]
        var flags: [String: [CandidateEvidence.Item: [ImprovementFingerprint: [ImprovementSighting]]]] = [:]
        for session in evidence {
            guard let itemClass = session.itemClass else { continue }
            if seen[itemClass, default: []].insert(session.item).inserted {
                classes[itemClass, default: []].append(session.item)
            }
            for (fingerprint, sightings) in session.flags {
                flags[itemClass, default: [:]][session.item, default: [:]][fingerprint, default: []] += sightings
            }
        }
        var streaks: [ImprovementFingerprint: [[[ImprovementSighting]]]] = [:]
        for (itemClass, items) in classes where items.count >= count {
            let latest = items.suffix(count)
            guard let last = latest.last, let classFlags = flags[itemClass] else { continue }
            for fingerprint in (classFlags[last] ?? [:]).keys {
                let streak = latest.compactMap { classFlags[$0]?[fingerprint] }
                if streak.count == count { streaks[fingerprint, default: []].append(streak) }
            }
        }
        return streaks
    }
}
