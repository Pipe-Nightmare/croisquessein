import CroisquesseinTestSupport
import Darwin
import Foundation
import Testing
@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends. It stands in for the home folder the
/// commands run in, so no test reads the real one.
private struct TempFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-worksource-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// `text` quoted for `/bin/sh`, so a checkout path with spaces still works.
private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// The command line that runs the fake `tool` (`queue` or `decisions`) on `file`.
private func fixtureCommand(_ tool: String, _ file: URL) -> String {
    quoted(Repository.fixture("bin/\(tool)").path) + " " + quoted(file.path)
}

private func queueFixture(_ name: String) -> URL { Repository.fixture("queues/\(name)") }

/// A fixture file's lines, for a `FakeProcessRunner` to print.
private func lines(_ name: String) throws -> [String] {
    try String(contentsOf: queueFixture(name), encoding: .utf8).split(separator: "\n").map(String.init)
}

/// Every id, in order.
private func ids(_ state: QueueState) -> [String] { state.items.map(\.id) }

@Suite struct WorkSourceTests {
    @Test func serviceRefreshPreservesRoutingUntilTheNextBoundary() async throws {
        let folder = try TempFolder()
        let home = try TempFolder()
        let file = home.url.appendingPathComponent("queue.json")
        try FileManager.default.copyItem(at: queueFixture("routing.json"), to: file)
        let service = RunService(folder: folder.url, clock: ManualClock(), home: home.url)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: fixtureCommand("queue", file))))
        let live = await service.liveState()
        await live.settled()
        let routing = try await client.snapshot().queue
        try Data(contentsOf: queueFixture("mixed.json")).write(to: file, options: .atomic)
        await live.itemEnded()
        await live.settled()
        let mixed = try await client.snapshot().queue
        await service.stop()

        #expect(routing.queueRead.status == .fresh)
        #expect(ids(routing) == ["I-03", "S-15", "S-14", "S-16", "S-17"])
        #expect(routing.refusedItems == [
            Refusal(index: 5, id: nil, reason: "'id' is missing"),
            Refusal(index: 6, id: "S-15", reason: "repeats an earlier row's id"),
        ])
        let fast = try #require(routing.items.first { $0.id == "S-15" })
        #expect(fast.tier == .tier(3))
        #expect(fast.workerTier == .fast && fast.suggestedWorkerTier == .fast)
        #expect(fast.tierSource == .explicit && fast.complexityHint == .low)
        #expect(fast.sourceRevision == "0123456789abcdef0123456789abcdef01234567")
        let normal = try #require(routing.items.first { $0.id == "S-14" })
        #expect(normal.tier == .tier(1))
        #expect(normal.workerTier == .default && normal.tierSource == .classDefault)
        #expect(normal.complexityHint == .standard)
        #expect(routing.items.first?.suggestedWorkerTier == nil)
        #expect(routing.routingWarnings.map(\.id) == ["S-16", "S-17"])
        #expect(routing.routingWarnings.map(\.routingWarnings) == [[.conflictingHints], [.unknownTierSource]])
        #expect(routing.routingWarnings.allSatisfy { $0.suggestedWorkerTier == .default })
        #expect(routing.items.last?.tierSource == .unknown)
        let bytes = try JSONEncoder().encode(routing.items)
        #expect(try JSONDecoder().decode([QueueItem].self, from: bytes) == routing.items)

        #expect(mixed.queueRead.status == .fresh)
        #expect(ids(mixed) == ["GATE-01", "D-90", "I-03", "S-14", "S-15", "STD-01", "CH-02"])
        #expect(mixed.refusedItems == [Refusal(index: 2, id: nil, reason: "'id' is missing")])
        #expect(mixed.routingWarnings.isEmpty)
        #expect(mixed.items.allSatisfy {
            $0.suggestedWorkerTier == nil && $0.tierSource == nil && $0.complexityHint == nil && $0.sourceRevision == nil
        })
    }

    @Test func nullAdviceAndFullSHA256StayIndependent() throws {
        let revision = String(repeating: "ab", count: 32)
        let output = #"""
        {"format":1,"items":[{"id":"S-1","title":"t","repository":"r","class":2,"version":"v",
        "lane":"l","landing":"o","skill":"s","workerTier":null,"tierSource":"class-default",
        "sourceRevision":"\#(revision)","complexityHint":null}]}
        """#
        let reading = try WorkSourceAdapter.parse(output).get()
        let row = try #require(reading.items.first)
        #expect(row.suggestedWorkerTier == nil && row.complexityHint == nil)
        #expect(row.tierSource == .classDefault && row.sourceRevision == revision)
        #expect(row.routingWarnings.isEmpty)
    }

    @Test(arguments: [
        (#""workerTier":true"#, QueueItem.RoutingWarning.invalidWorkerTier),
        (#""workerTier":"other""#, .invalidWorkerTier),
        (#""workerTier":"fast","tierSource":[]"#, .unknownTierSource),
        (#""workerTier":"fast","complexityHint":"maybe""#, .invalidComplexityHint),
        (#""workerTier":"fast","sourceRevision":"abc""#, .invalidSourceRevision),
        (#""workerTier":"fast","sourceRevision":"0123456789abcdef0123456789abcdef0123456x""#, .invalidSourceRevision),
        (#""workerTier":"fast","sourceRevision":"０123456789abcdef0123456789abcdef012345""#, .invalidSourceRevision),
        (#""workerTier":"default","complexityHint":"low""#, .conflictingHints),
    ])
    func badAdviceKeepsTheRowButCannotSuggestFast(fields: String, warning: QueueItem.RoutingWarning) throws {
        let output = #"""
        {"format":1,"items":[{"id":"S-1","title":"t","repository":"r","class":2,"version":"v",
        "lane":"l","landing":"o","skill":"s",\#(fields)}]}
        """#
        let reading = try WorkSourceAdapter.parse(output).get()
        #expect(reading.refused.isEmpty)
        let row = try #require(reading.items.first)
        #expect(row.routingWarnings == [warning])
        #expect(row.suggestedWorkerTier == .default)
        #expect(try JSONDecoder().decode(QueueItem.self, from: JSONEncoder().encode(row)) == row)
    }

    @Test func theMixedQueueComesBackInRankOrderWithEveryFieldRead() async throws {
        let home = try TempFolder()
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: fixtureCommand("queue", queueFixture("mixed.json"))),
            clock: ManualClock(), home: home.url)
        let state = await source.refresh()
        #expect(state.queueRead.status == .fresh, "\(String(describing: state.queueRead.failure))")
        // `first` rows, then class 0 to 7 (stable within a class), then `lastAlone` rows.
        #expect(ids(state) == ["GATE-01", "D-90", "I-03", "S-14", "S-15", "STD-01", "CH-02"])
        #expect(state.items.first { $0.id == "S-14" } == QueueItem(
            id: "S-14", title: "The watcher snapshots every few minutes", repository: "example/alpha",
            itemClass: .slice, version: "v1.0.0", lane: "AGENTS", tier: .tier(1), waitsOnItems: ["S-13"],
            waitsOnDecisions: ["D-90"], ownedPaths: ["Sources/Watcher/**", "Tests/WatcherTests.swift"],
            landing: "origin/master", brief: "SLICES.md#s-14", skill: "do-slice"))
        #expect(state.items.first?.placement == .first)
        #expect(state.items.last?.placement == .lastAlone)
        #expect(state.items.first { $0.id == "STD-01" }?.landing == "merge-queue")
    }

    @Test func anItemMissingTierReadsUntiered() async throws {
        guard case .success(let reading) = WorkSourceAdapter.parse(try lines("mixed.json").joined(separator: "\n")) else {
            Issue.record("mixed.json did not parse")
            return
        }
        let s15 = try #require(reading.items.first { $0.id == "S-15" })
        #expect(s15.tier == .untiered)
        #expect(s15.tier.description == "untiered")
        #expect(reading.items.first { $0.id == "I-03" }?.tier == .tier(2))
    }

    @Test func anUnknownFieldIsIgnoredAndAnItemMissingItsIdIsRefusedWithTheOthersKept() async throws {
        let home = try TempFolder()
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: fixtureCommand("queue", queueFixture("mixed.json"))),
            clock: ManualClock(), home: home.url)
        let state = await source.refresh()
        #expect(state.refusedItems == [Refusal(index: 2, id: nil, reason: "'id' is missing")])
        #expect(state.items.count == 7)
        #expect(state.refusedItems.first?.description == "row 2: 'id' is missing")
    }

    @Test(arguments: [
        (#"{"id": "X-1", "title": "t", "repository": "r", "class": 9, "version": "v", "lane": "l", "landing": "o", "skill": "s"}"#,
         "'class' is 9, not a rank from 0 to 7"),
        (#"{"id": "X-1", "title": "t", "repository": "r", "class": 2, "version": "v", "lane": "l", "tier": 4, "landing": "o", "skill": "s"}"#,
         "'tier' is 4, not a tier from 1 to 3"),
        (#"{"id": "X-1", "title": "t", "repository": "r", "class": 2, "version": "v", "lane": "l", "landing": "o"}"#,
         "needs a brief or a skill"),
        (#"{"id": "X-1", "title": "t", "repository": "r", "class": "two", "version": "v", "lane": "l", "landing": "o", "skill": "s"}"#,
         "'class' is not a Int"),
        (#"{"id": " ", "title": "t", "repository": "r", "class": 2, "version": "v", "lane": "l", "landing": "o", "skill": "s"}"#,
         "'id' is empty"),
        (#"{"id": "X-1", "title": "t", "class": 2, "version": "v", "lane": "l", "landing": "o", "skill": "s"}"#,
         "'repository' is missing"),
        (#""a string, not a row""#, "is not an object"),
    ])
    func aMalformedRowIsRefusedNamingItsField(row: String, reason: String) throws {
        let good = #"{"id": "OK-1", "title": "t", "repository": "r", "class": 2, "version": "v", "lane": "l", "landing": "o", "skill": "s"}"#
        let result = WorkSourceAdapter.parse(#"{"format": 1, "items": [\#(good), \#(row)]}"#)
        guard case .success(let reading) = result else {
            Issue.record("did not parse: \(result)")
            return
        }
        #expect(reading.items.map(\.id) == ["OK-1"])
        #expect(reading.refused.map(\.reason) == [reason])
        #expect(reading.refused.map(\.index) == [1])
    }

    @Test func aRepeatedIdIsRefusedAndTheFirstKept() throws {
        let row = #"{"id": "S-1", "title": "%@", "repository": "r", "class": 2, "version": "v", "lane": "l", "landing": "o", "skill": "s"}"#
        let output = #"{"format": 1, "items": [\#(row.replacingOccurrences(of: "%@", with: "first")), \#(row.replacingOccurrences(of: "%@", with: "second"))]}"#
        let reading = try WorkSourceAdapter.parse(output).get()
        #expect(reading.items.map(\.title) == ["first"])
        #expect(reading.refused == [Refusal(index: 1, id: "S-1", reason: "repeats an earlier row's id")])
    }

    @Test func twoQueueKeysMayShareAProjectsDisplayNumberButNotAKey() throws {
        // S-131: two projects both number a row B-26. Distinct queue keys keep both rows.
        func row(_ id: String, _ repository: String, _ display: String?) -> String {
            let number = display.map { #", "displayID": \#($0)"# } ?? ""
            return #"{"id": "\#(id)", "title": "\#(id)", "repository": "\#(repository)", "class": 1, "version": "v", "lane": "l", "landing": "o", "skill": "s"\#(number)}"#
        }
        let rows = [
            row("alpha/B-26", "example/alpha", #""B-26""#),
            row("beta/B-26", "example/beta", #""B-26""#),
            row("beta/B-26", "example/beta", #""B-27""#),
            row("H-7", "example/beta", nil),
            row("H-8", "example/beta", #""  ""#),
            row("H-9", "example/beta", "9"),
        ]
        let output = #"{"format": 1, "items": ["# + rows.joined(separator: ", ") + "]}"
        let reading = try WorkSourceAdapter.parse(output).get()
        #expect(reading.items.map(\.id) == ["alpha/B-26", "beta/B-26", "H-7", "H-8", "H-9"])
        #expect(reading.items.map(\.displayID) == ["B-26", "B-26", nil, nil, nil])
        #expect(reading.items.map(\.shownID) == ["B-26", "B-26", "H-7", "H-8", "H-9"])
        // A repeated queue key is still refused, whatever number it shows.
        #expect(reading.refused == [Refusal(index: 2, id: "beta/B-26", reason: "repeats an earlier row's id")])

        // The number survives the snapshot's encoding; an older row writes none.
        let encoded = try JSONEncoder().encode(reading.items)
        #expect(try JSONDecoder().decode([QueueItem].self, from: encoded) == reading.items)
        let older = try #require(String(data: try JSONEncoder().encode(reading.items[2]), encoding: .utf8))
        #expect(!older.contains("displayID"))
    }

    @Test(arguments: [
        (#"{"items": []}"#, "'format' is missing"),
        (#"{"format": 2, "items": []}"#, "format 2 is newer than the 1 this build reads"),
        (#"{"format": 1}"#, "'items' is missing"),
    ])
    func outputThatIsNotAQueueIsUnreadable(output: String, reason: String) {
        #expect(WorkSourceAdapter.parse(output) == .failure(.unreadable(reason)))
    }

    @Test func outputThatIsNotJSONSaysSo() throws {
        guard case .failure(.unreadable(let reason)) = WorkSourceAdapter.parse("not json") else {
            Issue.record("not json was read")
            return
        }
        #expect(reason.hasPrefix("not JSON: "))
        #expect(DecisionsAdapter.parse("") == WorkSourceAdapter.parse("").map { _ in DecisionsReading(decisions: [], refused: []) })
    }

    @Test func theEmptyQueueIsFreshWithNoItems() async throws {
        let home = try TempFolder()
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: fixtureCommand("queue", queueFixture("empty.json"))),
            clock: ManualClock(), home: home.url)
        let state = await source.refresh()
        #expect(state.queueRead.status == .fresh)
        #expect(state.items.isEmpty && state.refusedItems.isEmpty)
    }

    /// The `queue-read` walk (D-15): the export lists the ranked items and owed decisions, then the
    /// queue command breaks and the export keeps them, marked stale with its age and stderr.
    @Test func aCommandExitingNonZeroShowsItsStderrAndKeepsTheLastGoodQueueStaleWithItsAge() async throws {
        let home = try TempFolder()
        let queueFile = home.url.appendingPathComponent("queue.json")
        try FileManager.default.copyItem(at: queueFixture("mixed.json"), to: queueFile)
        let clock = ManualClock()
        let start = clock.now
        let source = WorkSource(
            settings: WorkSourceSettings(
                queueCommand: fixtureCommand("queue", queueFile),
                decisionsCommand: fixtureCommand("decisions", queueFixture("decisions.json"))),
            clock: clock, home: home.url)
        let good = await source.refresh()
        #expect(good.queueRead == CommandRead(isSet: true, readAt: start))
        let export = try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(CroisquesseinSnapshot(queue: good)))
        #expect(export.queue == good)
        #expect(ids(export.queue) == ["GATE-01", "D-90", "I-03", "S-14", "S-15", "STD-01", "CH-02"])
        #expect(export.queue.decisions.map(\.id) == ["D-90", "D-04"])

        try FileManager.default.removeItem(at: queueFile)
        try FileManager.default.copyItem(at: queueFixture("broken.json"), to: queueFile)
        clock.advance(by: .seconds(300))
        let stale = await source.itemBoundary()
        #expect(stale.queueRead.status == .stale)
        #expect(stale.items == good.items)
        #expect(stale.queueRead.readAt == start)
        let failure = try #require(stale.queueRead.failure)
        #expect(failure.at == start.addingTimeInterval(300))
        #expect(failure.problem == .exited(2, stderr: "queue: cannot read origin/master: fatal: unable to access the remote"))
        #expect(failure.description == "exited 2: queue: cannot read origin/master: fatal: unable to access the remote")
        #expect(stale.queueRead.age(at: clock.now) == 300)
        clock.advance(by: .seconds(60))
        #expect(stale.queueRead.age(at: clock.now) == 360)
        // The decisions command still answered, so its list is fresh.
        #expect(stale.decisionsRead.status == .fresh)
        let staleExport = try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(CroisquesseinSnapshot(queue: stale)))
        #expect(staleExport.queue == stale)

        // Mended: the next boundary reads it fresh again.
        try FileManager.default.removeItem(at: queueFile)
        try FileManager.default.copyItem(at: queueFixture("empty.json"), to: queueFile)
        let mended = await source.itemBoundary()
        #expect(mended.queueRead == CommandRead(isSet: true, readAt: clock.now))
        #expect(mended.items.isEmpty)
    }

    @Test func aCommandThatHasNeverSucceededReadsFailedWithNothingKept() async throws {
        let home = try TempFolder()
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: fixtureCommand("queue", queueFixture("broken.json"))),
            clock: ManualClock(), home: home.url)
        let state = await source.refresh()
        #expect(state.queueRead.status == .failed)
        #expect(state.items.isEmpty)
        #expect(state.queueRead.age(at: Date()) == nil)
    }

    @Test func theDecisionsCommandsOwedDecisionsComeBackWithRepositoryAndCitingItems() async throws {
        let home = try TempFolder()
        let source = WorkSource(
            settings: WorkSourceSettings(decisionsCommand: fixtureCommand("decisions", queueFixture("decisions.json"))),
            clock: ManualClock(), home: home.url)
        let state = await source.refresh()
        #expect(state.decisionsRead.status == .fresh)
        #expect(state.decisions == [
            OwedDecision(
                id: "D-90", title: "Which watcher interval is the default?", repository: "example/alpha",
                citedBy: ["S-14", "S-15"]),
            OwedDecision(id: "D-04", title: "Which licence does beta take?", repository: "example/beta"),
        ])
        #expect(state.refusedDecisions.isEmpty)
        #expect(state.queueRead.status == .notSet)
    }

    @Test func aDecisionMissingItsRepositoryIsRefusedAndTheOthersKept() throws {
        let output = #"{"format": 1, "decisions": [{"id": "D-1", "title": "t"}, {"id": "D-2", "title": "t", "repository": "r"}]}"#
        let reading = try DecisionsAdapter.parse(output).get()
        #expect(reading.decisions.map(\.id) == ["D-2"])
        #expect(reading.refused == [Refusal(index: 0, id: "D-1", reason: "'repository' is missing")])
    }
    @Test func twoProjectsMayEachOweADecisionWithTheSameIdButOneProjectMayNotRepeatIt() throws {
        // B-29: a decision is keyed by its project and id, as `OwedDecision.inboxID` is.
        func row(_ title: String, _ repository: String) -> String {
            #"{"id": "D-04", "title": "\#(title)", "repository": "\#(repository)"}"#
        }
        let rows = [row("alpha", "example/alpha"), row("beta", "example/beta"), row("beta again", "example/beta")]
        let reading = try DecisionsAdapter.parse(#"{"format": 1, "decisions": ["# + rows.joined(separator: ", ") + "]}").get()
        #expect(reading.decisions.map(\.title) == ["alpha", "beta"])
        #expect(reading.decisions.map(\.inboxID) == ["decision:example/alpha:D-04", "decision:example/beta:D-04"])
        #expect(reading.refused == [Refusal(index: 2, id: "D-04", reason: "repeats an earlier decision in example/beta")])
    }

    @Test func anItemBoundaryRunsTheQueueCommandAgain() async throws {
        let queueLines = try lines("mixed.json")
        let decisionLines = try lines("decisions.json")
        let fake = FakeProcessRunner { request in
            request.arguments.last == "list-decisions" ? .exits(0, lines: decisionLines) : .exits(0, lines: queueLines)
        }
        let home = URL(fileURLWithPath: "/nonexistent/croisquessein-home", isDirectory: true)
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: "list-queue", decisionsCommand: "list-decisions"),
            runner: fake, clock: ManualClock(), home: home)
        func runs(_ command: String) -> Int { fake.requests.filter { $0.arguments == ["-c", command] }.count }

        await source.refresh()
        #expect(runs("list-queue") == 1)
        await source.itemBoundary()
        await source.itemBoundary()
        #expect(runs("list-queue") == 3)
        #expect(runs("list-decisions") == 3)
        #expect(await ids(source.state) == ["GATE-01", "D-90", "I-03", "S-14", "S-15", "STD-01", "CH-02"])

        // Each run is `/bin/sh -c` with only PATH and HOME, in the home folder.
        let request = try #require(fake.requests.first)
        #expect(request.executable.path == "/bin/sh")
        #expect(request.workingDirectory == home)
        #expect(request.environment == [
            "PATH": "/nonexistent/croisquessein-home/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": "/nonexistent/croisquessein-home",
        ])
    }

    @Test func noCommandSetRunsNothingAndReadsNotSet() async {
        let fake = FakeProcessRunner { _ in .exits(0) }
        let source = WorkSource(settings: WorkSourceSettings(queueCommand: "  "), runner: fake, clock: ManualClock())
        let state = await source.refresh()
        #expect(fake.requests.isEmpty)
        #expect(state.queueRead.status == .notSet)
        #expect(state.decisionsRead.status == .notSet)
    }

    @Test func changingACommandDropsTheOldAnswerAndAnUnchangedOneKeepsIt() async throws {
        let queueLines = try lines("mixed.json")
        let fake = FakeProcessRunner { _ in .exits(0, lines: queueLines) }
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: "a"), runner: fake, clock: ManualClock())
        await source.refresh()
        await source.update(WorkSourceSettings(queueCommand: "a", decisionsCommand: "d"))
        #expect(await source.state.items.count == 7)
        #expect(await source.state.decisionsRead.status == .notRead)
        await source.update(WorkSourceSettings(queueCommand: "b", decisionsCommand: "d"))
        #expect(await source.state.items.isEmpty)
        #expect(await source.state.queueRead.status == .notRead)
    }

    @Test func aHungCommandIsKilledAtTheTimeLimitAndReadsTimedOut() async throws {
        let fake = FakeProcessRunner { _ in Script(lines: [], ending: .hangs) }
        let clock = ManualClock()
        let source = WorkSource(settings: WorkSourceSettings(queueCommand: "hang"), runner: fake, clock: clock)
        let task = Task { await source.refresh() }
        await clock.waitForSleepers()
        clock.advance(by: WorkSourceCommand.timeLimit)
        let state = await task.value
        #expect(state.queueRead.failure == CommandFailure(at: clock.now, problem: .timedOut))
        #expect(fake.signals.map(\.signal) == [SIGKILL])
    }

    @Test func aCommandThatCannotStartOrIsSignalledSaysSo() async {
        let missing = FakeProcessRunner { _ in Script(ending: .cannotStart) }
        let cannot = await WorkSourceCommand(runner: missing, clock: ManualClock(), home: URL(fileURLWithPath: "/")).run("x")
        #expect(cannot == .failure(.couldNotStart("could not start /bin/sh: No such file or directory")))
        let killed = FakeProcessRunner { _ in Script(ending: .exits(ProcessExit(.signalled(SIGTERM)))) }
        let signalled = await WorkSourceCommand(runner: killed, clock: ManualClock(), home: URL(fileURLWithPath: "/")).run("x")
        #expect(signalled == .failure(.signalled(SIGTERM)))
        #expect(CommandFailure(at: Date(), problem: .signalled(SIGTERM)).description == "ended by signal 15")
    }

    @Test func aStateFileWithoutAQueueDecodesNotSetAndDatesReadAsISO8601() throws {
        let bare = try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1}"#.utf8))
        #expect(bare.queue == QueueState())
        #expect(bare.queue.queueRead.status == .notSet)
        let json = #"""
        {"version": 1, "queue": {"queueRead": {"isSet": true, "readAt": "2027-01-15T08:00:00Z",
         "failure": {"at": "2027-01-15T08:05:00Z", "problem": {"timedOut": {}}}}}}
        """#
        let read = try CroisquesseinSnapshot.decode(from: Data(json.utf8)).queue.queueRead
        #expect(read.status == .stale)
        #expect(read.failure.map { $0.at.timeIntervalSince(read.readAt!) } == 300)
        #expect(throws: SnapshotDecodingError.self) {
            try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1, "queue": {"queueRead": {"readAt": "soon"}}}"#.utf8))
        }
    }

    @Test func theWorkSourceSettingsAreStoredAndReadBack() async throws {
        let folder = try TempFolder()
        let store = try Store(folder: folder.url)
        #expect(try await store.workSourceSettings() == WorkSourceSettings())
        let settings = WorkSourceSettings(queueCommand: "queue alpha", decisionsCommand: "decisions")
        try await store.setWorkSourceSettings(settings)
        #expect(try await Store(folder: folder.url).workSourceSettings() == settings)
    }
}

private typealias Script = FakeProcessRunner.Script
