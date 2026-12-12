import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private let now = try! Date("2026-12-31T00:00:00Z", strategy: .iso8601)

/// A store seeded with the friction fixture month (`improve/flags-month.json`) in a temporary
/// folder, evaluated on a `ManualClock` at the month's `now`.
private struct FlagsMonth {
    let folder: URL
    let store: Store
    let clock: ManualClock

    static func make() async throws -> FlagsMonth {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-friction-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        let month = try MetricsMonth.read(Repository.fixture("improve/flags-month.json"))
        try await month.seed(into: store)
        return FlagsMonth(folder: folder, store: store, clock: ManualClock(now: month.now))
    }

    func evaluate() async throws -> [SessionFriction] {
        try await FrictionCheck(store: store, clock: clock).run()
    }
}

extension [SessionFriction] {
    /// The evaluation of `item`'s session number `number`, counted from 1.
    func of(_ item: String, _ number: Int = 1) throws -> SessionFriction {
        let sessions = filter { $0.item == item }
        try #require(sessions.count >= number, "\(item) has \(sessions.count) sessions")
        return sessions[number - 1]
    }
}

/// S-60: each session's friction measured against its peers of the same class and tier.
@Suite struct FrictionFlagTests {
    @Test func aSessionAtThreeTimesItsMedianTokensGetsATokensFlagWithFigureMedianAndSample() async throws {
        let month = try await FlagsMonth.make()
        defer { try? FileManager.default.removeItem(at: month.folder) }
        let evaluations = try await month.evaluate()
        let flagged = try evaluations.of("A-05")
        #expect(flagged.flags == [FrictionFlag(
            signal: "tokens", category: .tokens, figure: 30_000, median: 10_000, sample: 4, target: "slice")])
        #expect(flagged.itemClass == "slice" && flagged.tier == 2 && flagged.factor == 2)
        #expect(flagged.skipped.isEmpty)
        // The evaluation is stored, and a later one replaces it rather than adding another.
        #expect(try await month.store.friction() == evaluations)
        try await month.evaluate()
        #expect(try await month.store.friction() == evaluations)
    }

    @Test func aSessionAtExactlyTwiceItsMedianGetsNoFlag() async throws {
        let month = try await FlagsMonth.make()
        defer { try? FileManager.default.removeItem(at: month.folder) }
        let exact = try (try await month.evaluate()).of("A-06")
        #expect(exact.flags.isEmpty && exact.skipped.isEmpty)
    }

    @Test func theSessionItselfAndSessionsOlderThanThirtyDaysAreOutsideItsMedian() async throws {
        let month = try await FlagsMonth.make()
        defer { try? FileManager.default.removeItem(at: month.folder) }
        let evaluations = try await month.evaluate()
        // A-05's peers are A-01 to A-04: neither A-05 itself nor A-00, on 1 November, is counted.
        #expect(try evaluations.of("A-05").flags.first?.sample == 4)
        // A-01's only earlier slice at tier 2 is A-00, on 1 November, more than 30 days before it.
        #expect(try evaluations.of("A-01").skipped.allSatisfy { $0.sample == 0 })
        // Left in, a session's own figure would move its median: two peers at 10 and one at 40 put
        // a session at 40 at 4x; with itself counted the median would be 25, and no flag.
        let start = now - 86_400
        func session(_ id: Int64, _ tokens: Double, at offset: TimeInterval) -> FrictionFlags.Session {
            FrictionFlags.Session(
                id: id, item: "S-\(id)", account: .codex, startedAt: start + offset, itemClass: .slice, tier: 2,
                exit: .completed, figures: [.tokens: tokens])
        }
        let flags = FrictionFlags(
            sessions: [session(1, 10, at: 0), session(2, 10, at: 60), session(3, 40, at: 120), session(4, 40, at: 180)],
            factor: 2)
        let last = flags.evaluate(flags.sessions[3])
        #expect(last.flags.map(\.median) == [10] && last.flags.map(\.sample) == [3])
        // A session that started later than this one is not among its peers.
        #expect(flags.evaluate(flags.sessions[0]).skipped.map(\.sample) == [0])
    }

    @Test func aClassAndTierWithTooFewSessionsGetsNoFlagAndRecordsWhy() async throws {
        let month = try await FlagsMonth.make()
        defer { try? FileManager.default.removeItem(at: month.folder) }
        let evaluations = try await month.evaluate()
        // CH-02's 400,000 tokens are far over CH-01's 90,000, but a chore at tier 1 has one peer.
        let few = try evaluations.of("CH-02")
        #expect(few.flags.isEmpty)
        #expect(few.skipped == FrictionMeasure.allCases.map {
            FrictionSkip(measure: $0, reason: "too few sessions", sample: 1)
        })
        #expect(MetricsQuery.minimumCount == 3)
        #expect(try evaluations.of("A-03").skipped.map(\.sample) == Array(repeating: 2, count: 5))
        #expect(try evaluations.of("A-04").skipped.isEmpty)
    }

    @Test func escalatedHandedOffAndCrashedSessionsGetDispatchDispatchAndToolingFlagsWithNoMedian() async throws {
        let month = try await FlagsMonth.make()
        defer { try? FileManager.default.removeItem(at: month.folder) }
        let evaluations = try await month.evaluate()
        let escalated = try evaluations.of("E-01", 2)
        #expect(escalated.flags == [
            FrictionFlag(signal: "escalation", category: .dispatch, target: "slice"),
            FrictionFlag(signal: "failed exit", category: .tooling, target: "slice"),
        ])
        #expect(try evaluations.of("E-01", 1).flags == [
            FrictionFlag(signal: "failed exit", category: .tooling, target: "slice"),
        ])
        #expect(try evaluations.of("H-01", 1).flags == [
            FrictionFlag(signal: "hand-off", category: .dispatch, target: "slice"),
        ])
        // The resumed session, started by no dispatch, is judged by the item's class and tier.
        let resumed = try evaluations.of("H-01", 2)
        #expect(resumed.flags.isEmpty && resumed.skipped.isEmpty && resumed.tier == 1)
        let crashed = try evaluations.of("K-01")
        #expect(crashed.flags == [FrictionFlag(signal: "crashed exit", category: .tooling, target: "slice")])
        for flag in escalated.flags + crashed.flags {
            #expect(flag.figure == nil && flag.median == nil && flag.sample == nil)
        }
    }

    @Test func withTheFactorSetToThreeATwoAndAHalfTimesSessionGetsNoFlagAtTheNextEvaluation() async throws {
        let month = try await FlagsMonth.make()
        defer { try? FileManager.default.removeItem(at: month.folder) }
        #expect(try await month.store.improvementSettings() == ImprovementSettings(flagFactor: 2))
        #expect(try (try await month.evaluate()).of("A-07").flags.map(\.figure) == [25_000])
        try await month.store.setImprovementSettings(ImprovementSettings(flagFactor: 3))
        let next = try await month.evaluate()
        #expect(try next.of("A-07").flags.isEmpty)
        // 3x is not over 3x either.
        #expect(try next.of("A-05").flags.isEmpty)
        #expect(try next.of("A-05").factor == 3)
    }

    @Test func everyFlagsTargetIsItsItemsClassAndEachMeasureHasItsCategory() async throws {
        let month = try await FlagsMonth.make()
        defer { try? FileManager.default.removeItem(at: month.folder) }
        let evaluations = try await month.evaluate()
        let flags = evaluations.flatMap { evaluation in evaluation.flags.map { (evaluation.itemClass, $0) } }
        #expect(flags.count == 9)
        for (itemClass, flag) in flags { #expect(flag.target == itemClass) }
        // A long lease wait is a tests-and-builds flag and nothing more; a long tool-call run a tokens one.
        #expect(try evaluations.of("A-08").flags == [FrictionFlag(
            signal: "lease waited", category: .testsAndBuilds, figure: 7_200, median: 300, sample: 7, target: "slice")])
        #expect(try evaluations.of("A-09").flags == [FrictionFlag(
            signal: "tool calls", category: .tokens, figure: 200, median: 40, sample: 8, target: "slice")])
        #expect(FrictionMeasure.allCases.map(\.category) == [.tokens, .tokens, .testsAndBuilds, .testsAndBuilds, .testsAndBuilds])
        #expect(ImprovementCategory.allCases.map(\.rawValue) == [
            "tests-and-builds", "tokens", "brief", "rules-and-skills", "code-health", "tooling", "dispatch",
        ])
    }

    @Test func aSessionWithoutARecordedClassOrFigureIsNotCompared() {
        let start = now - 86_400
        let peers = (1...3).map { id in
            FrictionFlags.Session(
                id: Int64(id), item: "S-\(id)", account: .codex, startedAt: start + Double(id), itemClass: .slice,
                tier: 2, exit: .completed, figures: [.tokens: 10, .leaseWaited: 0])
        }
        let unclassed = FrictionFlags.Session(
            id: 9, item: "S-9", account: .codex, startedAt: start + 60, itemClass: nil, tier: 2, exit: .crashed(reason: "x"),
            figures: [.tokens: 100])
        let waited = FrictionFlags.Session(
            id: 10, item: "S-10", account: .codex, startedAt: start + 60, itemClass: .slice, tier: 2, exit: .completed,
            figures: [.tokens: 10, .leaseWaited: 600])
        let flags = FrictionFlags(sessions: peers + [unclassed, waited], factor: 2)
        let result = flags.evaluate(unclassed)
        #expect(result.skipped == [FrictionSkip(measure: .tokens, reason: "class not recorded", sample: 0)])
        #expect(result.flags == [FrictionFlag(signal: "crashed exit", category: .tooling, target: "class not recorded")])
        // A median of nothing has no multiple to be over (D-58).
        #expect(flags.evaluate(waited).flags.isEmpty)
    }

    @Test func captureCountsToolCallsAndRecordsDecodeWithoutTheNewFigures() throws {
        let summary = ExitCapture.summarize(
            events: [
                .toolCall(id: "1", name: "Bash", arguments: #"{"command":"ls"}"#),
                .toolCall(id: "2", name: "Read", arguments: "{}"),
            ],
            lines: [], settings: CaptureSettings())
        #expect(summary.toolCalls == 2)
        let record = SessionRecord(
            item: "S-1", account: .codex, startedAt: now, endedAt: now + 60, exit: .completed, worktree: "/tmp/w",
            toolCalls: 2, leaseHeldSeconds: 30, leaseWaitedSeconds: 5)
        #expect(try SessionRecord.decoded(try record.encoded()) == record)
        let old = #"{"item":"S-1","account":"codex","startedAt":"2026-12-30T00:00:00Z","endedAt":"2026-12-30T00:01:00Z","#
            + #""exit":{"class":"completed"},"worktree":"/tmp/w"}"#
        let decoded = try SessionRecord.decoded(Data(old.utf8))
        #expect(decoded.toolCalls == nil && decoded.leaseHeldSeconds == nil && decoded.leaseWaitedSeconds == nil)
        // A decision recorded before S-60 has no class.
        let inputs = try JSONDecoder().decode(ItemInputs.self, from: Data(#"{"id":"S-1","tier":2}"#.utf8))
        #expect(inputs.itemClass == nil)
        let classed = try JSONDecoder().decode(ItemInputs.self, from: Data(#"{"id":"S-1","class":5}"#.utf8))
        #expect(classed.itemClass == .chore)
        let settings = try JSONDecoder().decode(ImprovementSettings.self, from: Data("{}".utf8))
        #expect(settings.flagFactor == 2)
        #expect(settings.refusedPush == RefusedPushSettings())
        #expect(decoded.refusedPush == nil)
    }

    @Test func theFrictionFlagsScenarioExportsEachSessionsFlagsAndTheTooFewCase() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/friction-flags.json"))
        let record = try #require(export.metrics?.first)
        #expect(record.step == "metrics ../improve/flags-month.json")
        let friction = try #require(record.friction)
        #expect(friction.count == 17)
        let flagged = try friction.of("A-05").flags.first
        #expect(flagged?.figure == 30_000 && flagged?.median == 10_000)
        #expect(try friction.of("CH-02").skipped.first?.reason == "too few sessions")
        // The scenario's own figures are S-55's, untouched by the flags.
        #expect(record.now == now && !record.metrics.accounts.isEmpty)
    }

    @Test func protectionRefusalsKeepTheFirstToolResultAndRecurOnDistinctItems() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/refused-push.json"))
        let results = try #require(export.refusedPush)
        #expect(results.count == 2)
        let repeated = try #require(results.first)
        #expect(repeated.friction.count == 3)
        #expect(repeated.friction.allSatisfy { $0.flags.count == 1 })
        #expect(repeated.candidates.isEmpty)

        let distinct = try #require(results.last)
        let first = try #require(distinct.friction.of("S-01").flags.first)
        #expect(first.category == .rulesAndSkills)
        #expect(first.target == "CLAUDE.md")
        #expect(first.refusedPush?.command == "git push origin HEAD:master")
        #expect(first.refusedPush?.message == """
            remote: error: GH006: Protected branch update failed for refs/heads/master.
            remote: error: Changes must be made through a pull request.
            """)
        #expect(try distinct.friction.of("S-03").flags.isEmpty)
        #expect(try distinct.friction.of("S-05").flags.map(\.target) == ["AGENTS.md"])

        #expect(distinct.candidates.count == 1)
        let candidate = try #require(distinct.candidates.first)
        #expect(candidate.fingerprint.category == .rulesAndSkills)
        #expect(candidate.fingerprint.target == "claude.md")
        #expect(candidate.sightings.map(\.item) == ["S-01", "S-02", "S-04"])
        #expect(candidate.sightings.first?.evidence == .flag(first))
    }

    @Test func refusalPatternsAndOrderedPathsAreEditable() throws {
        let worktree = FileManager.default.temporaryDirectory.appendingPathComponent("refusal-\(UUID())")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: worktree) }
        try FileManager.default.createDirectory(at: worktree.appendingPathComponent("RULES"), withIntermediateDirectories: true)
        try Data().write(to: worktree.appendingPathComponent("CLAUDE.md"))
        try Data().write(to: worktree.appendingPathComponent("AGENTS.md"))
        let events: [SessionEvent] = [
            .toolCall(id: "push", name: "Bash", arguments: #"{"command":"/bin/zsh -lc \"git -C '/fixture worktree' push origin master\""}"#),
            .toolResult(id: "push", isError: true, output: "unrelated output\nremote: review policy refused this update"),
        ]
        let defaults = RefusedPushSettings()
        #expect(RefusedPush.detect(events: events, worktree: worktree, settings: defaults) == nil)

        var configured = RefusedPushSettings(
            patterns: "\n REVIEW POLICY \n", instructionFiles: "../outside\nRULES\nAGENTS.md\nCLAUDE.md")
        let refusal = try #require(RefusedPush.detect(events: events, worktree: worktree, settings: configured))
        #expect(refusal.instructionFile == "AGENTS.md")
        #expect(refusal.message == "remote: review policy refused this update")

        configured.instructionFiles = "MISSING.md"
        #expect(RefusedPush.detect(events: events, worktree: worktree, settings: configured) == nil)
        configured.instructionFiles = defaults.instructionFiles
        configured.patterns = "\n  \n"
        #expect(RefusedPush.detect(events: events, worktree: worktree, settings: configured) == nil)
    }

}
