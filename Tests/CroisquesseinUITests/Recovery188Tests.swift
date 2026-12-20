@testable import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

/// S-188: Overview, Accounts and a review agree on who can take the selected item, and keep account
/// capacity apart from whether that item can start. recovery-188.json is polish-171.json with Codex's
/// setup check failed beside Claude Code's pause; the selected row is alpha's B-26, an urgent defect
/// with no urgent defect prompt set, so it cannot start whichever account has room.
private let selected = "alpha/B-26"

private func blocked() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/recovery-188.json")))
}

/// The same state after Codex's check passes again and the window refreshes.
private func restored(_ state: CroisquesseinSnapshot) throws -> CroisquesseinSnapshot {
    var state = state
    let index = try #require(state.config.tools.firstIndex { $0.provider == .codex })
    state.config.tools[index].status = .configured
    state.config.tools[index].reason = nil
    return state
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func review(_ state: CroisquesseinSnapshot, bundle: Bundle) throws -> DispatchReviewModel {
    let model = try #require(DispatchReviewModel.capture(state, key: selected))
    return DispatchReviewModel(preview: model.preview, projects: model.projects, takers: model.takers, now: model.now,
                               bundle: bundle, locale: Locale(identifier: "en"))
}

@Suite struct Recovery188Tests {
    @Test func aPauseAndAFailedCheckShowNoneAvailableAndOpenThatCheck() throws {
        let state = try blocked()
        let overview = OverviewModel(snapshot: state, status: nil)
        #expect(overview.available == 0 && overview.accounts == 2 && overview.unread == 0)
        #expect(overview.takers.capacity == .none)
        // The count of none opens Codex's setup check itself, the route the item's own blocker takes.
        #expect(overview.accountsLink == .route(view: Navigation.configuration, item: "codex"))
        let codex = try #require(AccountsViewModel(snapshot: state).card(.codex))
        #expect(codex.availability.lead == .unconfigured && codex.availability.remedy == .runSetup)
        #expect(StartCheck.Blocker.account(.codex, codex.availability).route == .configuration("codex"))
        guard case .blocked(let blockers) = overview.capacity else {
            Issue.record("expected every account to refuse, got \(overview.capacity)")
            return
        }
        #expect(blockers == overview.takers.blockers)
    }

    @MainActor @Test func followingTheCountOfNoneReachesTheCheckAndReturns() throws {
        let overview = OverviewModel(snapshot: try blocked(), status: nil)
        let navigation = Navigation(view: Navigation.overview)
        OverviewModel.open(overview.accountsLink, in: navigation)
        #expect(navigation.view == Navigation.configuration && navigation.item == "codex")
        #expect(navigation.returnFromRoute() != nil)
        #expect(navigation.view == Navigation.overview)
    }

    @Test func theReviewNamesEachAccountAsItsCardDoesWhenNoneCanTakeWork() throws {
        let state = try blocked()
        let english = try localisation("en")
        let model = try review(state, bundle: english)
        let cards = AccountsViewModel(snapshot: state).cards
        #expect(model.capacity == "No account can take new work")
        #expect(model.itemHeld == nil && !model.canStart)
        for line in model.accounts {
            let card = try #require(cards.first { $0.provider == line.provider })
            #expect(line.excluded && !line.chosen, "\(line.provider)")
            #expect(line.detail == AccountAvailabilityStrings.headline(card.availability, bundle: english))
            #expect(line.detail != WorkspaceStrings.text("workspace.review.account.available", bundle: english))
        }
        // After the row's own missing prompt, each account's reason with its card's remedy and route.
        let accounts = model.reasonLines.compactMap { line -> StartCheck.Blocker? in
            if case .account? = line.blocker { return line.blocker } else { return nil }
        }
        #expect(accounts.map(\.route) == [
            SettingRoute(view: OverviewModel.accountsView, item: "account.claude-code"), .configuration("codex"),
        ])
        #expect(model.reasonLines.first?.blocker == .setup(.noPrompt(.urgentDefect)))
        let codex = try #require(cards.first { $0.provider == .codex })
        let remedy = AccountAvailabilityStrings.remedy(codex.availability, now: state.now, bundle: english)
        #expect(remedy != nil && model.reasonLines.contains { $0.remedy == remedy })
    }

    @Test func restoringOneCheckShowsOneAvailableWithoutPromisingTheBlockedItem() throws {
        let state = try restored(try blocked())
        let overview = OverviewModel(snapshot: state, status: nil)
        #expect(overview.available == 1 && overview.takers.capacity == .some(1))
        #expect(overview.accountsLink == .accounts)
        // Room on Codex is account capacity: B-26 still lacks its prompt, and no count claims it.
        let item = try #require(state.queue.items.first { $0.id == selected })
        #expect(StartCheck(snapshot: state, item: item).blockers == [.setup(.noPrompt(.urgentDefect))])
        guard case .verified(let startable, let account) = overview.capacity else {
            Issue.record("expected a verified capacity, got \(overview.capacity)")
            return
        }
        let eligible = state.queue.items.filter { StartBlocker.setup(for: $0, in: state.config.setup)?.isEmpty == true }
        #expect(account == .codex && startable < overview.ready && !eligible.contains { $0.id == selected })
        let english = try localisation("en")
        let model = try review(state, bundle: english)
        #expect(model.capacity == "1 account can take new work")
        #expect(model.itemHeld == "An account has room, but this item cannot start yet")
        #expect(!model.canStart && model.readiness == WorkspaceStrings.text("workspace.review.notReady", bundle: english))
        #expect(!model.reasonLines.contains { if case .account? = $0.blocker { true } else { false } })
        let codex = try #require(model.accounts.first { $0.provider == .codex })
        #expect(codex.chosen && codex.detail == PolishProjectsStrings.text("projects.review.account.conditional", bundle: english))
        let claude = try #require(model.accounts.first { $0.provider == .claudeCode })
        let card = try #require(AccountsViewModel(snapshot: state).card(.claudeCode))
        #expect(claude.excluded && claude.detail == AccountAvailabilityStrings.headline(card.availability, bundle: english))
        // The restored state is polish-171.json itself, so its captures show the same agreement.
        let fixture = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-171.json")))
        #expect(AccountTakers(snapshot: fixture) == overview.takers)
    }

    @Test func aClosedLedgerOffersRecoveryAndNamesNoReset() throws {
        var state = try blocked()
        state.accounts.accounts = state.accounts.accounts.map { var account = $0; account.paused = false; return account }
        state = try restored(state)
        state.ledger.accounts = []
        state.ledger.bestAccount = nil
        state.ledger.unavailable = "the usage ledger could not be opened"
        let overview = OverviewModel(snapshot: state, status: nil)
        #expect(overview.available == 0 && overview.takers.capacity == .unknown && overview.capacity == .unknown)
        #expect(overview.accountsLink == .route(view: OverviewModel.accountsView, item: "account.claude-code"))
        let english = try localisation("en")
        let model = try review(state, bundle: english)
        #expect(model.capacity == "Not known whether any account can take new work")
        let recovery = try #require(model.recoveryLine)
        #expect(recovery.text == "Claude Code has no usage reading")
        #expect(recovery.remedy == AccountAvailabilityStrings.remedy(
            try #require(overview.takers.recovery).availability, now: state.now, bundle: english))
        #expect(recovery.route == SettingRoute(view: OverviewModel.accountsView, item: "account.claude-code"))
        for card in AccountsViewModel(snapshot: state).cards {
            #expect(card.nextReset == nil && card.availability.verdict == .unknown, "\(card.provider)")
        }
        // Nothing in the review names a time: no reset is known.
        let words = [model.capacity, recovery.text, recovery.remedy].compactMap { $0 } + model.accounts.map(\.detail)
        #expect(!words.contains { $0.contains(":") && $0.rangeOfCharacter(from: .decimalDigits) != nil }, "\(words)")
    }

    @Test func aFailedReadWithNoFiguresOffersReadingUsageAndNamesNoReset() throws {
        var state = try restored(try blocked())
        let index = try #require(state.ledger.accounts.firstIndex { $0.provider == .codex })
        let now = try #require(state.now)
        state.ledger.accounts[index] = AccountUsage(
            provider: .codex, failure: UsageFailure(at: now, reason: "status file unreadable"))
        let takers = AccountTakers(snapshot: state)
        let codex = try #require(takers.account(.codex))
        #expect(codex.availability.verdict == .availableUsageUnknown && codex.availability.remedy == .readUsage)
        #expect(takers.recovery?.provider == .codex)
        #expect(try #require(AccountsViewModel(snapshot: state).card(.codex)).nextReset == nil)
        let english = try localisation("en")
        let line = try #require(try review(state, bundle: english).recoveryLine)
        #expect(line.text == "Codex has no usage reading")
        #expect(line.remedy == AccountAvailabilityStrings.text("accounts.remedy.readUsage", bundle: english))
    }

    @Test func aTranscriptEditAloneCannotInvalidateReadiness() throws {
        let source = Repository.fixture("source")
        let watcher = SourceWatcher(events: FakeFileEvents(), source: ConfigSource(folder: source),
                                    home: FileManager.default.temporaryDirectory)
        for relative in ["projects/-Users-example-alpha/1f0c.jsonl", "history.jsonl", "sessions/42.json"] {
            #expect(!watcher.isRelevant(source.appendingPathComponent(relative).path), "\(relative)")
        }
        // A rules edit still renders, so only a change that matters can move a setup check.
        #expect(watcher.isRelevant(source.appendingPathComponent("CLAUDE.md").path))
        let state = try restored(try blocked())
        #expect(AccountTakers(snapshot: state) == OverviewModel(snapshot: state, status: nil).takers)
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func theReviewSaysZeroOneAndManyInEveryLocale(locale: String) throws {
        let bundle = try localisation(locale)
        let format = RecoveryStrings.text("recovery.review.capacity", bundle: bundle)
        let counts = [0, 1, 2].map { String(format: format, locale: Locale(identifier: locale), $0) }
        #expect(Set(counts).count == 3, "\(locale): \(counts)")
        #expect(!counts[0].contains("0") && counts[1].contains("1") && counts[2].contains("2"), "\(locale): \(counts)")
        for key in RecoveryStrings.reviewKeys {
            #expect(RecoveryStrings.text(key, bundle: bundle) != key, "\(locale): \(key)")
        }
        #expect(String(format: RecoveryStrings.text("recovery.review.usage", bundle: bundle), "Codex").contains("Codex"))
    }

    @Test func theCatalogHasEveryLocaleAndCountForm() throws {
        let catalog = Repository.url("Sources/CroisquesseinUI/Resources/Recovery.xcstrings")
        #expect(try missingValues(in: catalog).isEmpty)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        for key in RecoveryStrings.reviewKeys { #expect(strings[key] != nil, "\(key)") }
    }
}
