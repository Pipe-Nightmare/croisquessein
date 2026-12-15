import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct ImprovementNotesTests {
    @Test func theStoredReceiptKeepsBothNotesInOrderWithTheirOriginalFieldValues() async throws {
        let result = try await stored(receipt("two"))
        #expect(result.state == .notes && result.rejections.isEmpty)
        #expect(result.notes == [
            note(
                category: "Tests-and-Builds", observation: "The package rebuilt after a prose-only edit.",
                evidence: "`test/run.sh` exited 0 after 42 seconds.",
                proposal: "Check the changed paths before compiling.", target: "test/run.sh"),
            note(
                category: "tooling",
                observation: "The command rejected a registered fixture.\n    It described the same fixture as ready on the previous line.",
                evidence: "docs/ADAPTERS.md:48", proposal: "Print the failing field's name.",
                target: "`croisquessein-dev run`"),
        ])
    }

    @Test func missingEvidenceTargetAndUnknownCategoryStayWithTheSession() async throws {
        let oneBad = try await stored(receipt("three-one-bad"))
        #expect(oneBad.notes.map(\.category) == ["brief", "tokens"])
        #expect(oneBad.rejections == [.init(
            number: 2, reason: .noEvidence, note: note(
                category: "dispatch", observation: "The hand-off took a second attempt.",
                evidence: "", proposal: "Change its starting tier.", target: "/work-project"))])

        let malformed = try await stored("""
            ## Improvements
            - Category: tooling
              Evidence: test/run.sh exited 1
            - Category: operations
              Evidence: doc.md:4
              Target: doc.md
            - The command failed.
              Evidence: cmd exited 1
              Target: cmd
            """)
        #expect(malformed.state == .notes)
        #expect(malformed.notes.isEmpty)
        #expect(malformed.rejections.map(\.number) == [1, 2, 3])
        #expect(malformed.rejections.map(\.reason) == [.noTarget, .unknownCategory, .unknownCategory])
        #expect(malformed.rejections[1].note.target == "doc.md")
    }

    @Test func validNotesAboveTheLimitAreRejectedInReceiptOrder() async throws {
        let two = try receipt("two").components(separatedBy: "## Traps")[0]
        let result = try await stored(two + """
            - Category: dispatch
              Evidence: log.txt:7
              Target: /work-project
            """)
        #expect(result.notes.map(\.category) == ["Tests-and-Builds", "tooling"])
        #expect(result.rejections.map(\.number) == [3])
        #expect(result.rejections.map(\.reason) == [.overLimit])
    }

    @Test func noneAndMissingReceiptsAreRecordedSeparately() async throws {
        #expect(try await stored(receipt("none")) == ImprovementNotes(state: .none))
        #expect(try await stored(receipt("missing")) == ImprovementNotes(state: .missing))
        #expect(try await stored(nil) == ImprovementNotes(state: .missing))
    }

    @Test func theStoreReadsConfiguredHeadingsLabelsAndLimits() async throws {
        var settings = ImprovementNoteSettings()
        settings.heading = "Feedback"
        settings.category = "Area"
        settings.observation = "What happened"
        settings.evidence = "Proof"
        settings.proposal = "Change"
        settings.target = "Where"
        let custom = """
            ## Improvements

            None

            ## Feedback

            - **Area:** CODE-HEALTH
              **What happened**: The command omitted its help.
              Proof: cmd --help exited 0
              Change: Print help.
              Where: cmd

            ## More
            Where: something else
            """
        let expected = note(
            category: "CODE-HEALTH", observation: "The command omitted its help.",
            evidence: "cmd --help exited 0", proposal: "Print help.", target: "cmd")
        #expect(try await stored(custom, settings: settings).notes == [expected])
        settings.limit = 0
        #expect(try await stored(custom, settings: settings).rejections == [
            .init(number: 1, reason: .overLimit, note: expected),
        ])
    }

    @Test func settingsFromBeforeNotesKeepTheOldFlagFactorAndUseTheNewDefaults() throws {
        let previous = try JSONDecoder().decode(ImprovementSettings.self, from: Data(#"{"flagFactor":3}"#.utf8))
        #expect(previous == ImprovementSettings(flagFactor: 3, receiptNotes: ImprovementNoteSettings()))
    }

    @Test func theScenarioLaunchesTheBriefAndExportsTheFourStoredReceipts() async throws {
        let result = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/improvement-notes.json"))
        let drop = try #require(result.drops?.first)
        let brief = try #require(drop.brief)
        #expect(drop.outcome == "started")
        #expect(drop.prompt?.contains(brief) == true)
        #expect(brief.hasSuffix(ImprovementNoteSettings().briefInstruction + "\n\n" + OutcomeSettings().briefInstruction()))
        let receipts = try #require(result.improvementNotes)
        #expect(receipts.map(\.fixture) == [
            "improvements-two.md", "improvements-three-one-bad.md", "improvements-none.md", "improvements-missing.md",
        ])
        #expect(receipts.map(\.result.state) == [.notes, .notes, .none, .missing])
        #expect(receipts.map { $0.result.notes.count } == [2, 2, 0, 0])
        #expect(receipts.flatMap(\.result.rejections).map(\.reason) == [.noEvidence])
    }

    private func stored(_ receipt: String?, settings: ImprovementNoteSettings? = nil) async throws -> ImprovementNotes {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("improvement-notes-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        if let settings { try await store.setImprovementSettings(ImprovementSettings(receiptNotes: settings)) }
        #expect(try await store.improvementNotes(sessionID: 1) == nil)
        let date = Date(timeIntervalSince1970: 500)
        let id = try await store.recordSession(SessionRecord(
            item: "S-61", account: .codex, startedAt: date, endedAt: date, exit: .completed, receipt: receipt,
            worktree: folder.path))
        return try #require(await store.improvementNotes(sessionID: id))
    }

    private func receipt(_ name: String) throws -> String {
        try String(contentsOf: Repository.fixture("receipts/improvements-\(name).md"), encoding: .utf8)
    }

    private func note(category: String, observation: String, evidence: String, proposal: String, target: String)
        -> ImprovementNote
    {
        ImprovementNote(
            category: category, observation: observation, evidence: evidence, proposal: proposal, target: target)
    }
}
