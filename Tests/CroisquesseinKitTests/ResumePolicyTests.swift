import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// A queue row waiting on `waits`.
private func row(_ id: String, waitsOn waits: [String] = []) -> QueueItem {
    QueueItem(
        id: id, title: id, repository: "owner/name", itemClass: .slice, version: "v1.0.0", lane: "LOOP",
        waitsOnItems: waits, landing: "origin/master", skill: "do-slice")
}

private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func cooling(_ provider: Provider, for seconds: TimeInterval) -> ResumeAccount {
    ResumeAccount(provider: provider, eligibility: .cooling(until: start.addingTimeInterval(seconds)))
}

private func eligible(_ provider: Provider) -> ResumeAccount {
    ResumeAccount(provider: provider, eligibility: .eligible)
}

/// A repository with an item's worktree, a snapshot of its work, a store and a run folder.
private struct Setup {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let record: WorktreeRecord
    let runFolder: RunFolder

    var folder: URL { URL(fileURLWithPath: record.path, isDirectory: true) }

    static func make(item: String = "S-50") async throws -> Setup {
        let repo = try await TempRepo.make()
        let clock = ManualClock(now: start)
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let record = try await WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
            .worktree(for: item, in: repo.clone)
        return Setup(
            repo: repo, clock: clock, store: store, record: record,
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: start))
    }

    func policy(_ settings: ResumeSettings = ResumeSettings()) -> ResumePolicy {
        ResumePolicy(store: store, clock: clock, settings: settings)
    }

    /// The session that stopped at its limit on `account`, at the clock's now.
    func stopped(on account: Provider = .claudeCode) -> SessionRecord {
        SessionRecord(
            item: record.item, account: account, startedAt: clock.now, endedAt: clock.now,
            exit: .limitReached(resetsAt: nil), worktree: record.path, baseCommit: record.baseCommit)
    }

    /// Records `count` hand-offs of the item, alternating accounts, as S-22's `Resume` does.
    func handOff(_ count: Int, snapshot: String? = nil) async throws {
        let resume = Resume(git: repo.git, store: store, clock: clock, runFolder: runFolder)
        for number in 0..<count {
            var previous = stopped(on: number.isMultiple(of: 2) ? .claudeCode : .codex)
            previous.snapshot = snapshot
            _ = try await resume.prepare(previous, brief: "Do it.", to: number.isMultiple(of: 2) ? .codex : .claudeCode)
        }
    }
}

@Suite struct ResumePolicyTests {
    // MARK: Blocking others

    @Test func aStoppedItemAnotherQueuedItemDependsOnResumesAtOnceOnTheOtherEligibleAccount() async throws {
        let setup = try await Setup.make()
        let decision = try await setup.policy().decide(
            setup.stopped(on: .claudeCode), queue: [row("S-50"), row("S-51", waitsOn: ["S-50"])],
            accounts: [cooling(.claudeCode, for: 3600), eligible(.codex)])
        #expect(decision.kind == .resume)
        #expect(decision.account == .codex)
        #expect(decision.until == nil)
        #expect(decision.reason.hasPrefix("blocks S-51; claude-code cooling until "))
    }

    @Test func aBlockingItemStaysOnItsOwnAccountWhenThatOneMayTakeWork() {
        let decision = ResumePolicy.decide(
            item: "S-50", lastAccount: .claudeCode, stoppedAt: start, handoffs: 0,
            queue: [row("S-51", waitsOn: ["S-50"])], accounts: [eligible(.claudeCode), eligible(.codex)],
            settings: ResumeSettings(), now: start)
        #expect(decision.kind == .resume)
        #expect(decision.account == .claudeCode)
    }

    @Test func aBlockingItemWithNoEligibleAccountWaitsForTheFirstToBeLetTakeWork() {
        let decision = ResumePolicy.decide(
            item: "S-50", lastAccount: .claudeCode, stoppedAt: start, handoffs: 0,
            queue: [row("S-51", waitsOn: ["S-50"])], accounts: [cooling(.claudeCode, for: 7200), cooling(.codex, for: 3600)],
            settings: ResumeSettings(), now: start)
        #expect(decision.kind == .wait)
        #expect(decision.account == .codex)
        #expect(decision.until == start.addingTimeInterval(3600))
        let stuck = ResumePolicy.decide(
            item: "S-50", lastAccount: .claudeCode, stoppedAt: start, handoffs: 0,
            queue: [row("S-51", waitsOn: ["S-50"])],
            accounts: [ResumeAccount(provider: .claudeCode, eligibility: Eligibility([.paused]))],
            settings: ResumeSettings(), now: start)
        #expect(stuck.kind == .wait)
        #expect(stuck.until == nil)
        #expect(stuck.reason == "blocks S-51; no account may take it and no known reset frees one")
    }

    // MARK: Waiting for its own account

    @Test func aStoppedItemNothingDependsOnWaitsForItsOwnAccountsResetAndResumesThere() async throws {
        let setup = try await Setup.make()
        let stopped = setup.stopped(on: .claudeCode)
        let accounts = [cooling(.claudeCode, for: 3600), eligible(.codex)]
        let queue = [row("S-50"), row("S-52")]
        let waiting = try await setup.policy().decide(stopped, queue: queue, accounts: accounts)
        #expect(waiting.kind == .wait)
        #expect(waiting.account == .claudeCode)
        #expect(waiting.until == start.addingTimeInterval(3600))
        // At the reset the cooldown has ended, so its own account may take work again.
        setup.clock.advance(by: .seconds(3600))
        let resumed = try await setup.policy().decide(
            stopped, queue: queue, accounts: [eligible(.claudeCode), eligible(.codex)])
        #expect(resumed.kind == .resume)
        #expect(resumed.account == .claudeCode)
        #expect(resumed.reason == "nothing depends on it; its own account may take work")
    }

    @Test func oneWhoseWaitWouldPassTheLimitResumesOnAnyEligibleAccountWhenTheLimitIsReached() async throws {
        let setup = try await Setup.make()
        let stopped = setup.stopped(on: .claudeCode)
        let settings = ResumeSettings(waitLimitMinutes: 60)
        let accounts = [cooling(.claudeCode, for: 5 * 3600), eligible(.codex)]
        let early = try await setup.policy(settings).decide(stopped, queue: [], accounts: accounts)
        #expect(early.kind == .wait)
        #expect(early.account == nil)
        #expect(early.until == start.addingTimeInterval(3600))
        #expect(early.reason.contains("its own account's wait would pass the 60-minute limit"))
        setup.clock.advance(by: .seconds(3600))
        let atLimit = try await setup.policy(settings).decide(stopped, queue: [], accounts: accounts)
        #expect(atLimit.kind == .resume)
        #expect(atLimit.account == .codex)
        #expect(atLimit.reason.hasPrefix("the wait limit is reached; its own account's wait would pass the 60-minute limit"))
    }

    @Test func anOwnAccountWithNoKnownResetSendsTheItemElsewhereAtTheLimit() {
        let paused = ResumeAccount(provider: .claudeCode, eligibility: Eligibility([.paused]))
        let decision = ResumePolicy.decide(
            item: "S-50", lastAccount: .claudeCode, stoppedAt: start, handoffs: 1, queue: [],
            accounts: [paused, eligible(.codex)], settings: ResumeSettings(waitLimitMinutes: 0), now: start)
        #expect(decision.kind == .resume)
        #expect(decision.account == .codex)
        #expect(decision.reason.contains("its own account has no known reset (paused)"))
    }

    // MARK: The hand-off limit

    @Test func theFourthHandOffIsRefusedAndTheItemParkedWithHandOffLimitAsItsReason() async throws {
        let setup = try await Setup.make()
        try await setup.handOff(3)
        #expect(try await setup.store.handoffCount(item: "S-50") == 3)
        let decision = try await setup.policy().decide(
            setup.stopped(on: .codex), queue: [row("S-51", waitsOn: ["S-50"])],
            accounts: [eligible(.claudeCode), eligible(.codex)])
        #expect(decision.kind == .park)
        #expect(decision.account == nil)
        #expect(decision.reason == "hand-off limit: 3 of 3 hand-offs taken")
        let state = try #require(try await setup.store.latestOutcome(item: "S-50"))
        #expect(state.step == .parked)
        #expect(state.reason.hasPrefix(ResumePolicy.handoffLimitReason))
        #expect(state.outcomeName == "stopped: limit reached")
    }

    @Test func belowTheLimitTheThirdHandOffIsStillAllowed() async throws {
        let setup = try await Setup.make()
        try await setup.handOff(2)
        let decision = try await setup.policy().decide(
            setup.stopped(on: .claudeCode), queue: [row("S-51", waitsOn: ["S-50"])],
            accounts: [cooling(.claudeCode, for: 60), eligible(.codex)])
        #expect(decision.kind == .resume)
        #expect(try await setup.store.latestOutcome(item: "S-50") == nil)
        #expect(ResumePolicy.decide(
            item: "S-50", lastAccount: .claudeCode, stoppedAt: start, handoffs: 1, queue: [], accounts: [],
            settings: ResumeSettings(handoffLimit: 1), now: start).kind == .park)
    }

    @Test func aParkedItemKeepsItsWorktreeBranchAndSnapshotRef() async throws {
        let setup = try await Setup.make()
        try setup.repo.write("NOTES.md", "Planned.\n", in: setup.folder)
        _ = try await Snapshotter(git: setup.repo.git, clock: setup.clock).snapshot("S-50", worktree: setup.folder, reason: .exit)
        let snapshot = try #require(try await Snapshotter(git: setup.repo.git, clock: setup.clock).latest("S-50", in: setup.folder))
        try await setup.handOff(3, snapshot: snapshot)
        let decision = try await setup.policy().decide(setup.stopped(), queue: [], accounts: [eligible(.codex)])
        #expect(decision.kind == .park)
        #expect(FileManager.default.fileExists(atPath: setup.folder.appendingPathComponent("NOTES.md").path))
        #expect(try await setup.repo.git.commit("refs/heads/croisquessein/S-50", in: setup.repo.clone) != nil)
        #expect(try await Snapshotter(git: setup.repo.git, clock: setup.clock).latest("S-50", in: setup.folder) == snapshot)
        #expect(try await setup.store.liveWorktree(item: "S-50", repository: setup.repo.clone.path) != nil)
    }

    // MARK: Settings

    @Test func settingsStoredBeforeAFieldExistedReadItsDefaultAndTheStoreKeepsThem() async throws {
        let decoded = try JSONDecoder().decode(ResumeSettings.self, from: Data(#"{"handoffLimit":5}"#.utf8))
        #expect(decoded == ResumeSettings(waitLimitMinutes: 300, handoffLimit: 5))
        #expect(ResumeSettings(waitLimitMinutes: -5, handoffLimit: -1).waitLimit == 0)
        #expect(ResumeSettings(handoffLimit: -1).handoffs == 0)
        let setup = try await Setup.make()
        #expect(try await setup.store.resumeSettings() == ResumeSettings())
        try await setup.store.setResumeSettings(ResumeSettings(waitLimitMinutes: 90))
        #expect(try await setup.store.resumeSettings() == ResumeSettings(waitLimitMinutes: 90))
    }

    @Test func aDecisionReadsAsOneLine() {
        #expect(ResumeDecision(item: "S-50", kind: .resume, account: .codex, reason: "blocks S-51").description
            == "S-50: resume on codex (blocks S-51)")
        #expect(ResumeDecision(item: "S-50", kind: .park, reason: "hand-off limit: 3 of 3 hand-offs taken").description
            == "S-50: parked (hand-off limit: 3 of 3 hand-offs taken)")
        #expect(ResumeDecision(item: "S-50", kind: .wait, until: start, reason: "r").description
            == "S-50: wait until \(ISO8601Text.text(start)) for any eligible account (r)")
    }

    // MARK: Scenarios

    @Test func theBlockingScenarioResumesAtOnceOnCodexInTheSameWorktree() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/resume-blocking.json"))
        let resume = try #require(export.resumes?.first)
        #expect(resume.decision.kind == .resume)
        #expect(resume.decision.account == .codex)
        #expect(resume.clock == ISO8601DateFormatter().date(from: "2026-12-10T12:01:30Z"))
        #expect(export.handoffs?.map(\.bundle.to) == [.codex])
        #expect(export.sessions.map(\.exit.name) == ["limit reached", "completed"])
    }

    @Test func theWaitScenarioWaitsForClaudesResetAndResumesThere() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/resume-wait.json"))
        let resumes = try #require(export.resumes)
        #expect(resumes.map(\.decision.kind) == [.wait, .resume])
        #expect(resumes[0].decision.until == ISO8601DateFormatter().date(from: "2026-12-10T15:45:00Z"))
        #expect(resumes[1].decision.account == .claudeCode)
        #expect(resumes[1].clock == ISO8601DateFormatter().date(from: "2026-12-10T15:45:00Z"))
        #expect(export.handoffs?.map(\.bundle.to) == [.claudeCode])
    }

    @Test func theLimitScenarioParksTheItemAtItsFourthHandOffKeepingItsWork() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/resume-limit.json"))
        let resumes = try #require(export.resumes)
        #expect(resumes.map(\.decision.kind) == [.resume, .resume, .resume, .park])
        #expect(resumes.map(\.handoffsBefore) == [0, 1, 2, 3])
        let park = try #require(resumes.last)
        #expect(park.decision.reason == "hand-off limit: 3 of 3 hand-offs taken")
        #expect(park.state == "parked")
        #expect(park.worktreeExists && park.branchExists && park.snapshot != nil)
        #expect(export.handoffs?.count == 3)
    }
}
