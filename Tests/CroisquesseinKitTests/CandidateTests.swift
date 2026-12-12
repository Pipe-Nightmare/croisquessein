import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

struct CandidateTests {
    @Test func pathsUseTheRepositoryRelativeTarget() throws {
        let first = ImprovementFingerprint(
            category: .codeHealth, target: "/worktree-a/Sources/X.swift:88", worktree: "/worktree-a")
        let second = ImprovementFingerprint(
            category: .codeHealth, target: "/worktree-b/Sources/X.swift:120", worktree: "/worktree-b")
        let relative = ImprovementFingerprint(
            category: .codeHealth, target: "./Sources/X.swift//", worktree: "/worktree-a")
        let checkout = ImprovementFingerprint(
            category: .codeHealth, target: "/main checkout/Sources/X.swift:5", worktree: "/worktree-a",
            checkout: "/main checkout")
        #expect(first?.key == "code-health|sources/x.swift")
        #expect(first == second && second == relative && relative == checkout)
        #expect(ImprovementFingerprint(
            category: .codeHealth, target: "/worktree-abc/X.swift:8", worktree: "/worktree-a")?.target
            == "/worktree-abc/x.swift")
        #expect(ImprovementFingerprint(
            category: .tooling, target: "curl localhost:8123", worktree: "")?.target == "curl localhost:8123")
        #expect(ImprovementFingerprint(category: .tooling, target: " ", worktree: "") == nil)
    }

    @Test func distinctItemsRaiseOnceAndLaterSightingsKeepTheirOriginalEvidence() async throws {
        let fixture = try CandidateFixture()
        _ = try await fixture.note("S-1", worktree: "/worktree-a", line: 88)
        _ = try await fixture.note("S-1", worktree: "/worktree-a", line: 89)
        _ = try await fixture.note("S-2", worktree: "/worktree-b", line: 120)
        #expect(try await fixture.store.improvementCandidates().isEmpty)
        _ = try await fixture.note("S-3", worktree: "/worktree-c", line: 4)
        let opened = try #require(try await fixture.store.improvementCandidates().only)
        #expect(opened.fingerprint.key == "code-health|sources/x.swift")
        #expect(opened.sightings.map(\.item) == ["S-1", "S-1", "S-2", "S-3"])
        let lastSession = try await fixture.note("S-4", worktree: "/worktree-d", line: 12)
        let refreshed = try #require(try await fixture.store.refreshImprovementCandidates(at: fixture.clock.now).only)
        #expect(refreshed.sightings.count == 5)
        #expect(refreshed.raisedAt == opened.raisedAt)
        let last = try #require(refreshed.sightings.last)
        #expect(last.session == lastSession)
        guard case .note(let note) = last.evidence else {
            Issue.record("expected the original note")
            return
        }
        #expect(note.evidence == "Sources/X.swift:12")
        #expect(note.target == "/worktree-d/Sources/X.swift:12")
    }

    @Test func expiredSightingsDoNotContributeAndChangingSettingsChangesTheCutoff() async throws {
        let fixture = try CandidateFixture()
        _ = try await fixture.note("S-1")
        fixture.clock.advance(by: .seconds(29 * 86_400))
        _ = try await fixture.note("S-2")
        fixture.clock.advance(by: .seconds(2 * 86_400))
        _ = try await fixture.note("S-3")
        #expect(try await fixture.store.improvementCandidates().isEmpty)
        try await fixture.store.setImprovementSettings(ImprovementSettings(sightingWindowDays: 31))
        let refreshed = try #require(try await fixture.store.refreshImprovementCandidates(at: fixture.clock.now).only)
        #expect(refreshed.sightings.map(\.item) == ["S-1", "S-2", "S-3"])
    }

    @Test func aClearItemBreaksTheStreakWhileAnotherClassDoesNot() async throws {
        let fixture = try CandidateFixture()
        try await fixture.flag("S-1")
        try await fixture.flag("S-2", raised: false)
        try await fixture.flag("S-3")
        try await fixture.flag("S-3")
        try await fixture.flag("H-1", itemClass: "chore", raised: false)
        try await fixture.flag("S-4")
        #expect(try await fixture.store.improvementCandidates().isEmpty)

        try await fixture.flag("S-5")
        let candidate = try #require(try await fixture.store.improvementCandidates().only)
        #expect(candidate.fingerprint.key == "tokens|slice")
        #expect(candidate.sightings.map(\.item) == ["S-3", "S-3", "S-4", "S-5"])
        guard case .flag(let flag) = candidate.sightings[0].evidence else {
            Issue.record("expected the original flag")
            return
        }
        #expect(flag.figure == 300 && flag.median == 100)
    }

    @Test func mutingDiscardsEarlierEvidenceAndBranchProtectionUsesNoteRecurrence() async throws {
        let fixture = try CandidateFixture()
        let muteEnd = Int64(fixture.clock.now.timeIntervalSince1970) + 5
        try await fixture.store.execute(
            "INSERT INTO improvement_candidates (fingerprint, muted_until) VALUES ('rules-and-skills|claude.md', \(muteEnd))")
        try await fixture.flag("S-1", category: .rulesAndSkills)
        try await fixture.flag("S-2", category: .rulesAndSkills)
        try await fixture.flag("S-3", category: .rulesAndSkills)
        #expect(try await fixture.store.improvementCandidates().isEmpty)

        fixture.clock.advance(by: .seconds(5))
        try await fixture.store.setImprovementSettings(ImprovementSettings(noteSightings: 2, consecutiveFlagItems: 4))
        try await fixture.flag("S-4", category: .rulesAndSkills)
        try await fixture.flag("S-5", raised: false)
        #expect(try await fixture.store.improvementCandidates().isEmpty)
        try await fixture.flag("S-6", category: .rulesAndSkills)
        let candidate = try #require(try await fixture.store.improvementCandidates().only)
        #expect(candidate.fingerprint.key == "rules-and-skills|claude.md")
        #expect(candidate.sightings.map(\.item) == ["S-4", "S-6"])
    }

    @Test func attendedMilestoneListsTheCandidateBesideTheUsualChoices() async throws {
        let result = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/candidates.json"))
        let run = try #require(result.unattended?.only)
        let candidate = try #require(run.improvementCandidates?.only)
        #expect(candidate.fingerprint.key == "code-health|sources/x.swift")
        #expect(candidate.sightings.map(\.item) == ["S-901", "S-902", "S-903"])
        let evidence = candidate.sightings.compactMap { sighting in
            if case .note(let note) = sighting.evidence { return note.evidence }
            return nil
        }
        #expect(evidence == Array(repeating: "Sources/X.swift:88", count: 3))

        let checkpoints = try #require(run.checkpoints)
        #expect(checkpoints.map(\.takenBeforeAnswer) == [0, 3])
        #expect(checkpoints.map(\.waitedForAnswer) == [true, true])
        let review = try #require(checkpoints.last?.checkpoint)
        #expect(review.answers == [.proceed, .replan, .stop])
        guard case .digest(let digest) = review.content else {
            Issue.record("expected the terminal milestone digest")
            return
        }
        #expect(digest.improvementCandidates == [candidate.summary])
        #expect(run.digests == [digest])
        #expect(run.stop.kind == .bound)
    }

    @Test func unattendedMilestoneLogsTheCandidateAndKeepsWorking() async throws {
        let result = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/candidates-unattended.json"))
        let run = try #require(result.unattended?.only)
        #expect(run.checkpoints == nil)
        #expect(run.items.last?.item == "S-906")
        #expect(run.stop.kind == .bound)

        let candidate = try #require(run.improvementCandidates?.only)
        #expect(candidate.sightings.count == 6)
        let digests = try #require(run.digests)
        #expect(digests.map(\.taken) == [5, 6])
        let atFive = try #require(digests.first?.improvementCandidates?.only)
        #expect(atFive.fingerprint == candidate.fingerprint)
        #expect(atFive.sightingCount == 5)
        #expect(digests.last?.improvementCandidates == [candidate.summary])
    }

    @Test func earlierSettingsApplyTheDefaultRecurrenceRules() throws {
        let settings = try JSONDecoder().decode(ImprovementSettings.self, from: Data(#"{"flagFactor":3}"#.utf8))
        #expect(settings == ImprovementSettings(flagFactor: 3))
        let digest = try JSONDecoder().decode(MilestoneDigest.self, from: Data("""
            {"taken":5,"sinceGate":5,"intervalReached":true,"decisions":[],"awaitingAcceptance":[]}
            """.utf8))
        #expect(digest.improvementCandidates == nil)
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}

private final class CandidateFixture {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("candidates-\(UUID())")
    let store: Store
    let clock = ManualClock()

    init() throws { store = try Store(folder: folder) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func note(_ item: String, worktree: String = "/worktree", line: Int = 8) async throws -> Int64 {
        let receipt = """
            ## Improvements
            - Category: code-health
              Observation: The same path needs repeated investigation
              Evidence: Sources/X.swift:\(line)
              Proposal: Clarify its entry point
              Target: \(worktree)/Sources/X.swift:\(line)
            """
        return try await session(item, worktree: worktree, receipt: receipt)
    }

    func flag(
        _ item: String, itemClass: String = "slice", raised: Bool = true, category: ImprovementCategory = .tokens
    ) async throws {
        let id = try await session(item, worktree: "/worktree/\(item)", receipt: nil)
        let flag = if category == .rulesAndSkills {
            FrictionFlag(signal: "refused push", category: category, target: "CLAUDE.md")
        } else {
            FrictionFlag(signal: "tokens", category: category, figure: 300, median: 100, sample: 4, target: itemClass)
        }
        let evaluation = SessionFriction(
            session: id, item: item, account: .codex, startedAt: clock.now,
            itemClass: itemClass, tier: 2, factor: 2, flags: raised ? [flag] : [])
        try await store.recordFriction([evaluation], at: clock.now)
        clock.advance(by: .seconds(1))
    }

    private func session(_ item: String, worktree: String, receipt: String?) async throws -> Int64 {
        try await store.recordSession(SessionRecord(
            item: item, account: .codex, startedAt: clock.now, endedAt: clock.now, exit: .completed,
            receipt: receipt, worktree: worktree))
    }
}
