import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private let repository = "example/effects"
private let fixtureRow = "B-65"

@Suite struct EffectCheckTests {
    @Test func fixtureExportsMovedNotMovedAndTooFewWithTheirFigures() async throws {
        let export = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/improvement-effects.json"))
        let checks = try #require(export.improvementEffects)
        #expect(checks.map(\.verdict) == [.moved, .notMoved, .tooFewItems])
        #expect(checks.map { $0.baseline?.figures } == [[100], [0.2], [100]])
        #expect(checks.map { $0.after?.items } == [10, 10, 4])
        #expect(checks.map { $0.after?.figures } == [[70], [0.2], [70]])
        let snapshot = CroisquesseinSnapshot(improvements: ImprovementState(checks: checks))
        #expect(try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(snapshot)) == snapshot)
        #expect(try CroisquesseinSnapshot.decode(from: Data(#"{"version":1}"#.utf8)).improvements == nil)
    }

    @Test func beforeIsFrozenAtAcceptanceAndQueueMustRemoveTheFiledRowAtAFreshBoundary() async throws {
        let bench = try Bench()
        defer { bench.cleanup() }
        let acceptedAt = bench.clock.now
        try await bench.sessions("older", 3, ending: acceptedAt - 31 * 86_400, tokens: 900)
        try await bench.sessions("before", 3, ending: acceptedAt - 60, tokens: 100)
        let key = try await bench.accept(.tokens)
        // Arriving after acceptance, even if dated earlier, cannot change the stored baseline.
        try await bench.sessions("late", 3, ending: acceptedAt - 60, tokens: 900)
        bench.clock.advance(by: .seconds(600))
        let appeared = QueueItem(id: fixtureRow, title: "Fixture filing", repository: repository, itemClass: .chore,
                                 version: "1.0", lane: "IMPROVE", landing: "pull request", skill: "fix-issue")
        var queue = QueueState(items: [appeared], queueRead: CommandRead(isSet: true, readAt: bench.clock.now))
        try await bench.store.observeImprovementBoundary(queue)
        #expect(try await bench.effect().verdict == .waitingForChange)
        #expect(try await bench.check.markLanded(key) == false)
        try await bench.sessions("gap", 10, ending: bench.clock.now + 10, tokens: 40)

        bench.clock.advance(by: .seconds(600))
        queue.items = []
        queue.queueRead.failure = CommandFailure(at: bench.clock.now, problem: .unreadable("fixture stale"))
        try await bench.store.observeImprovementBoundary(queue)
        #expect(try await bench.effect().verdict == .waitingForChange)

        queue.queueRead = CommandRead(isSet: true, readAt: bench.clock.now)
        queue.refusedItems = [Refusal(index: 0, id: fixtureRow, reason: "fixture invalid")]
        try await bench.store.observeImprovementBoundary(queue)
        #expect(try await bench.effect().verdict == .waitingForChange)

        queue.refusedItems = []
        let landedAt = bench.clock.now
        try await bench.store.observeImprovementBoundary(queue)
        bench.clock.advance(by: .seconds(600))
        // Starts before the change and ends after it.
        try await bench.sessions("crossing", 1, ending: landedAt + 5, tokens: 900)
        try await bench.sessions("after", 10, ending: landedAt + 60, tokens: 70)
        queue.queueRead.readAt = bench.clock.now
        try await bench.store.observeImprovementBoundary(queue)
        let effect = try await bench.effect()
        #expect(effect.landedAt == landedAt)
        #expect(effect.baseline == .init(items: 3, figures: [100]))
        #expect(effect.after == .init(items: 10, figures: [70]))
        #expect(effect.verdict == .moved)
    }

    @Test func rulesWaitForANewWrittenHashAndCompareOnlyThatConfiguration() async throws {
        let bench = try Bench()
        defer { bench.cleanup() }
        try await bench.render("old")
        try await bench.sessions("baseline", 4, ending: bench.clock.now - 60, sha: "old", failed: 2)
        let key = try await bench.accept(.rulesAndSkills)
        bench.clock.advance(by: .seconds(600))
        try await bench.render("old")
        try await bench.render("unwritten", written: false)
        #expect(try await bench.effect().verdict == .waitingForChange)
        #expect(try await bench.check.markLanded(key) == false)
        bench.clock.advance(by: .seconds(600))
        let started = bench.clock.now
        try await bench.render("next")
        bench.clock.advance(by: .seconds(600))
        try await bench.render("later")
        try await bench.sessions("after", 10, ending: bench.clock.now - 30, sha: "next")
        try await bench.sessions("other", 10, ending: bench.clock.now - 30, sha: "later", failed: 10)
        let effect = try await bench.effect()
        #expect(effect.landedAt == started)
        #expect(effect.baseline == .init(items: 4, figures: [0.5], configSHA: "old"))
        #expect(effect.after == .init(items: 10, figures: [1], configSHA: "next"))
        #expect(effect.verdict == .moved)
    }

    @Test(arguments: [(failed: 6, verdict: ImprovementEffect.Verdict.wrongWay),
                      (failed: 5, verdict: ImprovementEffect.Verdict.notMoved),
                      (failed: 4, verdict: ImprovementEffect.Verdict.moved)])
    func manualMarkStartsToolingComparison(failed: Int, verdict: ImprovementEffect.Verdict) async throws {
        let bench = try Bench()
        defer { bench.cleanup() }
        try await bench.sessions("before", 10, ending: bench.clock.now - 60, failed: 5)
        let key = try await bench.accept(.tooling)
        #expect(try await bench.effect().canMarkLanded)
        #expect(try await bench.check.markLanded("unknown") == false)
        bench.clock.advance(by: .seconds(600))
        let start = bench.clock.now
        #expect(try await bench.check.markLanded(key))
        bench.clock.advance(by: .seconds(600))
        #expect(try await bench.check.markLanded(key) == false)
        try await bench.sessions("after", 10, ending: bench.clock.now - 60, failed: failed)
        let effect = try await bench.effect()
        #expect(effect.landedAt == start)
        #expect(effect.baseline?.figures == [0.5])
        #expect(effect.after?.figures == [Double(failed) / 10])
        #expect(effect.verdict == verdict)
        #expect(!effect.canMarkLanded)
        #expect(try await bench.store.decisions(item: fixtureRow).last?.reason
                == "improvement marked landed by the person at the Mac")
    }

    @Test func codeHealthMatchesFullPathsAndIncludesAllSessionsOfThoseItems() async throws {
        let bench = try Bench()
        defer { bench.cleanup() }
        try await bench.store.setImprovementSettings(ImprovementSettings(effectItems: 3))
        try await bench.sessions("before", 3, ending: bench.clock.now - 60, tokens: 100, path: "src/Peer.swift")
        try await bench.sessions("wrong-file", 3, ending: bench.clock.now - 60, tokens: 800, path: "other/Peer.swift")
        let key = try await bench.accept(.codeHealth, target: "src/Peer.swift")
        bench.clock.advance(by: .seconds(600))
        #expect(try await bench.check.markLanded(key))
        bench.clock.advance(by: .seconds(600))
        try await bench.sessions("not-prefix", 10, ending: bench.clock.now - 60, tokens: 600, path: "src/Peer.swift.bak")
        try await bench.sessions("right", 2, ending: bench.clock.now - 60, tokens: 55, path: "src/Peer.swift")
        #expect(try await bench.effect().after?.items == 2)
        #expect(try await bench.effect().verdict == .tooFewItems)
        try await bench.sessions("rename", 1, ending: bench.clock.now - 60, tokens: 70, path: "src/{Old => Peer}.swift")
        try await bench.sessions("rename", 1, ending: bench.clock.now - 120, tokens: 30, path: "src/Other.swift",
                                 failed: 1)
        let effect = try await bench.effect()
        #expect(effect.baseline?.figures == [100])
        #expect(effect.after?.items == 3)
        #expect(effect.after?.figures == [70])
        #expect(effect.verdict == .moved)
    }

    @Test func theSharedMinimumAndStrictMarginStillApplyWhenSettingsChange() async throws {
        let bench = try Bench()
        defer { bench.cleanup() }
        try await bench.store.setImprovementSettings(ImprovementSettings(effectItems: 1))
        try await bench.sessions("before", 3, ending: bench.clock.now - 60, tokens: 100)
        let key = try await bench.accept(.tokens)
        bench.clock.advance(by: .seconds(600))
        #expect(try await bench.check.markLanded(key))
        bench.clock.advance(by: .seconds(600))
        try await bench.sessions("after", 2, ending: bench.clock.now - 60, tokens: 90)
        #expect(try await bench.effect().verdict == .tooFewItems)
        try await bench.sessions("last", 1, ending: bench.clock.now - 60, tokens: 90)
        #expect(try await bench.effect().verdict == .notMoved)
        try await bench.store.setImprovementSettings(ImprovementSettings(effectItems: 3, effectMarginPercent: 9))
        #expect(try await bench.effect().verdict == .moved)
    }

    @Test func leaseTimeNeedsRecordedMeasurementsAndUsesCompletedItems() async throws {
        let bench = try Bench()
        defer { bench.cleanup() }
        try await bench.store.setImprovementSettings(ImprovementSettings(effectItems: 3))
        try await bench.sessions("before", 3, ending: bench.clock.now - 60, leaseHeld: 60, failed: 1)
        let key = try await bench.accept(.testsAndBuilds)
        bench.clock.advance(by: .seconds(600))
        #expect(try await bench.check.markLanded(key))
        bench.clock.advance(by: .seconds(600))
        try await bench.sessions("after", 3, ending: bench.clock.now - 60, leaseHeld: 60)
        #expect(try await bench.effect().baseline?.figures == [90])
        #expect(try await bench.effect().after?.figures == [60])
        #expect(try await bench.effect().verdict == .moved)
        try await bench.sessions("not measured", 1, ending: bench.clock.now - 30)
        #expect(try await bench.effect().after?.figures == nil)
        #expect(try await bench.effect().verdict == .tooFewItems)
    }

    @Test func dispatchChecksBothRatesAndTreatsDeteriorationFromZeroAsWrongWay() async throws {
        let bench = try Bench()
        defer { bench.cleanup() }
        try await bench.store.setImprovementSettings(ImprovementSettings(effectItems: 3))
        try await bench.sessions("before", 3, ending: bench.clock.now - 60)
        let key = try await bench.accept(.dispatch)
        bench.clock.advance(by: .seconds(600))
        #expect(try await bench.check.markLanded(key))
        bench.clock.advance(by: .seconds(600))
        try await bench.sessions("after", 3, ending: bench.clock.now - 60)
        for offset in [30.0, 20.0] {
            try await bench.store.recordTierFailure(TierFailure(
                item: "after-0", repository: repository, tier: 1, reason: "fixture failure", at: bench.clock.now - offset))
        }
        let effect = try await bench.effect()
        #expect(effect.baseline?.figures == [0, 0])
        #expect(effect.after?.figures == [1.0 / 3, 0])
        #expect(effect.verdict == .wrongWay)
    }

    @Test func preMigrationFilingsKeepTheirIdentityAndHaveNoInventedBaseline() async throws {
        let bench = try Bench(migrations: Array(Schema.migrations.dropLast()))
        defer { bench.cleanup() }
        try await bench.store.seedLegacyEffect()
        await bench.store.close()
        let migrated = try Store(folder: bench.folder)
        let check = EffectCheck(store: migrated, clock: bench.clock)
        let record = try #require(try await check.state().checks.first)
        #expect(record.rowID == "B-09")
        #expect(record.category == .tooling)
        #expect(record.target == "old:command")
        #expect(record.baseline == nil)
        #expect(record.after == nil)
        #expect(record.verdict == .tooFewItems)
        #expect(!record.canMarkLanded)
    }

    @Test func oldSettingsDefaultTheItemsAndMargin() throws {
        let settings = try JSONDecoder().decode(ImprovementSettings.self, from: Data("{}".utf8))
        #expect(settings.effectItems == 10)
        #expect(settings.effectMarginPercent == 10)
        let changed = ImprovementSettings(turnsPerMilestone: 0, effectItems: 6, effectMarginPercent: 15)
        #expect(try JSONDecoder().decode(ImprovementSettings.self, from: JSONEncoder().encode(changed)) == changed)
    }
}

private struct Bench {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("croisquessein-effects-\(UUID().uuidString)", isDirectory: true)
    let clock = ManualClock()
    let store: Store

    init(migrations: [Migration] = Schema.migrations) throws {
        store = try Store(folder: folder, migrations: migrations)
    }

    var check: EffectCheck { EffectCheck(store: store, clock: clock) }

    func cleanup() { try? FileManager.default.removeItem(at: folder) }

    func effect() async throws -> ImprovementEffect {
        try #require(try await check.state().checks.first)
    }

    func accept(_ category: ImprovementCategory, target: String = "slice") async throws -> String {
        let fingerprint = try #require(ImprovementFingerprint(category: category, target: target, worktree: ""))
        let candidate = ImprovementCandidate(
            fingerprint: fingerprint, raisedAt: clock.now, sightings: [
                ImprovementSighting(session: 1, item: "S-01", repository: repository, observedAt: clock.now,
                                    evidence: .flag(FrictionFlag(signal: "fixture", category: category, target: target))),
            ])
        try await store.insertEffectFixture(candidate, filedAs: fixtureRow, at: clock.now)
        return fingerprint.key
    }

    func sessions(
        _ prefix: String, _ count: Int, ending date: Date, tokens: Int = 100, path: String? = nil,
        sha: String? = nil, leaseHeld: Double? = nil, failed failures: Int = 0
    ) async throws {
        for index in 0..<count {
            let item = "\(prefix)-\(index)"
            let failed = index < failures
            try await store.recordSession(SessionRecord(
                item: item, account: index.isMultiple(of: 2) ? .codex : .claudeCode,
                startedAt: date - 30, endedAt: date,
                exit: failed ? .failed(reason: "fixture failed") : .completed,
                worktree: "", diffstat: path.map { " \($0) | 5 +++--\n 1 file changed" } ?? "",
                tokens: TokenCounts(input: tokens), configCommit: sha.map { SourceCommit(sha: $0, dirty: false) },
                leaseHeldSeconds: leaseHeld))
            if !failed {
                try await store.recordOutcomes([OutcomeAction(item: item, outcome: .landed, step: .closed,
                                                             reason: "fixture landing", at: date)])
            }
        }
    }

    func render(_ sha: String, written: Bool = true) async throws {
        try await store.recordTargetRender(
            TargetState(renderedAt: clock.now, written: written, commit: SourceCommit(sha: sha, dirty: false),
                        readsInPlace: false), source: "/fixture/config", for: .codex)
    }
}

private extension Store {
    func seedLegacyEffect() throws {
        try open().execute("""
            INSERT INTO improvement_candidates (fingerprint) VALUES ('tooling|old:command');
            INSERT INTO filed_improvements (fingerprint, row_id, repository, filed_at)
                VALUES ('tooling|old:command', 'B-09', 'example/effects', 1000);
            """)
    }
}
