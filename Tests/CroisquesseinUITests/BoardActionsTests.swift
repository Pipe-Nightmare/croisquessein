import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let fixtureBin = Repository.fixture("bin").standardizedFileURL

private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// S-37: a board card's Dispatch, Change tier and Park reach the dispatcher by the item's id, the
/// cost order is set in Settings, and the menu names the best account now.
@Suite struct BoardActionsTests {
    @Test func theCardMenuReachesTheDispatcherByItemId() async throws {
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
        let home = repo.folder.appendingPathComponent("home", isDirectory: true)
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: quoted(fixtureBin.appendingPathComponent("queue").path) + " "
                + quoted(Repository.fixture("queues/manual-drop.json").path)),
            clock: clock, home: home)
        await source.refresh()
        let codex = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
            environment: [
                "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
                "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/codex-resume.jsonl").path,
            ],
            policy: EnvironmentPolicy(provider: .codex).allowing(["CROISQUESSEIN_FIXTURE"]))
        let clone = repo.clone
        let actions = BoardEngineActions(dispatcher: Dispatcher(
            store: store, ledger: try await Ledger(store: store, sources: [], probes: [], clock: clock),
            workSource: source,
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: [codex], checkout: { _ in clone },
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: clock.now),
            clock: clock))
        #expect(await actions.setParked("S-14", true) == "S-14: parked by hand")
        #expect(await actions.dispatch("S-14") == .refused(reasons: ["parked by hand"]))
        #expect(await actions.setParked("S-14", false) == "S-14: unparked by hand")
        #expect(await actions.setTier("S-14", to: 2) == "S-14: tier changed by hand from tier 1 to tier 2")
        #expect(await actions.dispatch("S-14") == .started(
            decision: "S-14 → Codex, tier 2, cheapest eligible in the cost order; Claude Code passed over: later in the cost order"))
        #expect(await actions.dispatch("S-99") == .refused(reasons: ["S-99 is not in the queue"]))
        #expect(await actions.setTier("S-14", to: 5) == "5 is not a tier from 1 to 3")
        #expect(DropOutcome.waiting(decision: "S-14: tier 1, no account may take it").lines
            == ["S-14: tier 1, no account may take it"])
    }

    @Test func theMenuAndSettingsStringsAreTranslatedAndKeepTheirValues() throws {
        let english = try localisation("en")
        #expect(MenuBarContent.Strings.bestAccount(.codex, bundle: english) == "Best account now: Codex")
        #expect(MenuBarContent.Strings.bestAccount(nil, bundle: english) == "Best account now: none")
        #expect(AccountOrderSection.Strings.place(2, bundle: english) == "Place 2")
        #expect(BoardActionStrings.tier(3, bundle: english) == "Tier 3")
        #expect(BoardActionStrings.string(BoardActionStrings.dispatchKey, bundle: english) == "Dispatch")
        #expect(AccountOrderSection.places == [1, 2])
        for locale in ["es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            #expect(MenuBarContent.Strings.bestAccount(.codex, bundle: bundle).contains("Codex"))
            #expect(AccountOrderSection.Strings.place(2, bundle: bundle).contains("2"))
            #expect(BoardActionStrings.tier(3, bundle: bundle).contains("3"))
            for key in AccountOrderSection.Strings.keys {
                #expect(AccountOrderSection.Strings.string(key, bundle: bundle)
                    != AccountOrderSection.Strings.string(key, bundle: english), "\(locale) \(key)")
            }
            for key in BoardActionStrings.keys {
                #expect(BoardActionStrings.string(key, bundle: bundle) != BoardActionStrings.string(key, bundle: english),
                        "\(locale) \(key)")
            }
            #expect(MenuBarContent.Strings.bestAccount(nil, bundle: bundle)
                != MenuBarContent.Strings.bestAccount(nil, bundle: english))
        }
    }
}
