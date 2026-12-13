import CroisquesseinTestSupport
import Foundation
import Testing

@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

/// The receipt `claude-with-receipt.jsonl` ends with, verbatim.
private let fixtureReceipt = """
    ## Receipt — S-900

    Outcome: landed

    Added a greeting to README.md; `./test/run.sh` passed.

    ## Traps

    - `./test/run.sh` needs the full Xcode, not the Command Line Tools.
    - README.md's first heading is checked by the brand check; keep it.

    ## Improvement notes

    None

    """

/// The traps section of `fixtureReceipt`, verbatim.
private let fixtureTraps = """
    ## Traps

    - `./test/run.sh` needs the full Xcode, not the Command Line Tools.
    - README.md's first heading is checked by the brand check; keep it.
    """

/// A repository with one item's worktree, a store, a run folder and a capture, on one `ManualClock`.
private struct Setup {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let record: WorktreeRecord
    let runs: URL
    let runFolder: RunFolder
    var folder: URL { URL(fileURLWithPath: record.path, isDirectory: true) }

    static func make(item: String = "S-21") async throws -> Setup {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let manager = WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
        let record = try await manager.worktree(for: item, in: repo.clone)
        let runs = repo.folder.appendingPathComponent("runs", isDirectory: true)
        return Setup(
            repo: repo, clock: clock, store: store, record: record, runs: runs,
            runFolder: RunFolder(root: runs, startedAt: clock.now))
    }

    func capture(_ settings: CaptureSettings = CaptureSettings()) -> ExitCapture {
        ExitCapture(git: repo.git, store: store, clock: clock, settings: settings, runFolder: runFolder)
    }

    func adapter(stream: String) -> ClaudeAdapter {
        let home = repo.folder.appendingPathComponent("home", isDirectory: true)
        return ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
            environment: [
                "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
                "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/\(stream)").path,
            ], policy: .fixture(.claudeCode))
    }

    /// Runs the fake Claude on `stream` in the worktree, moves the clock `seconds` while it
    /// "runs", and captures it.
    func run(
        _ stream: String, seconds: Int = 95, settings: CaptureSettings = CaptureSettings()
    ) async throws -> SessionRecord {
        let adapter = adapter(stream: stream)
        let startedAt = clock.now
        let session = try adapter.launch(SessionRequest(item: record.item, prompt: "Do the slice.", worktree: folder))
        let events = await session.allEvents()
        clock.advance(by: .seconds(seconds))
        return try await capture(settings).capture(
            item: record.item, account: .claudeCode, worktree: folder, baseCommit: record.baseCommit, events: events,
            lines: session.transcript?.lines ?? [], exit: adapter.classifyExit(events, stopRequested: false),
            startedAt: startedAt)
    }

    func write(_ file: String, _ contents: String) throws {
        try repo.write(file, contents, in: folder)
    }

    func fixtureLines(_ stream: String) throws -> [String] {
        try String(contentsOf: Repository.fixture("streams/\(stream)"), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .reversed().drop { $0.isEmpty }.reversed()
    }
}

@Suite struct ExitCaptureTests {
    @Test func aCompletedSessionsRecordHoldsItsExitReceiptDiffstatAccountAndDuration() async throws {
        let setup = try await Setup.make()
        try setup.write("README.md", "# Fixture\n\nHello.\n")
        try setup.write("NOTES.md", "Untracked, still counted.\n")
        try await setup.store.recordTargetRender(
            TargetState(
                renderedAt: setup.clock.now, written: true, commit: SourceCommit(sha: "abc123", dirty: false),
                readsInPlace: false),
            source: "/config", for: .claudeCode)

        let record = try await setup.run("claude-with-receipt.jsonl", seconds: 95)

        #expect(record.exit == .completed)
        #expect(record.receipt == fixtureReceipt)
        #expect(record.account == .claudeCode)
        #expect(record.session == "fixture-session-4")
        #expect(record.duration == 95)
        #expect(record.baseCommit == setup.record.baseCommit)
        #expect(record.configCommit == SourceCommit(sha: "abc123", dirty: false))
        #expect(record.diffstat.contains("NOTES.md"))
        #expect(record.diffstat.contains("README.md"))
        #expect(record.diffstat.hasSuffix("2 files changed, 3 insertions(+)"))
        #expect(try await setup.store.sessions(item: "S-21") == [record])
        // The branch and its index are untouched: the diffstat came from a snapshot.
        #expect(try await setup.repo.git.run(["status", "--porcelain"], in: setup.folder).sorted() == [
            " M README.md", "?? NOTES.md",
        ])
    }

    @Test func aCapturedDiffstatKeepsTheWholeCodeHealthPath() async throws {
        let setup = try await Setup.make()
        let path = "Notes-" + String(repeating: "worktree-detail-", count: 6) + "élan.md"
        try setup.write(path, "A long path that must remain matchable.\n")
        let record = try await setup.run("claude-complete.jsonl")
        #expect(record.diffstat.contains(path))
    }

    @Test func aSessionThatChangedNothingHasAnEmptyDiffstatAndNoConfigCommitBeforeARender() async throws {
        let setup = try await Setup.make()
        let record = try await setup.run("claude-complete.jsonl")
        #expect(record.diffstat == "")
        #expect(record.configCommit == nil)
    }

    @Test func theTailKeepsExactlyTheConfiguredNumberOfLastStreamLines() async throws {
        let setup = try await Setup.make()
        let lines = try setup.fixtureLines("claude-with-receipt.jsonl")
        let four = try await setup.run("claude-with-receipt.jsonl", settings: CaptureSettings(tailLines: 4))
        #expect(four.tail == Array(lines.suffix(4)))
        let all = try await setup.run("claude-with-receipt.jsonl", settings: CaptureSettings(tailLines: 500))
        #expect(all.tail == lines)
        #expect(CaptureSettings(tailLines: 0).tailLength == 1)
        #expect(CaptureSettings(tailLines: 1_000_000).tailLength == SessionTranscript.capacity)
    }

    @Test func theTranscriptKeepsOnlyItsCapacityOfLastLines() {
        let transcript = SessionTranscript()
        for index in 1...(SessionTranscript.capacity + 5) { transcript.append("line \(index)") }
        #expect(transcript.lines.count == SessionTranscript.capacity)
        #expect(transcript.lines.first == "line 6")
        #expect(transcript.lines.last == "line \(SessionTranscript.capacity + 5)")
    }

    @Test func tokensAreSummedByKindAcrossTheSession() async throws {
        let summary = ExitCapture.summarize(
            events: [
                .tokens(TokenCounts(input: 10, output: 2, cacheWrite: 3, cacheRead: 4)), .message("Halfway."),
                .tokens(TokenCounts(input: 5, output: 1, cacheWrite: 0, cacheRead: 6)), .exit(SessionExit(status: 0)),
            ],
            lines: [], settings: CaptureSettings())
        #expect(summary.tokens == TokenCounts(input: 15, output: 3, cacheWrite: 3, cacheRead: 10))
        let setup = try await Setup.make()
        let record = try await setup.run("claude-with-receipt.jsonl")
        #expect(record.tokens == TokenCounts(input: 200, output: 188, cacheWrite: 400, cacheRead: 1260))
    }

    @Test func theLastOutputIsTheLastMatchingToolResult() async throws {
        let setup = try await Setup.make()
        let record = try await setup.run("claude-with-receipt.jsonl")
        // `git status --short` ran after the gate, but no pattern matches it.
        #expect(record.lastOutput == CapturedOutput(
            command: "./test/run.sh",
            output: "== planning checks\nplanning ok\n== package tests\nTest run with 42 tests in 7 suites passed.\n",
            isError: false))

        let summary = ExitCapture.summarize(
            events: [
                .toolCall(id: "a", name: "command", arguments: #"{"command":"bash -lc './test/run.sh'"}"#),
                .toolResult(id: "a", isError: true, output: "1 failure"),
                .toolCall(id: "b", name: "Read", arguments: #"{"file_path":"test/run.sh"}"#),
                .toolResult(id: "b", isError: false, output: "#!/usr/bin/env bash"),
                .toolCall(id: "c", name: "Bash", arguments: #"{"command":"./verify-app.sh --repo ."}"#),
                .toolResult(id: "c", isError: false, output: nil),
            ],
            lines: [], settings: CaptureSettings())
        #expect(summary.lastOutput == CapturedOutput(command: "./verify-app.sh --repo .", output: "", isError: false))
    }

    @Test func noLastOutputIsRecordedWhenNoCommandMatched() async throws {
        let setup = try await Setup.make()
        let record = try await setup.run(
            "claude-with-receipt.jsonl", settings: CaptureSettings(testCommands: "swift test\n\n  \n"))
        #expect(record.lastOutput == nil)
        #expect(CaptureSettings(testCommands: " swift test \n\nmake check").testCommandPatterns == ["swift test", "make check"])
        let files = try runFolderFiles(record)
        #expect(files[RunFolder.lastOutputFile] == "")
    }

    @Test func theTrapsSectionIsExtractedVerbatimAndIsEmptyWithoutOne() async throws {
        #expect(ExitCapture.traps(in: fixtureReceipt) == fixtureTraps)
        let nested = "# Receipt\n\n### Traps for the next worker\n\n- one\n\n#### Detail\n\nkept\n\n## Next\n\ngone\n"
        #expect(ExitCapture.traps(in: nested) == "### Traps for the next worker\n\n- one\n\n#### Detail\n\nkept")
        #expect(ExitCapture.traps(in: "## Receipt\n\nNo traps were found.\n    ## Traps in code\n") == "")
        #expect(ExitCapture.traps(in: "## Receipt\n\n#Traps is not a heading\n") == "")

        let setup = try await Setup.make()
        let withTraps = try await setup.run("claude-with-receipt.jsonl")
        #expect(withTraps.traps == fixtureTraps)
        let without = try await setup.run("claude-complete.jsonl")
        #expect(without.receipt == "Done: README.md now greets the reader.")
        #expect(without.traps == "")
    }

    @Test func aCrashedSessionIsStillCapturedWithItsPartialTail() async throws {
        let setup = try await Setup.make()
        let record = try await setup.run("claude-crash.jsonl", seconds: 12)
        guard case .crashed = record.exit else {
            Issue.record("expected crashed, got \(record.exit)")
            return
        }
        let lines = try setup.fixtureLines("claude-crash.jsonl")
        #expect(record.tail == lines)
        #expect(record.tail.last?.hasSuffix("}") == false)
        #expect(record.duration == 12)
        #expect(try await setup.store.sessions(item: "S-21").map(\.exit) == [record.exit])
        let files = try runFolderFiles(record)
        #expect(files[RunFolder.tailFile] == lines.map { $0 + "\n" }.joined())
    }

    @Test func theRunFoldersFilesHoldTheSameValuesAsTheStoresRecord() async throws {
        let setup = try await Setup.make()
        try setup.write("README.md", "# Fixture\n\nHello.\n")
        let record = try await setup.run("claude-with-receipt.jsonl")
        let stored = try #require(try await setup.store.sessions(item: "S-21").first)
        #expect(stored == record)
        let folder = URL(fileURLWithPath: try #require(stored.folder), isDirectory: true)
        #expect(folder.path.hasPrefix(setup.runs.path + "/run-"))
        #expect(folder.lastPathComponent == "\(RunFolder.stamp(stored.startedAt))-claude-code")
        let files = try runFolderFiles(stored)
        #expect(Set(files.keys) == Set(RunFolder.sessionFiles))
        #expect(try RunFolder.read(sessionFolder: folder) == stored)
        #expect(files[RunFolder.receiptFile] == stored.receipt)
        #expect(files[RunFolder.diffstatFile] == stored.diffstat + "\n")
        #expect(files[RunFolder.tailFile] == stored.tail.map { $0 + "\n" }.joined())
        #expect(files[RunFolder.lastOutputFile] == stored.lastOutput?.output)
        let json = try #require(files[RunFolder.sessionFile])
        for key in ["exit", "receipt", "traps", "diffstat", "tail", "lastOutput", "tokens", "duration", "account"] {
            #expect(json.contains("\"\(key)\" :"), "\(key)")
        }

        // A second session of the same item in the same second gets its own folder.
        let again = try await setup.capture().capture(
            item: "S-21", account: .claudeCode, worktree: setup.folder, baseCommit: setup.record.baseCommit,
            events: [], lines: [], exit: .killed, startedAt: stored.startedAt)
        #expect(again.folder == folder.path + "-2")
    }

    @Test func aFolderThatIsNotAGitWorktreeIsCapturedWithNoDiffstat() async throws {
        let setup = try await Setup.make()
        let plain = setup.repo.folder.appendingPathComponent("plain", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let record = try await setup.capture().capture(
            item: "S-21", account: .codex, worktree: plain, baseCommit: nil,
            events: [.message("Done."), .exit(SessionExit(status: 0))], lines: ["{}"], exit: .completed,
            startedAt: setup.clock.now)
        #expect(record.diffstat == "")
        #expect(record.receipt == "Done.")
        #expect(record.account == .codex)
    }

    @Test func captureSettingsStoredBeforeAFieldExistedReadItsDefault() throws {
        let decoded = try JSONDecoder().decode(CaptureSettings.self, from: Data(#"{"tailLines":40}"#.utf8))
        #expect(decoded == CaptureSettings(tailLines: 40))
        #expect(decoded.testCommandPatterns == ["test/run.sh", "verify-app.sh", "build-lease.sh"])
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let support = URL(fileURLWithPath: "/Library/Support", isDirectory: true)
        #expect(CaptureSettings().runsRoot(support: support, home: home).path == "/Library/Support/Runs")
        #expect(CaptureSettings(runsFolder: "~/Runs").runsRoot(support: support, home: home).path == "/Users/someone/Runs")
    }

    @Test func theReceiptScenarioExportsEveryCapturedFieldAndItsRunFolder() async throws {
        let runs = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-runs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: runs) }
        let export = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/claude-receipt.json"), runsFolder: runs)
        let capture = try #require(export.captures?.first)
        let record = capture.stored
        #expect(capture.folder == "run-20261210T120000Z/S-900/20261210T120030Z-claude-code")
        #expect(record.exit == .completed)
        #expect(record.receipt == fixtureReceipt)
        #expect(record.traps == fixtureTraps)
        #expect(record.diffstat.contains("README.md"))
        #expect(record.tail.count == 4)
        #expect(record.lastOutput?.command == "./test/run.sh")
        #expect(record.tokens.total == 2048)
        #expect(record.account == .claudeCode)
        #expect(record.duration == 0)
        #expect(record.configCommit?.sha == "5d2c0a9e8b7f6a5d4c3b2a1f0e9d8c7b6a5f4e3d")
        #expect(record.worktree == export.sessions.first?.workingDirectory)
        #expect(capture.files[RunFolder.receiptFile] == record.receipt)
        #expect(FileManager.default.fileExists(
            atPath: runs.appendingPathComponent(capture.folder).appendingPathComponent(RunFolder.tailFile).path))
        let json = String(decoding: try ScenarioRunner.encode(export), as: UTF8.self)
        #expect(json.contains(#""output" : "== planning checks"#))
    }

    private func runFolderFiles(_ record: SessionRecord) throws -> [String: String] {
        let folder = URL(fileURLWithPath: try #require(record.folder), isDirectory: true)
        var files: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            files[name] = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        }
        return files
    }
}

extension ExitCaptureTests {
    @Test func aReopenedStoreLinksTheUnchangedOriginalToItsOwnReceipt() async throws {
        let setup = try await Setup.make()
        let original = try await setup.run("claude-with-receipt.jsonl")
        await setup.store.close()
        let reopened = try Store(folder: setup.store.fileURL.deletingLastPathComponent())
        let receipts = try await reopened.attempts()
        #expect(receipts.count == 1)
        let receipt = try #require(receipts.first)
        #expect(receipt.reportedOutcome == .landed)
        #expect(receipt.usage == original.tokens)
        #expect(receipt.session == original.session)
        let file = setup.runFolder.url.appendingPathComponent(receipt.evidence)
        #expect(try SessionRecord.decoded(Data(contentsOf: file)) == original)
        let message = file.deletingLastPathComponent().appendingPathComponent("receipt.md")
        #expect(try String(contentsOf: message, encoding: .utf8) == fixtureReceipt)
        let stem = setup.runFolder.url.appendingPathComponent("attempts/\(receipt.fileStem)")
        #expect(try Data(contentsOf: stem.appendingPathExtension("json")) == receipt.encoded())
        let summary = try String(contentsOf: stem.appendingPathExtension("md"), encoding: .utf8)
        #expect(summary.contains("Reported outcome: landed"))
        #expect(!summary.contains("README.md"))
        #expect(!summary.contains(setup.folder.path))
        #expect(!summary.contains("fixture-session-4"))
        await reopened.close()
    }

    @Test func migrationLeavesOldSessionsAloneAndNeverInfersTheirUsage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = ManualClock().now
        let old = try Store(folder: folder, migrations: Array(Schema.migrations.prefix(26)))
        let session = SessionRecord(
            item: "old", account: .codex, startedAt: now, endedAt: now,
            exit: .completed, worktree: "")
        try await old.recordSession(session)
        await old.close()
        let current = try Store(folder: folder)
        #expect(try await current.sessions() == [session])
        #expect(try await current.attempts().isEmpty)
        await current.close()
    }
}

extension ExitCaptureTests {
    @Test func failedLaunchLeavesACrashWithoutAWorkerMessageOrInventedUsage() async throws {
        let queue = try String(contentsOf: Repository.fixture("queues/routing.json"), encoding: .utf8)
        let reading = try WorkSourceAdapter.parse(queue).get()
        let item = try #require(reading.items.first { $0.id == "S-15" })
        let setup = try await Setup.make(item: item.id)
        let adapter = ClaudeAdapter(
            executable: setup.repo.folder.appendingPathComponent("missing-cli"), runner: SystemProcessRunner(),
            clock: setup.clock, environment: [:], policy: .fixture(.claudeCode))
        let ledger = try await Ledger(store: setup.store, sources: [], probes: [], clock: setup.clock)
        let manager = WorktreeManager(
            git: setup.repo.git, store: setup.store, root: setup.repo.worktreeRoot, clock: setup.clock)
        let dispatcher = Dispatcher(
            store: setup.store, ledger: ledger, worktrees: manager, adapters: [adapter], checkout: { _ in nil },
            runFolder: setup.runFolder, clock: setup.clock)
        let lease = ItemLease(
            item: setup.record.item, repository: item.repository, account: .claudeCode,
            run: setup.runFolder.url.lastPathComponent, takenAt: setup.clock.now)
        try #require(try await setup.store.takeLease(lease))
        let request = SessionRequest(item: lease.item, prompt: "private prompt", worktree: setup.folder)
        await #expect(throws: (any Error).self) {
            try await dispatcher.launchSession(
                request, with: adapter, lease: lease, worktree: setup.record, startedAt: setup.clock.now, row: item)
        }
        let receipt = try #require(try await setup.store.attempts().first)
        #expect(receipt.identity.sourceRevision == "0123456789abcdef0123456789abcdef01234567")
        #expect(receipt.exit == "crashed")
        #expect(receipt.usage == nil && receipt.reportedOutcome == nil)
        #expect(receipt.missing.contains("receipt"))
        #expect(!String(decoding: try receipt.encoded(), as: UTF8.self).contains("private prompt"))
    }

    @Test func anInterruptedFilePairResumesFromCommittedBytes() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = try Store(folder: folder)
        let root = RunFolder(url: folder.appendingPathComponent("run"))
        let files = root.url.appendingPathComponent("attempts")
        let now = ManualClock().now
        let session = try root.write(SessionRecord(
            item: "test", account: .codex, startedAt: now, endedAt: now, exit: .killed, worktree: ""))
        let identity = try await writer.attemptIdentity(repository: "fixture", item: "test", run: "run", account: .codex)
        try Data("obstacle".utf8).write(to: files)
        await #expect(throws: (any Error).self) {
            try await writer.finishCapture(session, identity: identity, observedUsage: false, leaseUpdate: nil)
        }
        let receipt = try #require(try await writer.attempts().first)
        await writer.close()
        let store = try Store(folder: folder)
        try FileManager.default.moveItem(at: files, to: folder.appendingPathComponent("preserved"))
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let json = files.appendingPathComponent(receipt.fileStem + ".json")
        try receipt.encoded().write(to: json)
        let summary = files.appendingPathComponent(receipt.fileStem + ".md")
        try Data("unexpected".utf8).write(to: summary)
        await #expect(throws: CocoaError.self) { try await store.publishAttempts() }
        #expect(try String(contentsOf: summary, encoding: .utf8) == "unexpected")
        try FileManager.default.moveItem(at: summary, to: folder.appendingPathComponent("preserved-summary"))
        try await store.publishAttempts()
        #expect(try String(contentsOf: summary, encoding: .utf8) == receipt.summary)
        #expect(try await store.attempts() == [receipt])
        await store.close()
    }
}
