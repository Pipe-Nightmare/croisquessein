import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private let noon = try! Date("2026-12-10T12:00:00Z", strategy: .iso8601)

private let item = QueueItem(
    id: "S-14", title: "The watcher snapshots every few minutes", repository: "example/alpha", itemClass: .slice,
    version: "v1.0.0", lane: "AGENTS", tier: .tier(1), landing: "origin/master", brief: "SLICES.md#s-14",
    skill: "do-slice")

private var disabledNotes: ImprovementNoteSettings {
    var settings = ImprovementNoteSettings()
    settings.instruction = ""
    return settings
}

private let traps = "## Traps\n\n- Keep README.md's first heading.\n- `{id}` in a trap is left as written."

@Suite struct BriefWriterTests {
    @Test func preparationPreservesLiteralTrapsAndDoesNotExpandPlaceholdersTwice() throws {
        let checkout = WorktreeRecord(
            item: item.id, repository: "fixture", path: "fixture/{id}", branch: "croisquessein/S-14",
            base: "origin/master", baseCommit: "abc", createdAt: noon)
        let work = PreparedWork(
            worktree: checkout, head: "abc", owners: [], evidence: Repository.fixture("runs"))
        let writer = BriefWriter(settings: PromptSettings(), improvementNotes: disabledNotes)
        var odd = item
        odd.title = "{tier}"
        let text = writer.render("{title} / {tier}", for: odd, traps: traps, repair: nil, prepared: work)
        #expect(text.hasPrefix("{tier} / tier 1\n\n## Prepared work"))
        #expect(text.contains("- Checkout: fixture/{id}"))
        #expect(text.contains("- Source: SLICES.md#s-14 at abc"))
        #expect(text.hasSuffix("\n\n" + traps))
    }

    /// H-04: a dispatched session took a privacy prompt for a dead drive and pushed a problem entry
    /// to the user's own configuration repository. The prepared brief keeps its writes in the checkout.
    @Test func thePreparedBriefKeepsWritesInTheCheckoutAndBlockersInTheOutcome() throws {
        let checkout = WorktreeRecord(
            item: item.id, repository: "fixture", path: "fixture/S-14", branch: "croisquessein/S-14",
            base: "origin/master", baseCommit: "abc", createdAt: noon)
        let work = PreparedWork(worktree: checkout, head: "abc", owners: [], evidence: Repository.fixture("runs"))
        let lines = work.instructions(for: item).split(separator: "\n").map(String.init)
        let writes = try #require(lines.first { $0.hasPrefix("- Writes: ") })
        #expect(writes.hasPrefix("- Writes: commit only in this checkout; outside it, write only evidence and build output."))
        #expect(writes.contains("Never edit, commit or push another repository"))
        #expect(writes.contains("~/.claude/PROBLEMS.md"))
        #expect(writes.contains("in your final message and outcome instead."))
        #expect(lines.firstIndex { $0.hasPrefix("- Bounds: ") }.map { $0 + 1 } == lines.firstIndex(of: writes))
    }

    @Test func runFolderNeverWritesThroughAnItemSymlinkOrReplacesPriorEvidence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let run = RunFolder(url: root.appendingPathComponent("run"))
        let first = try run.writeBrief("original", item: item.id, number: 1)
        let next = try run.writeBrief("different", item: item.id, number: 1)
        #expect(try Data(contentsOf: first) == Data("original".utf8))
        #expect(try Data(contentsOf: next) == Data("different".utf8))
        try FileManager.default.createSymbolicLink(at: run.url.appendingPathComponent("S-15"), withDestinationURL: root)
        #expect(throws: BriefRefusal.unsafePath("S-15")) { try run.newEvidenceFolder(item: "S-15") }
        #expect(throws: BriefRefusal.unsafePath("../S-14")) { try run.writeBrief("bad", item: "../S-14", number: 1) }
    }

    @Test func theBriefIsTheClassTemplateFilledWithTheItem() throws {
        let writer = BriefWriter(settings: PromptSettings(templates: [
            .slice: "Run /{skill} {id}: {title} ({tier}, {class}, {version}, {lane}) in {repository}; "
                + "brief {brief}, landing {landing}. {unknown} stays.",
        ]), improvementNotes: disabledNotes)
        #expect(try writer.brief(for: item, traps: "") == "Run /do-slice S-14: The watcher snapshots every few minutes "
            + "(tier 1, slice, v1.0.0, AGENTS) in example/alpha; brief SLICES.md#s-14, landing origin/master. "
            + "{unknown} stays.")
    }

    @Test func aFieldThatLooksLikeAPlaceholderIsNeverFilledAgainAndAMissingOneIsEmpty() throws {
        var odd = item
        odd.title = "Mentions {id}"
        odd.brief = nil
        odd.tier = .untiered
        let writer = BriefWriter(
            settings: PromptSettings(templates: [.slice: "{title} | {brief} | {tier} | {"]),
            improvementNotes: disabledNotes)
        #expect(try writer.brief(for: odd, traps: "") == "Mentions {id} |  | untiered | {")
    }

    @Test func theBriefCarriesThePreviousTrapsVerbatimAfterTheTemplate() throws {
        let writer = BriefWriter(
            settings: PromptSettings(templates: [.slice: "Run /do-slice {id}."]), improvementNotes: disabledNotes)
        #expect(try writer.brief(for: item, traps: traps) == "Run /do-slice S-14.\n\n" + traps)
        let ending = BriefWriter(
            settings: PromptSettings(templates: [.slice: "Run /do-slice {id}.\n"]), improvementNotes: disabledNotes)
        #expect(try ending.brief(for: item, traps: traps) == "Run /do-slice S-14.\n\n" + traps)
    }

    @Test func theBriefEndsWithTheHeldInstructionAndAnEmptySettingAddsNothing() throws {
        let prompts = PromptSettings(templates: [.slice: "Run /do-slice {id}."])
        let held = BriefWriter(settings: prompts, held: HeldSettings(), improvementNotes: disabledNotes)
        #expect(try held.brief(for: item, traps: "") == "Run /do-slice S-14.\n\n" + HeldSettings.defaultInstruction)
        #expect(try held.brief(for: item, traps: traps)
            == "Run /do-slice S-14.\n\n" + traps + "\n\n" + HeldSettings.defaultInstruction)
        let custom = BriefWriter(
            settings: prompts, held: HeldSettings(instruction: "  End with outcome held.\n"),
            improvementNotes: disabledNotes)
        #expect(try custom.brief(for: item, traps: "") == "Run /do-slice S-14.\n\nEnd with outcome held.")
        for empty in ["", " \n "] {
            let none = BriefWriter(
                settings: prompts, held: HeldSettings(instruction: empty), improvementNotes: disabledNotes)
            #expect(try none.brief(for: item, traps: "") == "Run /do-slice S-14.")
            #expect(try none.brief(for: item, traps: traps) == "Run /do-slice S-14.\n\n" + traps)
        }
    }

    @Test func theImprovementInstructionEndsTheBriefAfterTrapsAndHeldAndBlankAddsNothing() throws {
        let prompts = PromptSettings(templates: [.slice: "Run {id}."])
        let held = HeldSettings(instruction: "Held instruction.")
        let writer = BriefWriter(settings: prompts, held: held)
        let base = "Run S-14.\n\n" + traps + "\n\nHeld instruction."
        let instruction = ImprovementNoteSettings().briefInstruction
        #expect(try writer.brief(for: item, traps: traps) == base + "\n\n" + instruction)
        #expect(instruction.split(whereSeparator: \.isWhitespace).count <= 120)
        #expect(instruction.contains("at most 2 notes"))
        for category in ImprovementCategory.allCases { #expect(instruction.contains(category.rawValue)) }

        var custom = ImprovementNoteSettings()
        custom.heading = "Feedback"
        custom.evidence = "Proof"
        custom.limit = 5
        let configured = BriefWriter(settings: prompts, held: held, improvementNotes: custom)
        let brief = try configured.brief(for: item, traps: traps)
        #expect(brief.contains("`## Feedback`") && brief.contains("`Proof:`") && brief.contains("at most 5 notes"))

        for empty in ["", " \n "] {
            custom.instruction = empty
            let silent = BriefWriter(settings: prompts, held: held, improvementNotes: custom)
            #expect(try silent.brief(for: item, traps: traps) == base)
        }
    }

    /// B-16: without this section a session ends with its own close-out block, which matches no
    /// outcome pattern, and a landed or queued item is parked as an unknown outcome.
    @Test func theBriefEndsWithTheOutcomeLineTheSessionMustWriteLast() throws {
        let prompts = PromptSettings(templates: [.slice: "Run {id}."])
        let held = HeldSettings(instruction: "Held instruction.")
        let notes = ImprovementNoteSettings()
        let writer = BriefWriter(settings: prompts, held: held, improvementNotes: notes, outcomes: OutcomeSettings())
        let brief = try writer.brief(for: item, traps: traps)
        let section = OutcomeSettings().briefInstruction()
        #expect(brief == "Run S-14.\n\n" + traps + "\n\nHeld instruction.\n\n" + notes.briefInstruction + "\n\n" + section)
        for outcome in Outcome.allCases { #expect(section.contains("- " + OutcomeSettings.defaultPatterns(outcome) + " — ")) }
        #expect(section.contains("no bold, backticks or other formatting"))
        // Implementing: ready-for-verification stays the whole message; otherwise the line is owed.
        let checkout = WorktreeRecord(
            item: item.id, repository: "fixture", path: "checkout", branch: "croisquessein/S-14",
            base: "origin/master", baseCommit: "abc", createdAt: noon)
        let work = PreparedWork(worktree: checkout, head: "abc", owners: [], evidence: Repository.fixture("runs"))
        let staged = writer.render("Run {id}.", for: item, traps: "", repair: nil, prepared: work, implementing: true)
        #expect(staged.hasSuffix(BriefWriter.implement + "\n\n" + OutcomeSettings().briefInstruction(implementing: true)))
        // No outcome settings adds nothing, as before.
        let without = BriefWriter(settings: prompts, held: held, improvementNotes: notes)
        #expect(try without.brief(for: item, traps: traps).hasSuffix(notes.briefInstruction))
    }

    @Test func theRepairFollowsTheTemplateAndTrapsAndCarriesTheQueueEvidence() throws {
        let writer = BriefWriter(
            settings: PromptSettings(templates: [.slice: "Run {id}."]), improvementNotes: disabledNotes)
        let repair = RepairItem(
            id: "repair-S-14-1", item: item.id, branch: "croisquessein/S-14", blocker: "gate rejected the branch",
            log: "/logs/red.log", failingTests: ["Suite/first", "Suite/second"], createdAt: noon)
        let base = "Run S-14.\n\n" + traps
        #expect(try writer.brief(for: item, traps: traps) == base)
        let brief = try writer.brief(for: item, traps: traps, repair: repair)
        #expect(brief.hasPrefix(base + "\n\n## Repair\n\n"))
        #expect(brief.contains("- Branch: croisquessein/S-14"))
        #expect(brief.contains("- Blocker: gate rejected the branch"))
        #expect(brief.contains("- Failing tests: Suite/first, Suite/second"))
        #expect(brief.contains("- Log: /logs/red.log"))
        #expect(brief.hasSuffix("For a merge queue, enqueue it again and report outcome queued."))
    }

    @Test func aRepairWithoutFailingTestsStillExplainsItsBlockerAndUnpublishedLog() throws {
        let writer = BriefWriter(
            settings: PromptSettings(templates: [.slice: "Run {id}."]), improvementNotes: disabledNotes)
        let repair = RepairItem(
            id: "repair-S-14-1", item: item.id, branch: "croisquessein/S-14", blocker: "merge conflict",
            log: "", createdAt: noon)
        let brief = try writer.brief(for: item, traps: "", repair: repair)
        #expect(brief.contains("- Blocker: merge conflict"))
        #expect(brief.contains("- Log: not published by the queue"))
        #expect(!brief.contains("Failing tests:"))
    }

    @Test func aClassWithNoTemplateIsRefusedWithThatReason() {
        let writer = BriefWriter(settings: PromptSettings(templates: [.slice: "Run /do-slice {id}.", .chore: "  \n"]))
        var chore = item
        chore.itemClass = .chore
        #expect(throws: BriefRefusal.noTemplate(.chore)) { try writer.brief(for: chore, traps: traps) }
        #expect(BriefRefusal.noTemplate(.chore).description == "no prompt template for class chore")
        var feature = item
        feature.itemClass = .feature
        #expect(throws: BriefRefusal.noTemplate(.feature)) { try writer.brief(for: feature, traps: "") }
    }

    @Test func promptsAreStoredByClassNameAndAnEmptyTemplateIsNone() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-brief-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        #expect(try await store.promptSettings() == PromptSettings())
        var settings = PromptSettings()
        settings[.slice] = "Run /do-slice {id}."
        settings[.urgentDefect] = "Run /fix-issue {id}."
        settings[.chore] = ""
        #expect(settings.templates.count == 2)
        try await store.setPromptSettings(settings)
        #expect(try await store.promptSettings() == settings)
        #expect(try await store.setting(PromptSettings.settingKey)
            == #"{"slice":"Run /do-slice {id}.","urgentDefect":"Run /fix-issue {id}."}"#)
        // An unknown class name is ignored, the others kept.
        try await store.setSetting(#"{"slice":"S","someday":"X"}"#, for: PromptSettings.settingKey)
        #expect(try await store.promptSettings() == PromptSettings(templates: [.slice: "S"]))
        #expect(QueueItem.ItemClass.allCases.map(\.settingName) == [
            "decisionOwed", "urgentDefect", "slice", "feature", "standardsViolation", "chore", "coverageGap", "refactor",
        ])
    }

    @Test func thePreviousTrapsAreTheNewestReceiptsInTheSameRepository() async throws {
        let repo = try await TempRepo.make()
        let other = try await TempRepo.make()
        let clock = ManualClock(now: noon)
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        #expect(try await store.previousTraps(repository: repo.clone.path) == "")
        let manager = WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock)
        let first = try await manager.worktree(for: "S-13", in: repo.clone)
        let second = try await manager.worktree(for: "S-12", in: repo.clone)
        let elsewhere = try await WorktreeManager(git: other.git, store: store, root: other.worktreeRoot, clock: clock)
            .worktree(for: "S-11", in: other.clone)
        try await store.recordSession(SessionRecord(
            item: "S-13", account: .codex, startedAt: noon, endedAt: noon + 30, exit: .completed,
            receipt: "Done.\n\n" + traps, traps: ExitCapture.traps(in: "Done.\n\n" + traps), worktree: first.path))
        #expect(try await store.previousTraps(repository: repo.clone.path) == traps)
        // A later session with no receipt (a crash) leaves the last receipt's traps standing.
        try await store.recordSession(SessionRecord(
            item: "S-12", account: .claudeCode, startedAt: noon + 60, endedAt: noon + 90,
            exit: .crashed(reason: "ended by signal 9"), worktree: second.path))
        #expect(try await store.previousTraps(repository: repo.clone.path) == traps)
        // Another repository's receipt is not this one's.
        try await store.recordSession(SessionRecord(
            item: "S-11", account: .codex, startedAt: noon + 120, endedAt: noon + 150, exit: .completed,
            receipt: "## Traps\n\n- Beta only.", traps: "## Traps\n\n- Beta only.", worktree: elsewhere.path))
        #expect(try await store.previousTraps(repository: repo.clone.path) == traps)
        #expect(try await store.previousTraps(repository: other.clone.path) == "## Traps\n\n- Beta only.")
        // The newest receipt wins, even with no traps at all.
        try await store.recordSession(SessionRecord(
            item: "S-12", account: .codex, startedAt: noon + 180, endedAt: noon + 210, exit: .completed,
            receipt: "Done, nothing to warn about.", traps: "", worktree: second.path))
        #expect(try await store.previousTraps(repository: repo.clone.path) == "")
    }
}

extension BriefWriterTests {
    @Test func finisherGetsOnlyMechanicalInstructionsAndNoClassTemplate() {
        let tree = WorktreeRecord(item: item.id, repository: "fixture", path: "checkout", branch: "branch",
                                  base: "origin/master", baseCommit: "base", createdAt: noon)
        let ticket = GateTicket(id: UUID(), key: GateFixture.key, folder: Repository.fixture("runs"))
        let text = BriefWriter.finish(.init(worktree: tree, commit: "candidate", tree: "tree-A"), ticket: ticket)
        #expect(text.contains("candidate to origin refs/heads/master once"))
        #expect(text.contains(ticket.id.uuidString))
        #expect(text.contains("No edits"))
        #expect(!text.contains("do-slice"))
        #expect(!text.contains(item.title))
    }
}
