import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct FilingTests {
    @Test func fixturePreservesJSONEvidenceRefusalExpiryAndAudit() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/inbox-filing.json"))
        let filing = try #require(export.inboxFilings?.first)
        let candidate = try #require(filing.before.entries.first)
        #expect(candidate.kind == .improvementCandidate)
        #expect(candidate.sightingCount == 3)
        #expect(candidate.blockedItems == 0)
        #expect(filing.request.category == .codeHealth)
        #expect(filing.request.target == "sources/picker.swift")
        #expect(filing.request.repository == "orchard/harvest")
        #expect(filing.request.proposal == "Document the helper’s entry point")
        #expect(filing.request.sightings.map(\.item) == ["S-910", "S-911", "S-912"])
        let evidence = filing.request.sightings.compactMap { sighting in
            if case .note(let note) = sighting.evidence { return note.evidence }
            return nil
        }
        #expect(evidence == [
            "PickerTests.swift:12\nOutput: \"short retry\" left $HOME and {target} literal.",
            "PickerTests.swift:24\nExit: 1 after the retry window.",
            "PickerTests.swift:31\nThe same fallback ran twice.",
        ])
        #expect(filing.afterRefusal.entries == [candidate])
        #expect(filing.afterRefusal.actionStatus[candidate.id] == .refused("exited 1: fixture filing refused"))
        #expect(filing.filedAfterRefusal.isEmpty)
        let filed = try #require(filing.filed.first)
        #expect(filing.filed.count == 1)
        #expect(filed.fingerprint == "code-health|sources/picker.swift")
        #expect(filed.rowID == "B-901")
        #expect(filed.repository == filing.request.repository)
        #expect(filed.filedAt == Date(timeIntervalSince1970: 1_797_076_803))
        #expect(filing.afterAccept.entries.isEmpty)
        #expect(filing.afterDrop.entries.isEmpty)
        #expect(filing.duringMute.entries.isEmpty)
        #expect(filing.afterExpiry.entries.isEmpty)
        let reopened = try #require(filing.reopened.first)
        #expect(reopened.sightings.map(\.item) == ["S-940", "S-941", "S-942"])
        #expect(filing.actions.map(\.reason) == [
            "improvement accepted by the person at the Mac",
            "improvement dropped by the person at the Mac: The loader is being removed",
        ])
    }

    @Test func unsettledFilingCannotBeSubmittedOrDroppedAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-filing-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        let clock = ScenarioClock(now: Date(timeIntervalSince1970: 1_797_076_800))
        let scenario = FilingScenario(repository: "example/harvest", acceptTarget: "Sources/Picker.swift",
                                      dropTarget: "Sources/Loader.swift", proposal: "Clarify the helper",
                                      evidence: ["An observation"], dropReason: "Already fixed")
        try await store.setImprovementSettings(ImprovementSettings(noteSightings: 1))
        try await scenario.recordSightings(scenario.evidence, prefix: "S-1", target: scenario.acceptTarget,
                                           store: store, clock: clock)
        let candidate = try #require(try await store.improvementCandidates().first)
        let queue = QueueState()
        let settings = WorkSourceSettings()
        let shell = WorkSourceCommand(runner: FakeProcessRunner { _ in .init() }, clock: clock, home: folder)
        let actions = InboxActions(inbox: Inbox(store: store), tool: DecisionToolAdapter(command: shell), clock: clock)
        await #expect(throws: InboxActionError.filingCommandNotSet) {
            try await actions.perform(.acceptCandidate, entryID: candidate.inboxID, queue: queue, settings: settings)
        }
        await #expect(throws: InboxActionError.missingDropReason) {
            try await actions.perform(.dropCandidate(" "), entryID: candidate.inboxID, queue: queue, settings: settings)
        }
        try await store.setImprovementSettings(ImprovementSettings(noteSightings: 1, filingCommand: "file-improvement"))
        _ = try await store.beginFilingCandidate(entryID: candidate.inboxID)
        let reopened = try Store(folder: folder)
        await #expect(throws: InboxActionError.filingAlreadySubmitted) {
            try await reopened.beginFilingCandidate(entryID: candidate.inboxID)
        }
        await #expect(throws: InboxActionError.filingAlreadySubmitted) {
            try await actions.perform(.dropCandidate("Already fixed"), entryID: candidate.inboxID, queue: queue, settings: settings)
        }
        #expect(try await actions.state(queue: queue).actionStatus[candidate.inboxID] == .filing)
        let failure = CommandFailure(at: clock.now, problem: .timedOut)
        try await store.failFilingCandidate(candidate, failure: failure)
        #expect(try await actions.state(queue: queue).actionStatus[candidate.inboxID] == .uncertain(failure.description))
        await #expect(throws: InboxActionError.filingAlreadySubmitted) {
            try await actions.perform(.acceptCandidate, entryID: candidate.inboxID, queue: queue, settings: settings)
        }
        await #expect(throws: InboxActionError.staleEntry) {
            try await actions.perform(.acceptCandidate, entryID: "not-current", queue: queue, settings: settings)
        }
        #expect(try await store.filedImprovements().isEmpty)
    }

    @Test func stdinDoesNotBlockOutputOrCrashWhenChildClosesIt() async throws {
        let runner = SystemProcessRunner()
        let folder = FileManager.default.temporaryDirectory
        let command = WorkSourceCommand(runner: runner, clock: SystemClock(), home: folder)
        let large = Data(repeating: 0x78, count: 131_072)
        #expect(await command.run("wc -c", standardInput: large).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        } == .success("131072"))
        #expect(await command.run("exec 0<&-; printf 'closed\\n'", standardInput: large) == .success("closed"))
        #expect(await command.run("wc -c").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        } == .success("0"))
    }

    @Test func blankIDIsUncertainAndLegacySettingsUseDefaults() async throws {
        let old = try JSONDecoder().decode(ImprovementSettings.self, from: Data(#"{"noteSightings":2}"#.utf8))
        #expect(old.noteSightings == 2)
        #expect(old.filingCommand.isEmpty)
        #expect(old.muteDays == 30)
        let clock = SystemClock()
        let command = WorkSourceCommand(runner: SystemProcessRunner(), clock: clock,
                                        home: FileManager.default.temporaryDirectory)
        let fingerprint = try #require(ImprovementFingerprint(category: .tokens, target: "chore", worktree: ""))
        let request = FilingRequest(ImprovementCandidate(fingerprint: fingerprint, raisedAt: clock.now, sightings: []))
        let adapter = CommandFilingAdapter(command: command)
        #expect(await adapter.file(request, command: "cat >/dev/null; printf 'missing id\\n'") ==
                .failure(.unreadable("the filing command did not print a row ID")))
    }
}
