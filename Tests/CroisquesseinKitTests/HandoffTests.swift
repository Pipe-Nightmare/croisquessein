import CroisquesseinTestSupport
import Foundation
import Testing

@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

private let brief = "Add a greeting to README.md, then run the gate."

/// A repository with one item's worktree, a store and a run folder, on one `ManualClock`.
private struct Setup {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let record: WorktreeRecord
    let runFolder: RunFolder
    var folder: URL { URL(fileURLWithPath: record.path, isDirectory: true) }
    var home: URL { repo.folder.appendingPathComponent("home", isDirectory: true) }

    static func make(item: String = "S-22") async throws -> Setup {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let manager = WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
        let record = try await manager.worktree(for: item, in: repo.clone)
        return Setup(
            repo: repo, clock: clock, store: store, record: record,
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: clock.now))
    }

    var resume: Resume { Resume(git: repo.git, store: store, clock: clock, runFolder: runFolder) }

    func environment(_ stream: String) -> [String: String] {
        [
            "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
            "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/\(stream)").path,
        ]
    }

    func codex(_ stream: String = "codex-resume.jsonl") -> CodexAdapter {
        CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
            environment: environment(stream), policy: .fixture(.codex))
    }

    /// Runs the fake Claude on `stream` in the worktree and captures it (S-21), which snapshots it.
    func claudeSession(_ stream: String = "claude-limit.jsonl") async throws -> SessionRecord {
        let adapter = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
            environment: environment(stream), policy: .fixture(.claudeCode))
        let startedAt = clock.now
        let session = try adapter.launch(SessionRequest(item: record.item, prompt: brief, worktree: folder))
        let events = await session.allEvents()
        clock.advance(by: .seconds(40))
        return try await ExitCapture(
            git: repo.git, store: store, clock: clock, settings: CaptureSettings(tailLines: 3), runFolder: runFolder
        ).capture(
            item: record.item, account: .claudeCode, worktree: folder, baseCommit: record.baseCommit, events: events,
            lines: session.transcript?.lines ?? [], exit: adapter.classifyExit(events, stopRequested: false),
            startedAt: startedAt)
    }

    func write(_ file: String, _ contents: String) throws {
        try repo.write(file, contents, in: folder)
    }

    func git(_ arguments: [String]) async throws -> [String] {
        try await repo.git.run(arguments, in: folder)
    }

    /// The worktree's files git does not ignore, sorted.
    func files() async throws -> [String] {
        try await git(["ls-files", "--cached", "--others", "--exclude-standard"]).filter { path in
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path)
        }.sorted()
    }

    func snapshot() async throws -> String {
        try #require(try await Snapshotter(git: repo.git, clock: clock).latest(record.item, in: folder))
    }
}

@Suite struct HandoffTests {
    @Test func theBundleHoldsEveryFieldAndNamesClaudeCodeAndLimitReached() async throws {
        let setup = try await Setup.make()
        try setup.write("NOTES.md", "Greeting planned.\n")
        var previous = try await setup.claudeSession()
        #expect(previous.exit.name == "limit reached")
        previous.lastOutput = CapturedOutput(command: "./test/run.sh", output: "1 test failed\n", isError: true)
        previous.traps = "## Traps\n\n- Keep README.md's first heading."

        let prepared = try await setup.resume.prepare(previous, brief: brief, to: .codex)
        let bundle = prepared.bundle

        #expect(bundle.item == "S-22")
        #expect(bundle.number == 1)
        #expect(bundle.brief == brief)
        #expect(bundle.from == .claudeCode)
        #expect(bundle.to == .codex)
        #expect(bundle.exitReason == "limit reached")
        #expect(bundle.continuation.contains("Claude Code worked on it before you and stopped: limit reached."))
        #expect(bundle.snapshot == (try await setup.snapshot()))
        #expect(bundle.diffstat.contains("NOTES.md"))
        #expect(bundle.changedFiles == ["A\tNOTES.md"])
        #expect(bundle.tail == previous.tail)
        #expect(bundle.tail.count == 3)
        #expect(bundle.lastFailingOutput == previous.lastOutput)
        #expect(bundle.traps == previous.traps)
        #expect(bundle.createdAt == setup.clock.now)

        let markdown = try String(contentsOf: prepared.bundleFile, encoding: .utf8)
        #expect(markdown == bundle.markdown)
        for heading in ["## Continuation", "## Brief", "## Changes so far", "## Last failing output",
                        "## Traps from the previous receipt", "## Last lines of the previous session"] {
            #expect(markdown.contains(heading + "\n"), "\(heading)")
        }
        #expect(markdown.contains("1 test failed"))
        #expect(prepared.bundleFile.path == setup.runFolder.url.path + "/S-22/handoff-1/handoff.md")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let stored = try decoder.decode(HandoffBundle.self, from: Data(contentsOf: prepared.bundleFile
            .deletingLastPathComponent().appendingPathComponent(RunFolder.handoffRecordFile)))
        #expect(stored == bundle)
        #expect(prepared.request == SessionRequest(
            item: "S-22", prompt: brief, worktree: setup.folder, handoff: prepared.bundleFile))
    }

    @Test func aPassingLastOutputIsNotAFailingOne() async throws {
        let setup = try await Setup.make()
        var previous = try await setup.claudeSession()
        previous.lastOutput = CapturedOutput(command: "./test/run.sh", output: "all passed\n", isError: false)
        let bundle = try await setup.resume.prepare(previous, brief: brief, to: .codex).bundle
        #expect(bundle.lastFailingOutput == nil)
        #expect(bundle.lastSuccessfulCommand == "./test/run.sh")
        #expect(bundle.markdown.contains("Last successful check command"))
        #expect(bundle.snapshot == nil)
        #expect(bundle.continuation.contains("It left no snapshot"))
        #expect(bundle.markdown.contains("## Last failing output\n\nNone.\n"))
        #expect(bundle.markdown.contains("## Traps from the previous receipt\n\nNone.\n"))
    }

    @Test func resumeRefusesNewerEditsAndLeavesTheBranchAndIndexUnchanged() async throws {
        let setup = try await Setup.make()
        try await setup.repo.commit("PLAN.md", "Plan.\n", message: "Plan the greeting", in: setup.folder)
        try setup.write("README.md", "# Fixture\n\nHello.\n")
        try setup.write("NOTES.md", "Snapshotted.\n")
        try setup.write("docs/WIP.md", "Work in progress.\n")
        let previous = try await setup.claudeSession()
        let snapshot = try await setup.snapshot()
        let tip = try await setup.repo.head(of: setup.folder)
        _ = try await setup.git(["add", "NOTES.md"])
        let staged = try await setup.git(["diff", "--cached", "--name-only"])

        // Work since the snapshot that the next account must not inherit.
        try setup.write("README.md", "# Changed after the snapshot\n")
        try setup.write("NOTES.md", "Overwritten.\n")
        try setup.write("STRAY.md", "Not in the snapshot.\n")
        try FileManager.default.removeItem(at: setup.folder.appendingPathComponent("docs/WIP.md"))

        await #expect(throws: BriefRefusal.changedCheckout) {
            try await setup.resume.prepare(previous, brief: brief, to: .codex)
        }
        #expect(try await setup.snapshot() == snapshot)
        #expect(try await setup.files() == ["NOTES.md", "PLAN.md", "README.md", "STRAY.md"])
        #expect(try String(contentsOf: setup.folder.appendingPathComponent("NOTES.md"), encoding: .utf8) == "Overwritten.\n")
        #expect(try await setup.store.handoffCount(item: previous.item) == 0)
        #expect(try await setup.repo.head(of: setup.folder) == tip)
        #expect(try await setup.git(["rev-parse", "--abbrev-ref", "HEAD"]) == ["croisquessein/S-22"])
        #expect(try await setup.git(["diff", "--cached", "--name-only"]) == staged)
        #expect(try await setup.git(["log", "--format=%s", "-1"]) == ["Plan the greeting"])
    }

    @Test func aFileDeletedInTheSnapshotIsAbsentFromTheWorktreeAfterResuming() async throws {
        let setup = try await Setup.make()
        try FileManager.default.removeItem(at: setup.folder.appendingPathComponent("README.md"))
        let previous = try await setup.claudeSession()
        let snapshot = try await setup.snapshot()
        #expect(try await setup.git(["ls-tree", "-r", "--name-only", snapshot]).contains("README.md") == false)
        _ = try await setup.git(["checkout", "--", "README.md"])
        try setup.write("extra/deep/scratch.txt", "Made after the snapshot.\n")
        await #expect(throws: BriefRefusal.changedCheckout) {
            try await setup.resume.prepare(previous, brief: brief, to: .codex)
        }
        #expect(try await setup.files().contains("extra/deep/scratch.txt"))
        try FileManager.default.removeItem(at: setup.folder.appendingPathComponent("extra/deep/scratch.txt"))

        _ = try await setup.resume.prepare(previous, brief: brief, to: .codex)

        #expect(!FileManager.default.fileExists(atPath: setup.folder.appendingPathComponent("README.md").path))
        #expect(try await setup.git(["diff", "--cached", "--name-only"]).isEmpty)
        // The branch still has the file; only the worktree lost it, as the snapshot had.
        #expect(try await setup.git(["ls-tree", "--name-only", "HEAD"]).contains("README.md"))
    }

    @Test func theFakeCodexReceivesTheBundleAndRunsInTheSameWorktree() async throws {
        let setup = try await Setup.make()
        try setup.write("NOTES.md", "Greeting planned.\n")
        let previous = try await setup.claudeSession()
        let codex = setup.codex()

        let (prepared, session) = try await setup.resume.resume(previous, brief: brief, on: codex)
        let events = await session.allEvents()

        #expect(codex.classifyExit(events, stopRequested: false) == .completed)
        #expect(session.worktree == setup.folder)
        let arguments = codex.arguments(for: prepared.request)
        #expect(arguments.contains(prepared.bundleFile.deletingLastPathComponent().path))
        let recorded = try String(contentsOf: setup.home.appendingPathComponent("codex-prompt.txt"), encoding: .utf8)
        let lines = recorded.components(separatedBy: "\n")
        let cwd = URL(fileURLWithPath: String(try #require(lines.first).dropFirst("cwd: ".count)))
        #expect(cwd.resolvingSymlinksInPath().path == setup.folder.resolvingSymlinksInPath().path)
        #expect(recorded.contains(brief))
        #expect(recorded.contains("Resume from the hand-off bundle at \(prepared.bundleFile.path)."))
        #expect(FileManager.default.fileExists(atPath: setup.folder.appendingPathComponent("NOTES.md").path))
    }

    @Test func theItemsHandOffCountRisesByOnePerHandOff() async throws {
        let setup = try await Setup.make()
        let previous = try await setup.claudeSession()
        #expect(try await setup.store.handoffCount(item: "S-22") == 0)
        let first = try await setup.resume.prepare(previous, brief: brief, to: .codex)
        #expect(try await setup.store.handoffCount(item: "S-22") == 1)
        var back = previous
        back.account = .codex
        back.exit = .failed(reason: "exit status 2")
        let second = try await setup.resume.prepare(back, brief: brief, to: .claudeCode)
        #expect(try await setup.store.handoffCount(item: "S-22") == 2)
        #expect(try await setup.store.handoffCount(item: "S-99") == 0)
        #expect(first.bundle.number == 1)
        #expect(second.bundle.number == 2)
        #expect(first.bundleFile != second.bundleFile)
        #expect(second.bundle.continuation.contains("Codex worked on it before you and stopped: failed: exit status 2."))
        let records = try await setup.store.handoffs(item: "S-22")
        #expect(records.map(\.number) == [1, 2])
        #expect(records.map(\.from) == [.claudeCode, .codex])
        #expect(records.map(\.to) == [.codex, .claudeCode])
        #expect(records.map(\.exitClass) == ["limit reached", "failed"])
        #expect(records.first?.bundleFile == first.bundleFile.path)
    }

    @Test func changedBranchMissingSnapshotAndHandoffCapBlockContinuation() async throws {
        let setup = try await Setup.make()
        try setup.write("draft.md", "Keep this.\n")
        let previous = try await setup.claudeSession()
        let snapshot = try await setup.snapshot()
        _ = try await setup.git(["switch", "-c", "another"])
        await #expect(throws: BriefRefusal.changedCheckout) {
            try await setup.resume.prepare(previous, brief: brief, to: .codex)
        }
        _ = try await setup.git(["switch", setup.record.branch])
        _ = try await setup.git(["update-ref", "-d", Snapshotter.ref(for: previous.item), snapshot])
        await #expect(throws: BriefRefusal.changedCheckout) {
            try await setup.resume.prepare(previous, brief: brief, to: .codex)
        }
        _ = try await setup.git(["update-ref", Snapshotter.ref(for: previous.item), snapshot, ""])
        _ = try await setup.repo.advanceRemote()
        await #expect(throws: BriefRefusal.changedCheckout) {
            try await setup.resume.prepare(previous, brief: brief, to: .codex)
        }
        try await setup.store.setResumeSettings(ResumeSettings(handoffLimit: 0))
        await #expect(throws: BriefRefusal.changedScope) {
            try await setup.resume.prepare(previous, brief: brief, to: .codex)
        }
        #expect(try await setup.files() == ["README.md", "draft.md"])
        #expect(try await setup.store.handoffCount(item: previous.item) == 0)
    }

    @Test func theHandOffScenarioEndsClaudeAtItsLimitAndLaunchesCodexInTheSameWorktree() async throws {
        let runs = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-runs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: runs) }
        let export = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/handoff-claude-to-codex.json"), runsFolder: runs)
        #expect(export.sessions.map(\.exit.name) == ["limit reached", "completed"])
        let claude = try #require(export.sessions.first)
        let codex = try #require(export.sessions.last)
        #expect(codex.workingDirectory == claude.workingDirectory)
        #expect(codex.executable.hasSuffix("/codex"))
        let handoff = try #require(export.handoffs?.first)
        #expect(handoff.count == 1)
        #expect(handoff.bundle.from == .claudeCode)
        #expect(handoff.bundle.to == .codex)
        #expect(handoff.bundle.exitReason == "limit reached")
        #expect(handoff.bundle.snapshot != nil)
        #expect(handoff.worktreeFiles == ["NOTES.md", "README.md"])
        #expect(handoff.branchTipBefore == handoff.branchTipAfter)
        #expect(handoff.bundleFile == "run-20261210T120000Z/S-900/handoff-1/handoff.md")
        let prompt = try #require(handoff.prompt)
        #expect(prompt.contains("Resume from the hand-off bundle at \(runs.path)/\(handoff.bundleFile)."))
        #expect(FileManager.default.fileExists(atPath: runs.appendingPathComponent(handoff.bundleFile).path))
        #expect(export.captures?.map(\.stored.account) == [.claudeCode, .codex])
    }
}
