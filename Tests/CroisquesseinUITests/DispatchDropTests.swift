import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let fixtureBin = Repository.fixture("bin").standardizedFileURL

private func row(_ id: String, _ itemClass: QueueItem.ItemClass = .slice) -> QueueItem {
    QueueItem(
        id: id, title: "Row \(id)", repository: "example/alpha", itemClass: itemClass, version: "v1.0.0",
        lane: "DISPATCH", landing: "origin/master", skill: "do-slice")
}

/// S-34: a board card dragged onto an account card reaches `Dispatcher.dispatch(item:account:reason:)`
/// with the item the snapshot's queue holds, and the card shows what came back.
@Suite struct DispatchDropTests {
    @Test func aDropFindsTheQueueRowByTheIdTheCardCarriedAndIgnoresOtherText() {
        let items = [row("S-14"), row("S-15")]
        #expect(ItemDrag.payload("S-15") == "S-15")
        #expect(ItemDrag.item(from: ["S-15"], in: items) == items[1])
        #expect(ItemDrag.item(from: ["hello", " S-14\n"], in: items) == items[0])
        #expect(ItemDrag.item(from: ["S-99"], in: items) == nil)
        #expect(ItemDrag.item(from: [], in: items) == nil)
    }

    @Test func theEngineActionsStartTheItemByHandOrReturnEveryReason() async throws {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let value = CanaryValue("cq-current")
        for provider in Provider.allCases {
            try await store.recordCanaryRender(value, for: provider, at: clock.now)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        try await store.setPromptSettings(PromptSettings(templates: [.slice: "Run /do-slice {id}."]))
        try await store.setPaused(true, for: .claudeCode)
        let home = repo.folder.appendingPathComponent("home", isDirectory: true)
        let codex = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
            environment: [
                "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
                "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/codex-resume.jsonl").path,
            ],
            policy: EnvironmentPolicy(provider: .codex).allowing(["CROISQUESSEIN_FIXTURE"]))
        let clone = repo.clone
        let dispatcher = Dispatcher(
            store: store, ledger: try await Ledger(store: store, sources: [], probes: [], clock: clock),
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: [codex], checkout: { _ in clone },
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: clock.now),
            clock: clock)
        let actions = DispatchEngineActions(dispatcher: dispatcher)
        #expect(await actions.drop(row("S-34"), on: .codex) == .started(decision: "S-34 → Codex, chosen by hand"))
        let refused = await actions.drop(row("S-35"), on: .claudeCode)
        #expect(refused == .refused(reasons: ["paused", "no Claude Code CLI is set up"]))
        #expect(refused.reasons == ["paused", "no Claude Code CLI is set up"])
        #expect(await actions.drop(row("S-34"), on: .codex).reasons.first?.hasPrefix("already dispatched to Codex") == true)
        #expect(DropOutcome.failed("git failed").reasons == ["git failed"])
        #expect(DropOutcome.started(decision: "x").reasons.isEmpty)
    }

    @Test func theDropStringsNameTheItemAndTheAccountInEveryLocale() throws {
        let english = try localisation("en")
        #expect(DispatchStrings.refused("S-14", on: .codex, bundle: english) == "S-14 was not started on Codex")
        #expect(DispatchStrings.hint(.claudeCode, bundle: english) == "Drop an item from the board here to start it on Claude Code")
        for locale in ["es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let refused = DispatchStrings.refused("S-14", on: .codex, bundle: bundle)
            #expect(refused.contains("S-14") && refused.contains("Codex"), "\(locale): \(refused)")
            #expect(DispatchStrings.hint(.codex, bundle: bundle).contains("Codex"))
            for key in DispatchStrings.keys {
                #expect(DispatchStrings.string(key, bundle: bundle) != DispatchStrings.string(key, bundle: english))
            }
        }
    }

    @Test func thePromptsSectionHasAFieldPerClassAWorkerTakesLabelledAsTheBoardNamesIt() throws {
        typealias Strings = PromptSettingsSection.Strings
        #expect(PromptSettingsSection.classes == [
            .urgentDefect, .slice, .feature, .standardsViolation, .chore, .coverageGap, .refactor,
        ])
        let english = try localisation("en")
        let labels = try #require(BoardStrings.resources.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init))
        #expect(Strings.label(.slice, bundle: labels) == "Slice")
        #expect(Strings.string(Strings.titleKey, bundle: english) == "Prompts")
        let footer = Strings.footer(bundle: english)
        #expect(footer.contains("{id} {title} {repository}"), "\(footer)")
        for locale in ["es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            #expect(Strings.footer(bundle: bundle).contains("{id}"))
            for key in Strings.keys {
                #expect(Strings.string(key, bundle: bundle) != key && Strings.string(key, bundle: bundle)
                    != Strings.string(key, bundle: english), "\(locale) \(key)")
            }
        }
    }
}
