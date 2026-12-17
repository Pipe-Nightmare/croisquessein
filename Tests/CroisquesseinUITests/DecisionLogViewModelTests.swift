import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let runState = Repository.fixture("state/decisions-run.json")
private let night = "run-20261210T220000Z"
private let morning = "run-20261211T083000Z"

private func snapshot(_ url: URL = runState) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

private func model(_ filter: DecisionLogFilter = .none) throws -> DecisionLogViewModel {
    DecisionLogViewModel(decisions: try snapshot().decisions, filter: filter)
}

@Suite struct DecisionLogViewModelTests {
    // MARK: Entries

    @Test func entriesAreNewestFirstAndEachReasonIsShownVerbatim() throws {
        let state = try snapshot()
        let model = DecisionLogViewModel(decisions: state.decisions)
        #expect(model.entries.map(\.item) == ["S-36", "S-23", "S-37", "S-35", "S-35", "S-33", "S-31"])
        #expect(model.entries.map(\.at) == model.entries.map(\.at).sorted(by: >))
        // Every reason exactly as logged, nothing rewritten.
        let logged = state.decisions.decisions.reversed().map(\.reason)
        #expect(model.entries.map(\.reason) == Array(logged))
        #expect(model.entries.first?.reason == "tier 2, no account may take it; Claude Code passed over: reserve: five-hour "
            + "window at 91% is above the 85% reserve; Codex passed over: cooling until 2026-12-11T11:00:00Z; held until "
            + "2026-12-11T11:00:00Z for codex")
        #expect(model.total == 7)
        #expect(model.emptyState == nil)
        // Of two logged at the same second, the later written comes first.
        let same = DecisionsState(decisions: [
            LoggedDecision(at: date("2026-12-11T09:00:00Z"), run: morning, item: "S-14", repository: "r", account: .codex,
                           reason: "first"),
            LoggedDecision(at: date("2026-12-11T09:00:00Z"), run: morning, item: "S-15", repository: "r", account: .codex,
                           reason: "second"),
        ])
        #expect(DecisionLogViewModel(decisions: same).entries.map(\.reason) == ["second", "first"])
    }

    @Test func anEntryShowsItsTimeKindAndAccount() throws {
        let en = try localisation("en")
        let entries = try model().entries
        let wait = try #require(entries.first)
        #expect(wait.timeText == "2026-12-11 09:40:00Z")
        #expect(wait.kindText(bundle: en) == "Waiting")
        #expect(wait.accountText(bundle: en) == "No account")
        #expect(wait.hue == nil)
        let codex = try #require(entries.first { $0.item == "S-37" })
        #expect(codex.kindText(bundle: en) == "Dispatched")
        #expect(codex.accountText(bundle: en) == "Codex")
        #expect(codex.hue == Palette.accountCodex)
        #expect(entries.first { $0.item == "S-33" }?.hue == Palette.accountClaudeCode)
        #expect(entries.first { $0.kind == .tierChange }?.kindText(bundle: en) == "Tier changed")
        #expect(entries.first { $0.kind == .park }?.kindText(bundle: en) == "Parked")
    }

    // MARK: Filters

    @Test func filteringByRunByItemAndByAccountEachKeepsExactlyTheMatchingEntriesAndFiltersCombine() throws {
        let all = try model()
        #expect(all.runs == [morning, night])
        #expect(all.items == ["S-36", "S-23", "S-37", "S-35", "S-33", "S-31"])
        #expect(all.accounts == [.claudeCode, .codex])
        let byRun = try model(DecisionLogFilter(run: night))
        #expect(byRun.entries.map(\.item) == ["S-33", "S-31"])
        #expect(byRun.entries.allSatisfy { $0.run == night })
        let byItem = try model(DecisionLogFilter(item: "S-35"))
        #expect(byItem.entries.map(\.kind) == [.dispatch, .tierChange])
        let byAccount = try model(DecisionLogFilter(account: .codex))
        #expect(byAccount.entries.map(\.item) == ["S-37", "S-31"])
        #expect(byAccount.entries.allSatisfy { $0.account == .codex })
        // Combined, an entry must match every filter set.
        let combined = try model(DecisionLogFilter(run: morning, account: .claudeCode))
        #expect(combined.entries.map(\.item) == ["S-35"])
        #expect(try model(DecisionLogFilter(run: night, item: "S-31", account: .codex)).entries.map(\.item) == ["S-31"])
        // The choices are the whole log's, whatever is filtered.
        #expect(combined.runs == all.runs && combined.items == all.items && combined.accounts == all.accounts)
        #expect(combined.total == 7)
        #expect(DecisionLogFilter.none.isEmpty && !DecisionLogFilter(item: "S-35").isEmpty)
    }

    // MARK: Navigation

    @MainActor @Test func choosingAnEntrySetsTheNavigationModelToTheBoardWithThatItemSelected() throws {
        let navigation = Navigation(view: "decisions")
        let entry = try #require(try model().entries.first { $0.item == "S-37" })
        DecisionLogViewModel.choose(entry, in: navigation)
        // S-130: the board's items live in Projects, so the jump lands there.
        #expect(navigation.view == Navigation.projects)
        #expect(navigation.view == "projects")
        #expect(navigation.item == "S-37")
        #expect(ViewCatalog.entry(named: Navigation.projects) != nil, "the jump lands on a catalog view")
        navigation.show("sessions")
        #expect(navigation.view == "sessions" && navigation.item == nil)
    }

    // MARK: Empty states

    @Test func anEmptyLogAndAFilterMatchingNothingEachGiveTheirOwnEmptyState() throws {
        let empty = DecisionLogViewModel(decisions: DecisionsState())
        #expect(empty.entries.isEmpty && empty.total == 0)
        #expect(empty.emptyState == .noDecisions)
        let none = try model(DecisionLogFilter(run: night, item: "S-37"))
        #expect(none.entries.isEmpty && none.total == 7)
        #expect(none.emptyState == .noMatch)
        #expect(DecisionLogEmptyState.noDecisions.titleKey != DecisionLogEmptyState.noMatch.titleKey)
        let en = try localisation("en")
        #expect(DecisionLogStrings.string(DecisionLogEmptyState.noDecisions.titleKey, bundle: en) == "No decisions yet")
        #expect(DecisionLogStrings.string(DecisionLogEmptyState.noMatch.titleKey, bundle: en)
            == "No decision matches these filters")
        // A state file without a decision log reads none.
        #expect(try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1}"#.utf8)).decisions == DecisionsState())
    }

    // MARK: State

    @Test func theLogComesFromTheDecisionsAsLoggedAndRoundTripsThroughAStateFile() throws {
        let decision = Decision(
            at: date("2026-12-11T09:02:00Z"), run: morning, item: "S-37", repository: "example/alpha",
            account: .codex, reason: "chosen by hand")
        let state = DecisionsState([decision])
        #expect(state.decisions == [LoggedDecision(
            at: decision.at, run: morning, item: "S-37", repository: "example/alpha", account: .codex,
            reason: "chosen by hand")])
        let encoded = try JSONEncoder().encode(CroisquesseinSnapshot(decisions: state))
        #expect(String(decoding: encoded, as: UTF8.self).contains(#""at":"2026-12-11T09:02:00Z""#))
        #expect(try CroisquesseinSnapshot.decode(from: encoded).decisions == state)
        let bad = #"{"version": 1, "decisions": {"decisions": [{"at": "soon", "run": "r", "item": "S-1", "#
            + #""repository": "r", "reason": "x"}]}}"#
        do {
            _ = try CroisquesseinSnapshot.decode(from: Data(bad.utf8))
            Issue.record("a bad time decoded")
        } catch {
            #expect(error.field == "decisions.decisions[0].at")
        }
    }

    // MARK: Strings

    @Test func everyDecisionLogStringHasAllFiveLocales() throws {
        let catalog = Repository.url("Sources/CroisquesseinUI/Resources/DecisionLog.xcstrings")
        #expect(try missingValues(in: catalog).isEmpty)
        let keys = [
            "decisions.title", "decisions.filter.run", "decisions.filter.item", "decisions.filter.account",
            "decisions.filter.all", "decisions.filter.clear", "decisions.empty", "decisions.empty.detail",
            "decisions.noMatch", "decisions.noMatch.detail", "decisions.account.none", "decisions.action.show",
        ]
        let kinds: [Decision.Kind] = [.dispatch, .wait, .tierChange, .park, .unpark, .outcome, .resume, .stop]
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            for key in keys {
                let value = DecisionLogStrings.string(key, bundle: bundle)
                #expect(value != key && !value.isEmpty, "\(locale): \(key)")
            }
            let words = kinds.map { DecisionLogStrings.string(DecisionEntryModel.kindKey($0), bundle: bundle) }
            #expect(Set(words).count == words.count, "\(locale): \(words)")
            let filtered = DecisionLogStrings.filteredCount(3, of: 12, bundle: bundle, locale: Locale(identifier: locale))
            #expect(filtered.contains("3") && filtered.contains("12"), "\(locale): \(filtered)")
        }
    }

    @Test(arguments: [
        ("en", "1 decision", "7 decisions"),
        ("de", "1 Entscheidung", "7 Entscheidungen"),
        ("es", "1 decisión", "7 decisiones"),
        ("fr", "1 décision", "7 décisions"),
        ("ja", "1件の判断", "7件の判断"),
    ])
    func countsTakeEachLocalesPlurals(locale: String, one: String, seven: String) throws {
        let bundle = try localisation(locale)
        #expect(DecisionLogStrings.count(1, bundle: bundle, locale: Locale(identifier: locale)) == one)
        #expect(DecisionLogStrings.count(7, bundle: bundle, locale: Locale(identifier: locale)) == seven)
    }

    // MARK: Capture

    @MainActor @Test func theDecisionLogIsInTheCatalogAndTheSidebar() throws {
        #expect(ViewCatalog.names.contains("decisions"))
        #expect(ViewCatalog.mainViews.map(\.name).contains("decisions"))
    }

    @MainActor @Test func theCapturePairDrawsBothAppearancesAndTheAccountFilterChangesThePicture() throws {
        let state = try snapshot()
        let size = CGSize(width: 1280, height: 800)
        let dark = try #require(Capture.render(view: "decisions", snapshot: state, appearance: .dark, size: size))
        let light = try #require(Capture.render(view: "decisions", snapshot: state, appearance: .light, size: size))
        #expect(dark != light)
        let codex = try #require(Capture.render(
            view: "decisions", snapshot: state, appearance: .dark, size: size,
            filter: DecisionLogFilter(account: .codex)))
        #expect(codex != dark)
        let empty = try #require(Capture.render(
            view: "decisions", snapshot: CroisquesseinSnapshot(), appearance: .dark, size: size))
        #expect(empty != dark)
    }

    @MainActor @Test func captureFilterIsParsedAndABadOneIsRefused() throws {
        #expect(Request.parseFilter("account=codex") == DecisionLogFilter(account: .codex))
        #expect(Request.parseFilter("run=\(night), item=S-31") == DecisionLogFilter(run: night, item: "S-31"))
        for bad in ["account=gemini", "colour=red", "account", "item=", "item=S-1,item=S-2"] {
            #expect(Request.parseFilter(bad) == nil, "\(bad)")
        }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-decisions-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let refused = Capture.run(arguments: [
            "--view", "decisions", "--state", runState.path, "--appearance", "dark", "--out", out.path,
            "--filter", "account=gemini",
        ])
        #expect(refused.status == Capture.Status.usage)
        #expect(refused.error.contains("--filter must be"))
        let written = Capture.run(arguments: [
            "--view", "decisions", "--state", runState.path, "--appearance", "light", "--out", out.path,
            "--filter", "account=codex",
        ])
        #expect(written.status == Capture.Status.success, "\(written.error)")
        #expect(written.written?.lastPathComponent == "decisions-light.png")
    }
}
