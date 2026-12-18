import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let sessionsState = Repository.fixture("state/workspace-147.json")
private let run = "run-20261218T090000Z"
private let parkedResult = "00000000-0000-4000-8000-000000000477"
private let storedOnly = "00000000-0000-4000-8000-000000000460"
private let firstSessionResult = "00000000-0000-4000-8000-000000000450"
private let checkpoint = "4f2a9c1e7b0d3a5f8c2e6b9d1a4f7c0e3b6d9a2f"

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func fixture() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: sessionsState))
}

private func worker(_ item: String, in model: SessionRunsModel) throws -> SessionRunsModel.Worker {
    try #require(model.workers.first { $0.item == item })
}

/// The isolated harness of WORKSPACE.md for live sessions: the engine's own `LiveSessions`, fed real
/// supervisions of a fake CLI's sessions through a fake git, so the Sessions model reads what the
/// engine would publish as a worker is interrupted, handed off, resumed and parked.
private struct LiveBench {
    let folder: URL
    let git: Git
    let store: Store
    let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
    let live: LiveSessions
    let events = AsyncStream.makeStream(of: SessionEvent.self)

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-147-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = try Store(folder: folder.appendingPathComponent("store", isDirectory: true))
        git = Git(runner: FakeProcessRunner { _ in .exits(0) }, environment: Git.environment(home: folder))
        live = LiveSessions(git: git)
    }

    func close() {
        events.continuation.finish()
        try? FileManager.default.removeItem(at: folder)
    }

    /// One session of `item` with its own transcript, already printing `lines`.
    func session(_ item: String, lines: [String]) -> AgentSession {
        let transcript = SessionTranscript()
        lines.forEach(transcript.append)
        return AgentSession(item: item, processGroup: 0, events: events.stream, transcript: transcript, usage: TokenMeter())
    }

    func supervise(_ session: AgentSession) -> RunawaySupervision {
        let capture = ExitCapture(
            git: git, store: store, clock: clock, settings: CaptureSettings(),
            runFolder: RunFolder(root: folder.appendingPathComponent("runs"), startedAt: clock.now))
        let adapter = CodexAdapter(
            executable: Repository.fixture("bin/codex"), runner: SystemProcessRunner(), clock: clock,
            environment: Git.environment(home: folder),
            policy: EnvironmentPolicy(provider: .codex).allowing(["CROISQUESSEIN_FIXTURE"]))
        return RunawayMonitor(capture: capture, lease: NoLease())
            .supervise(session, adapter: adapter, worktree: folder, baseCommit: nil, startedAt: clock.now)
    }

    func date(_ minutes: Int) -> Date { clock.now.addingTimeInterval(Double(minutes * 60)) }

    /// The record a session leaves when it ends with `exit` at `checkpoint`.
    func record(_ item: String, exit: ExitClass, checkpoint: String?, tail: [String], at minutes: Int) -> SessionRecord {
        var record = SessionRecord(
            item: item, account: .claudeCode, startedAt: date(0), endedAt: date(minutes), exit: exit,
            worktree: folder.path)
        record.checkpointHead = checkpoint
        record.tail = tail
        return record
    }

    /// The Sessions model over what the engine publishes now, at `minutes`.
    func model(at minutes: Int, focus: String? = nil) async -> SessionRunsModel {
        var snapshot = CroisquesseinSnapshot.empty
        snapshot.now = date(minutes)
        snapshot.sessions = await live.state
        return SessionRunsModel(snapshot: snapshot, focus: focus)
    }
}

private struct NoLease: LeaseStatusAdapter {
    func status(worktree: URL) async -> LeaseStatus { .read([]) }
}

@MainActor @Suite(.serialized) struct Workspace147Tests {
    // MARK: Workers by run

    @Test func twoWorkersShowWhatEachRunsOnAndWaitsFor() throws {
        let model = SessionRunsModel(snapshot: try fixture())
        #expect(model.runs.map(\.run) == [run])
        #expect(model.runs.first?.state == .running)
        #expect(model.workers.map(\.item) == ["beta/S-50", "alpha/S-41", "alpha/S-77"])
        #expect(model.runningCount == 2)

        let building = try worker("alpha/S-41", in: model)
        let row = building.current.row
        #expect(row.name == "Claude Code" && row.item == "alpha/S-41" && row.status == .running)
        #expect(row.elapsedText(locale: Locale(identifier: "en")) == "48 minutes")
        #expect(row.tokensText(locale: Locale(identifier: "en")) == "182,340")
        #expect(row.tail == ["Building CroisquesseinUI", "Compiling ResultsPreview.swift", "Running ResultsPreviewTests"])
        #expect(row.filesText(locale: Locale(identifier: "en")) == "4 files" && row.linesText == "+156 \u{2212}12")
        #expect(row.lease == RemoteSessionsState.Lease(state: .holding, kind: "build"))
        #expect(row.worktree == URL(fileURLWithPath: "/fixtures/worktrees/alpha-S-41", isDirectory: true))
        #expect(building.repository == "example/alpha")
        #expect(building.earlier.isEmpty && building.resumedFrom == nil)

        let resumed = try worker("beta/S-50", in: model)
        #expect(resumed.current.row.name == "Codex")
        #expect(resumed.current.row.lease.text(locale: Locale(identifier: "en")) == "Waiting for the ui-gate lease"
            || resumed.current.row.lease.state == .waiting)
        #expect(!resumed.current.row.breathes)
        #expect(resumed.current.row.worktree?.path == "/fixtures/worktrees/beta-S-50")
    }

    @Test func workersGroupByRunAndABookedStartIsNoWorker() throws {
        var snapshot = try fixture()
        var outside = LiveSession(item: "gamma/S-9", provider: .codex, status: .running, startedAt: snapshot.now)
        outside.repository = "example/gamma"
        let earlierRun = LiveSession(item: "beta/S-61", provider: .claudeCode, status: .stopped,
                                     startedAt: snapshot.now?.addingTimeInterval(-7200),
                                     endedAt: snapshot.now?.addingTimeInterval(-3600), run: "run-20261217T070000Z",
                                     repository: "example/beta", exit: "killed")
        snapshot.sessions.sessions = [outside] + snapshot.sessions.sessions + [earlierRun]
        let model = SessionRunsModel(snapshot: snapshot)
        #expect(model.runs.map(\.run) == [nil, run, "run-20261217T070000Z"])
        #expect(model.runs.map(\.state) == [.outside, .running, .ended])
        #expect(model.runs.map(\.workers.count) == [1, 3, 1])
        #expect(model.runningCount == 3)

        // The booked start is shown apart: the same three running workers, and nothing for it.
        let scheduled = try #require(model.scheduled)
        #expect(scheduled.provider == .codex && scheduled.mode == .unattended && scheduled.bound == .items(2))
        #expect(model.workers.count == 5)
        snapshot.runControl?.pending = nil
        #expect(SessionRunsModel(snapshot: snapshot).scheduled == nil)
        #expect(SessionRunsModel(snapshot: snapshot).runningCount == 3)

        // A run asked to stop says so while its workers finish.
        snapshot.hostedRun?.stopping = true
        #expect(SessionRunsModel(snapshot: snapshot).runs[1].state == .stopping)
        snapshot.hostedRun?.running = false
        snapshot.hostedRun?.stopping = false
        #expect(SessionRunsModel(snapshot: snapshot).runs[1].state == .running)
    }

    // MARK: Interruption, hand-off and resume

    @Test(.timeLimit(.minutes(1)))
    func anInterruptedWorkerIsFollowedToItsReplacementWithoutItsOutput() async throws {
        let bench = try LiveBench()
        defer { bench.close() }
        let id = UUID()
        let first = bench.session("beta/S-50", lines: ["Wrote LedgerExport.swift", "Usage limit reached"])
        await bench.live.begin(
            id: id, session: first, supervision: bench.supervise(first), provider: .claudeCode,
            startedAt: bench.date(0), worktree: bench.folder, tailLength: 5, run: run, repository: "example/beta")
        let working = await bench.model(at: 10)
        #expect(working.runs.map(\.run) == [run])
        #expect(try worker("beta/S-50", in: working).current.row.tail == ["Wrote LedgerExport.swift", "Usage limit reached"])

        // The interruption: the session stops at its account's limit and leaves a checkpoint.
        await bench.live.handoff(
            id: id, to: .codex,
            record: bench.record("beta/S-50", exit: .limitReached(resetsAt: nil), checkpoint: checkpoint,
                                 tail: ["Usage limit reached", "Session ended"], at: 33),
            at: bench.date(33))
        let interrupted = try worker("beta/S-50", in: await bench.model(at: 34))
        #expect(interrupted.current.row.status == .stopped && interrupted.current.ended)
        #expect(interrupted.current.exit == "limit reached")
        #expect(interrupted.current.checkpoint == checkpoint)
        #expect(interrupted.current.row.handoffTo == .codex)
        #expect(interrupted.earlier.isEmpty)

        // The replacement: its own session, its own (empty) output, resuming from that checkpoint.
        let second = bench.session("beta/S-50", lines: [])
        await bench.live.begin(
            id: id, session: second, supervision: bench.supervise(second), provider: .codex,
            startedAt: bench.date(35), worktree: bench.folder, tailLength: 5)
        let resumed = try worker("beta/S-50", in: await bench.model(at: 36))
        #expect(resumed.current.row.name == "Codex" && resumed.current.row.status == .running)
        #expect(resumed.current.row.tail.isEmpty)
        #expect(resumed.resumedFrom == checkpoint)
        #expect(resumed.repository == "example/beta")
        let earlier = try #require(resumed.earlier.first)
        #expect(resumed.earlier.count == 1)
        #expect(earlier.row.name == "Claude Code" && earlier.row.status == .stopped)
        #expect(earlier.row.tail == ["Usage limit reached", "Session ended"])
        #expect(earlier.exit == "limit reached" && earlier.checkpoint == checkpoint)
        #expect(earlier.handedTo == .codex)
        #expect(earlier.id != resumed.current.id)

        // The replacement's output is its own as it grows; the earlier session's never joins it.
        second.transcript?.append("Running LedgerExportTests")
        let following = try worker("beta/S-50", in: await bench.model(at: 37))
        #expect(following.current.row.tail == ["Running LedgerExportTests"])
        #expect(following.earlier.first?.row.tail == ["Usage limit reached", "Session ended"])

        // A finish stage after the implementation keeps the implementation as an earlier session.
        let finish = bench.session("beta/S-50", lines: ["Pushing slice/50-ledger-export"])
        await bench.live.begin(
            id: id, session: finish, supervision: bench.supervise(finish), provider: .codex,
            startedAt: bench.date(50), worktree: bench.folder, tailLength: 5)
        let finishing = try worker("beta/S-50", in: await bench.model(at: 51))
        #expect(finishing.earlier.map(\.row.status) == [.finished, .stopped])
        #expect(finishing.earlier.first?.row.tail == ["Running LedgerExportTests"])
        #expect(finishing.current.row.tail == ["Pushing slice/50-ledger-export"])

        // Once the worker finishes it leaves the page, earlier sessions and all.
        await bench.live.finish(id: id)
        let after = await bench.model(at: 60)
        #expect(after.runs.isEmpty && after.isIdle)
    }

    @Test(.timeLimit(.minutes(1)))
    func aParkedWorkerKeepsItsReasonAndAFailedOneTheCLIsWords() async throws {
        let bench = try LiveBench()
        defer { bench.close() }
        let parked = UUID()
        let session = bench.session("alpha/S-77", lines: ["Retrying BadgeCountTests"])
        await bench.live.begin(
            id: parked, session: session, supervision: bench.supervise(session), provider: .codex,
            startedAt: bench.date(0), worktree: bench.folder, tailLength: 5, run: run, repository: "example/alpha")
        await bench.live.park(
            id: parked, record: bench.record("alpha/S-77", exit: .killed, checkpoint: "9b1c2d3", tail: ["Stopped"], at: 28),
            reason: "token rule: 2,000,000 tokens in 20 minutes")
        let crashed = UUID()
        let other = bench.session("alpha/S-41", lines: [])
        await bench.live.begin(
            id: crashed, session: other, supervision: bench.supervise(other), provider: .claudeCode,
            startedAt: bench.date(0), worktree: bench.folder, tailLength: 5, run: run, repository: "example/alpha")
        await bench.live.park(
            id: crashed, record: bench.record("alpha/S-41", exit: .crashed(reason: "signal 9"), checkpoint: nil,
                                              tail: [], at: 5))
        let model = await bench.model(at: 30)
        let stopped = try worker("alpha/S-77", in: model)
        #expect(stopped.current.row.status == .parked && stopped.current.exit == "killed")
        #expect(stopped.current.reason == "token rule: 2,000,000 tokens in 20 minutes")
        #expect(stopped.current.checkpoint == "9b1c2d3")
        #expect(try worker("alpha/S-41", in: model).current.reason == "signal 9")
        #expect(model.runningCount == 0 && !model.isIdle)
    }

    // MARK: Ended work and history

    @Test func endedWorkSaysWhyAndOpensItsResult() throws {
        let snapshot = try fixture()
        let model = SessionRunsModel(snapshot: snapshot)
        let parked = try worker("alpha/S-77", in: model)
        #expect(parked.current.ended)
        #expect(SessionRunsStrings.exit(parked.current.exit, bundle: try localisation("en")) == "Stopped by Croisquessein")
        #expect(SessionRunsStrings.reason(try #require(parked.current.reason), bundle: try localisation("en"),
                                          locale: Locale(identifier: "en"))
            == "Why: token rule: 2,000,000 tokens in 20 minutes")
        #expect(parked.current.result == parkedResult)
        // The resumed worker's first session links to its own stored attempt, not the replacement's.
        let resumed = try worker("beta/S-50", in: model)
        #expect(resumed.earlier.first?.result == firstSessionResult)
        #expect(resumed.current.result != firstSessionResult)

        let navigation = Navigation(view: Navigation.sessions)
        SessionRunsModel.openResult(try #require(parked.current.result), project: parked.repository, in: navigation)
        #expect(navigation.view == Navigation.projects)
        #expect(navigation.item == Navigation.resultKey(parkedResult))
        #expect(navigation.project == "example/alpha" && navigation.showsResults)

        // A session the store has not recorded offers no link rather than a guess.
        var unrecorded = snapshot
        unrecorded.results = ResultHistory()
        #expect(try worker("alpha/S-77", in: SessionRunsModel(snapshot: unrecorded)).current.result == nil)
        #expect(SessionRunsStrings.text("workspace.sessions.result.none", bundle: try localisation("en"))
            == "No result recorded yet")
    }

    @Test func noWorkersShowNoActiveSessionsAndOpenHistory() throws {
        var snapshot = try fixture()
        snapshot.sessions = SessionsState()
        snapshot.runControl?.pending = nil
        let idle = SessionRunsModel(snapshot: snapshot)
        #expect(idle.isIdle && idle.runs.isEmpty && idle.runningCount == 0)
        #expect(SessionRunsStrings.text("workspace.sessions.empty", bundle: try localisation("en")) == "No active sessions")
        let navigation = Navigation(view: Navigation.sessions)
        SessionRunsModel.openHistory(in: navigation)
        #expect(navigation.view == Navigation.activity && navigation.item == nil)

        // A booked start alone is not a worker, but the page is not idle while it waits.
        var booked = try fixture()
        booked.sessions = SessionsState()
        let waiting = SessionRunsModel(snapshot: booked)
        #expect(waiting.runs.isEmpty && waiting.scheduled != nil && !waiting.isIdle)
    }

    // MARK: Opening an attempt from the Inbox

    @Test func aStoppedAttemptOpensFromTheInbox() throws {
        let snapshot = try fixture()
        let request = try #require(snapshot.inbox.entries.first { $0.subject == "alpha/S-77" })
        let navigation = Navigation(view: Navigation.inbox)
        navigation.open(request.target)
        #expect(navigation.view == Navigation.sessions)
        #expect(navigation.item == Navigation.resultKey(parkedResult))
        let model = SessionRunsModel(snapshot: snapshot, focus: navigation.item)
        let parked = try worker("alpha/S-77", in: model)
        #expect(model.focus == .worker(parked.id))
        #expect(model.focus?.worker == parked.id)

        // After a relaunch only the store holds an attempt: it opens on its stored result.
        let earlierRun = try #require(snapshot.inbox.entries.first { $0.subject == "beta/S-61" })
        navigation.open(earlierRun.target)
        let stored = SessionRunsModel(snapshot: snapshot, focus: navigation.item)
        guard case .stored(let result) = stored.focus else {
            Issue.record("expected the stored attempt, got \(String(describing: stored.focus))")
            return
        }
        #expect(result.execution == storedOnly && result.reason == "time rule: no progress for 15 minutes")
        #expect(stored.focus?.worker == nil)

        // An earlier session opens inside its worker; a queue key opens the newest worker on it.
        let resumed = try worker("beta/S-50", in: model)
        let earlierID = try #require(resumed.earlier.first?.id)
        #expect(SessionRunsModel(snapshot: snapshot, focus: Navigation.resultKey(firstSessionResult)).focus
            == .attempt(earlierID, worker: resumed.id))
        #expect(SessionRunsModel(snapshot: snapshot, focus: Navigation.resultKey(earlierID)).focus
            == .attempt(earlierID, worker: resumed.id))
        #expect(SessionRunsModel(snapshot: snapshot, focus: "beta/S-50").focus == .worker(resumed.id))
        #expect(SessionRunsModel(snapshot: snapshot, focus: Navigation.resultKey("gone")).focus == .missing("gone"))
        #expect(SessionRunsModel(snapshot: snapshot, focus: "nowhere/S-1").focus == nil)
    }

    // MARK: State

    @Test func sessionsWrittenBeforeRunsStillReadAndNewFieldsRoundTrip() throws {
        let old = #"{"sessions":[{"item":"S-14","provider":"codex","status":"running"}]}"#
        let decoded = try JSONDecoder().decode(SessionsState.self, from: Data(old.utf8))
        #expect(decoded.sessions.first?.run == nil && decoded.sessions.first?.earlier == [])
        let model = SessionRunsModel(snapshot: { var s = CroisquesseinSnapshot.empty; s.sessions = decoded; return s }())
        #expect(model.runs.map(\.state) == [.outside])

        let snapshot = try fixture()
        let again = try JSONDecoder().decode(SessionsState.self, from: JSONEncoder().encode(snapshot.sessions))
        #expect(again == snapshot.sessions)
        #expect(again.sessions.first?.earlier.first?.exit == "limit reached")
        #expect(again.sessions.first?.checkpoint == checkpoint)
        #expect(snapshot.sessions.active.count == 3)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func sessionsWordsAndCountsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        let running = [0, 1, 2].map { SessionRunsStrings.running($0, bundle: bundle, locale: locale) }
        #expect(running.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
        #expect(!running[0].contains("0") && running[1].contains("1") && running[2].contains("2"))
        for counted in [
            [0, 1, 2].map { SessionRunsStrings.workers($0, bundle: bundle, locale: locale) },
            [0, 1, 2].map { SessionRunsStrings.earlier($0, bundle: bundle, locale: locale) },
        ] {
            #expect(counted.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
            #expect(!counted[0].contains("0"))
            #expect(counted[1].contains("1") && counted[2].contains("2"))
            #expect(Set(counted).count == 3)
            if language != "ja" {
                #expect(counted[1].replacingOccurrences(of: "1", with: "2") != counted[2])
            }
        }
        let words = SessionRunsStrings.keys.filter {
            !["workspace.sessions.running", "workspace.sessions.workers", "workspace.sessions.earlier"].contains($0)
        }.map { SessionRunsStrings.text($0, bundle: bundle) }
        #expect(words.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") && !$0.hasSuffix("…") })
        let exits = ["limit reached", "killed", "crashed", "failed", "completed", nil, "unheard of"]
            .map { SessionRunsStrings.exit($0, bundle: bundle) }
        #expect(Set(exits.prefix(6)).count == 6)
        #expect(exits[6] == exits[5])
        #expect(SessionRunsStrings.run(run, bundle: bundle, locale: locale).contains("20261218T090000Z"))
        #expect(!SessionRunsStrings.run(run, bundle: bundle, locale: locale).contains("run-"))
        #expect(SessionRunsStrings.shownRun("run-20261218T090000Z-3f2a") == "20261218T090000Z")
        #expect(SessionRunsStrings.shownRun("manual") == "manual")
        #expect(SessionRunsStrings.run(nil, bundle: bundle) == SessionRunsStrings.text("workspace.sessions.run.outside", bundle: bundle))
        #expect(Set(SessionRunsModel.RunState.allCases.filter { $0 != .outside }
            .map { SessionRunsStrings.state($0, bundle: bundle) }).count == 3)
        #expect(SessionRunsStrings.resumed(checkpoint, bundle: bundle, locale: locale).contains("4f2a9c1"))
        #expect(!SessionRunsStrings.resumed(checkpoint, bundle: bundle, locale: locale).contains(checkpoint))
        #expect(SessionRunsStrings.checkpoint(checkpoint, bundle: bundle, locale: locale).contains("4f2a9c1"))
        #expect(SessionRunsStrings.handedOff(.codex, bundle: bundle, locale: locale).contains("Codex"))
        #expect(SessionRunsStrings.resultSpoken("alpha/S-77", bundle: bundle, locale: locale).contains("alpha/S-77"))
        let snapshot = try fixture()
        let scheduled = try #require(SessionRunsModel(snapshot: snapshot).scheduled)
        #expect(SessionRunsStrings.scheduled(scheduled, bundle: bundle, locale: locale).contains("Codex"))
        let stored = try #require(snapshot.results?.result(execution: storedOnly))
        #expect(SessionRunsStrings.stored(stored, bundle: bundle, locale: locale).contains("1"))
    }

    // MARK: Captures

    @Test func everyDesignedStateDraws() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-147-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let views = ViewCatalog.names.filter { $0 == "workspace-147" || $0.hasPrefix("workspace-147-") }
        #expect(views.count == 7)
        for view in views {
            let result = Capture.run(arguments: [
                "--view", view, "--state", sessionsState.path, "--appearance", "light", "--out", folder.path,
                "--size", "1100x900",
            ])
            #expect(result.status == 0, "\(view): \(result.error)")
            #expect(result.written == folder.appendingPathComponent("\(view)-light.png"))
        }
    }

    @Test func theCaptureStatesShowTheInterruptionAndTheFinish() throws {
        let snapshot = try fixture()
        let interrupted = SessionRunsModel(snapshot: ViewCatalog.interrupted147(snapshot))
        let stopped = try worker("beta/S-50", in: interrupted)
        #expect(stopped.current.row.status == .stopped && stopped.current.row.handoffTo == .codex)
        #expect(stopped.earlier.isEmpty)
        let finished = ViewCatalog.finished147(snapshot)
        #expect(!SessionRunsModel(snapshot: finished).workers.contains { $0.item == "beta/S-50" })
        #expect(finished.results?.result(execution: ViewCatalog.final147)?.reported == .landed)
    }
}
