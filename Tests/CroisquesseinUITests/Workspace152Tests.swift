import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-152.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let utc = TimeZone(identifier: "UTC")!
private let en = Locale(identifier: "en")

/// The Accounts model of `snapshot`, with its sessions counted as the view counts them.
private func accounts(_ snapshot: CroisquesseinSnapshot) -> AccountsViewModel {
    AccountsViewModel(snapshot: snapshot, sessions: snapshot.sessions.running.map {
        AccountSession(provider: $0.provider, isRunning: true)
    })
}

private func card(_ provider: Provider, in snapshot: CroisquesseinSnapshot) throws -> AccountCardModel {
    try #require(accounts(snapshot).card(provider))
}

/// One account's usage as its adapter wrote it, with `label` spliced in as raw JSON.
private func usage(label: String?) throws -> AccountUsage {
    let field = label.map { #","label":\#($0)"# } ?? ""
    let json = #"{"provider":"codex","readAt":"2026-12-17T09:20:00Z"\#(field)}"#
    return try JSONDecoder().decode(AccountUsage.self, from: Data(json.utf8))
}

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]

    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// S-152: two equal cards say why each provider can or cannot take the next item, and Projects
/// links each blocker when neither can.
@Suite struct Workspace152Tests {
    // MARK: Readings

    @Test func zeroReportedMissingEstimatedAndInferredReadingsStayDistinct() throws {
        let state = try workspace()
        let model = accounts(state)
        #expect(model.cards.map(\.provider) == [.claudeCode, .codex])
        #expect(model.dropTargets.count == 2) // remote builds are never a third account

        let claude = try card(.claudeCode, in: state)
        let zero = try #require(claude.window(.fiveHour))
        #expect(zero.usedPercent == 0 && zero.hasData && zero.source == .reported) // zero is a reading
        #expect(claude.usage == .read(at: ISO8601DateFormatter().date(from: "2026-12-17T09:25:00Z")))
        #expect(!claude.explainsMissing)

        let codex = try card(.codex, in: state)
        let missing = try #require(codex.window(.fiveHour))
        #expect(missing.usedPercent == nil && !missing.hasData && missing.source == nil) // missing is not zero
        #expect(codex.window(.weekly)?.source == .estimated && codex.window(.weekly)?.usedPercent == 91)
        #expect(codex.explainsMissing)

        // Cooling reads its window 100% inferred.
        let cooled = try card(.codex, in: Workspace152.ready.state(state))
        #expect(cooled.window(.fiveHour)?.source == .inferred && cooled.window(.fiveHour)?.usedPercent == 100)

        // An unavailable ledger: every window has no data, and the card says why rather than "not zero".
        let closed = Workspace152.unavailable.state(state)
        for provider in Provider.allCases {
            let card = try card(provider, in: closed)
            #expect(card.usage == .unavailable("the store could not be read: database disk image is malformed"))
            #expect(card.windows.allSatisfy { !$0.hasData } && !card.explainsMissing)
        }

        // A failed read keeps its figures; an account with nothing read gives the adapter's note.
        let failed = Workspace152.failed.state(state)
        guard case .failed(let reason, keptFigures: true) = try card(.claudeCode, in: failed).usage else {
            Issue.record("expected a failed read with kept figures"); return
        }
        #expect(reason.contains("is not Claude Code's status JSON"))
        #expect(try card(.codex, in: failed).usage == .noReading("no session logs under ~/.codex/sessions yet"))
        let lost = AccountUsageStatus(ledger: LedgerState(), account: AccountUsage(
            provider: .codex, failure: UsageFailure(at: Date(), reason: "unreadable")))
        #expect(lost == .failed("unreadable", keptFigures: false))
    }

    @Test func usageResetAndWorkersReadInFull() throws {
        let state = try workspace()
        let english = try localisation("en")
        let claude = try card(.claudeCode, in: state)
        let codex = try card(.codex, in: state)
        #expect(claude.workersInUse == 0 && codex.workersInUse == 1)

        #expect(WorkspaceStrings.usage(claude.usage, now: state.now, bundle: english, locale: Locale(identifier: "en_GB"),
                                       timeZone: utc) == "Usage read at 9:25")
        #expect(WorkspaceStrings.usage(.read(at: nil), now: nil, bundle: english) == "Usage read; time not stated")
        #expect(WorkspaceStrings.usage(.noReading(nil), now: nil, bundle: english) == "No usage reading yet")
        #expect(WorkspaceStrings.usage(.failed("x", keptFigures: true), now: nil, bundle: english)
                == "The last read failed; the last good figures stay")
        #expect(WorkspaceStrings.usage(.failed("x", keptFigures: false), now: nil, bundle: english)
                == "Usage unavailable: the last read failed")
        #expect(WorkspaceStrings.usage(.unavailable("x"), now: nil, bundle: english)
                == "Usage unavailable: the usage ledger could not be opened")
        #expect(WorkspaceStrings.usageDetail(.noReading("no status file")) == "no status file")
        #expect(WorkspaceStrings.usageDetail(.read(at: nil)) == nil)
        #expect(WorkspaceStrings.missing(bundle: english) == "A window with no data has no reading. It is not zero.")

        // The next reset in full: when, and how long until it; without a "now", when; with none, that.
        #expect(WorkspaceStrings.nextReset(claude, now: state.now, bundle: english, locale: Locale(identifier: "en_GB"),
                                           timeZone: utc) == "Next reset 13:00, in 3 hours, 30 minutes")
        var unclocked = claude
        unclocked.nextResetRemaining = nil
        #expect(WorkspaceStrings.nextReset(unclocked, now: nil, bundle: english, locale: Locale(identifier: "en_GB"),
                                           timeZone: utc) == "Next reset Thu 13:00")
        unclocked.nextReset = nil
        #expect(WorkspaceStrings.nextReset(unclocked, now: nil, bundle: english) == "No reset known")
    }

    // MARK: Readiness

    @Test func eachCardSaysWhyItCanOrCannotTakeTheNextItem() throws {
        let state = try workspace()
        let english = try localisation("en")
        let claude = try card(.claudeCode, in: state)
        let codex = try card(.codex, in: state)
        #expect(claude.readiness.reasons == [.pacing(usedPercent: 62, pacePercent: 43.15)])
        #expect(codex.readiness.reasons == [.paused, .reserve(window: .weekly, usedPercent: 91, reservePercent: 85)])
        #expect(!claude.readiness.canTakeNext && !codex.readiness.canTakeNext)
        #expect(WorkspaceStrings.readiness(claude.readiness, bundle: english) == "Skipped for the next item")
        #expect(claude.readiness.reasons.map { WorkspaceStrings.reason($0, bundle: english, locale: en) }
                == ["Ahead of weekly pace: 62% used against 43% of the week gone"])
        // A pause stops no running work: its worker is still counted and named as carrying on.
        #expect(codex.paused && codex.workersInUse == 1)
        #expect(codex.readiness.reasons.map {
            WorkspaceStrings.reason($0, workers: codex.workersInUse, bundle: english, locale: en)
        } == ["Paused: new work waits; 1 running worker carries on", "Above the 85% reserve: weekly window at 91%"])

        // Ready, and cooling with the time left.
        let ready = Workspace152.ready.state(state)
        let free = try card(.claudeCode, in: ready)
        #expect(free.readiness.canTakeNext && free.readiness.first == nil && !free.rule.weeklyPacing)
        #expect(WorkspaceStrings.readiness(free.readiness, bundle: english) == "Can take the next item")
        let cooling = try card(.codex, in: ready)
        #expect(cooling.readiness.reasons == [.cooling(remaining: 7200)])
        #expect(WorkspaceStrings.reason(.cooling(remaining: 7200), bundle: english, locale: en)
                == "Cooling after a limit for 2 hours")
        #expect(WorkspaceStrings.reason(.cooling(remaining: nil), bundle: english) == "Cooling after a limit")
        #expect(cooling.nextReset == Workspace152.cooledUntil)
    }

    @Test func readinessFollowsTheDispatchersOrderAndNeverCountsCoolingTwice() {
        let cooling = AccountCooling(window: .fiveHour, until: Date(timeIntervalSince1970: 100), remaining: 60)
        let refusals: [WorkRefusal] = [
            .paused, .unconfigured("x"), .canaryDue, .cooling(until: Date(timeIntervalSince1970: 100)),
            .reserve(window: .fiveHour, usedPercent: 90, reservePercent: 85),
            .pacing(usedPercent: 50, pacePercent: 40), .unreadable("a"), .unreadable("b"),
        ]
        let all = AccountReadiness(paused: true, cooling: cooling, config: .due, refusals: refusals)
        // S-177: the chooser's precedence (`Ledger.accountEligibility`): unreadable, pause, setup, usage.
        #expect(all.reasons == [
            .unreadable, .paused, .unconfigured, .cooling(remaining: 60),
            .reserve(window: .fiveHour, usedPercent: 90, reservePercent: 85),
            .pacing(usedPercent: 50, pacePercent: 40),
        ])
        // A setup check that never passed blocks work, as the dispatcher's canary does.
        for config in [AccountConfigStatus.notRun, .due, .unconfigured(reason: nil)] {
            #expect(AccountReadiness(paused: false, cooling: nil, config: config, refusals: []).reasons == [.unconfigured])
        }
        #expect(AccountReadiness(paused: false, cooling: nil, config: .configured, refusals: []).canTakeNext)
    }

    @Test func profileReservePacingAndSetupAreOnTheCard() throws {
        let state = try workspace()
        let english = try localisation("en")
        let claude = try card(.claudeCode, in: state)
        #expect(claude.profile.map(\.kind) == [.fiveHour, .weekly])
        #expect(claude.profile.map { WorkspaceStrings.profile($0, bundle: english, locale: en) } == [
            "Five-hour: 1,200,000 tokens, learned from a reported figure",
            "Weekly: 9,000,000 tokens, your configured guess",
        ])
        #expect(claude.profile.map { WorkspaceStrings.spent($0, bundle: english, locale: en) }
                == ["No tokens spent in this window", "5,580,000 tokens spent in this window"])
        let codex = try card(.codex, in: state)
        #expect(WorkspaceStrings.profile(codex.profile[0], bundle: english) == "Five-hour: no capacity known")
        #expect(WorkspaceStrings.profile(AccountProfileLine(kind: .weekly, window: CapacityWindow(
            window: .weekly, since: Date(), capacity: Capacity(window: .weekly, tokens: 10, basis: .limit, evidence: "e"))),
            bundle: english, locale: en) == "Weekly: 10 tokens, learned at a limit")

        // The reserve and pacing rules the readiness reasons refer to.
        #expect(claude.rule.reservePercent == 85 && claude.rule.weeklyPacing)
        #expect(WorkspaceStrings.text("workspace.account.rules.pacing", bundle: english) == "Weekly pacing")
        #expect(WorkspaceStrings.toggle(true, bundle: english) == "On" && WorkspaceStrings.toggle(false, bundle: english) == "Off")

        // A configured tool offers no setup; a failed one does, and its link opens Configuration on it.
        #expect(!claude.offersSetup)
        let broken = try card(.codex, in: Workspace152.unavailable.state(state))
        #expect(broken.offersSetup && broken.readiness.reasons.contains(.unconfigured))
        #expect(AccountLink.setup(.codex).destination == (Navigation.configuration, "codex"))
        #expect(WorkspaceStrings.text("workspace.account.setup", bundle: english) == "Open setup check")
    }

    // MARK: Identity

    @Test func aVerifiedLabelShowsOnlyWhereTheAdapterSuppliesOne() throws {
        let english = try localisation("en")
        #expect(try usage(label: #""Studio team""#).label == "Studio team")
        #expect(try usage(label: #""  Night shift  ""#).label == "Night shift")
        #expect(try usage(label: nil).label == nil)
        #expect(try usage(label: "42").label == nil) // malformed: the usage stays, the label does not
        #expect(try usage(label: #""   ""#).label == nil)
        #expect(try usage(label: "42").readAt != nil)

        let state = try workspace()
        #expect(WorkspaceStrings.identity(try card(.claudeCode, in: state), bundle: english) == "Verified as Studio team")
        #expect(WorkspaceStrings.identity(try card(.codex, in: state), bundle: english)
                == "Codex account, identity not reported")

        // The label and an unavailable ledger survive the snapshot's round trip.
        var round = state
        round.ledger.unavailable = "closed"
        let decoded = try JSONDecoder().decode(LedgerState.self, from: JSONEncoder().encode(round.ledger))
        #expect(decoded.unavailable == "closed" && decoded.account(.claudeCode)?.label == "Studio team")
        #expect(try JSONDecoder().decode(LedgerState.self, from: Data("{}".utf8)).unavailable == nil)
    }

    @Test func aLedgerThatCannotOpenIsUnavailableInTheServiceState() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-152-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        try await store.setSetting("not json", for: "usage.cooldowns")
        let live = LiveState(runner: FakeProcessRunner { _ in .exits(127, stderr: "no") })
        #expect(await live.ledgerState.unavailable == nil) // nothing asked for yet
        await live.updateUsage(UsageSettings(claudeStatusFile: "", codexSessions: ""), store: store)
        let state = await live.ledgerState
        #expect(state.unavailable?.isEmpty == false)
        #expect(state.accounts.allSatisfy { $0.windows.allSatisfy { !$0.hasData } })

        // Once the store reads, the ledger opens and nothing is unavailable.
        try await store.setSetting(nil, for: "usage.cooldowns")
        await live.updateUsage(UsageSettings(claudeStatusFile: "", codexSessions: "/nowhere"), store: store)
        #expect(await live.ledgerState.unavailable == nil)
    }

    // MARK: Projects

    @MainActor @Test func whenNeitherCanStartProjectsLinksEachBlocker() throws {
        let state = try workspace()
        let english = try localisation("en")
        let trace = try #require(ItemTraceModel(snapshot: state, item: "beta/B-26"))
        let blocks = try #require(trace.noAccount)
        // The same first reason each card gives.
        #expect(blocks == [.init(provider: .claudeCode, reason: .pacing(usedPercent: 62, pacePercent: 43.15)),
                           .init(provider: .codex, reason: .paused)])
        #expect(blocks.map { WorkspaceStrings.accountBlock($0, bundle: english, locale: en) }
                == ["Claude Code has used 62% of its week, ahead of its 43% pace", "Codex is paused"])
        #expect(WorkspaceStrings.accountBlock(.init(provider: .codex, reason: .reserve(
            window: .weekly, usedPercent: 91, reservePercent: 85)), bundle: english, locale: en)
                == "Codex is at 91%, above its 85% reserve on the weekly window")
        #expect(WorkspaceStrings.accountBlock(.init(provider: .codex, reason: .unreadable), bundle: english)
                == "Codex could not be checked, so it gets no work")

        // Each link opens that account's card, and Projects returns to the same row.
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.show(Navigation.projects)
        ProjectsView.selection(in: navigation).wrappedValue = "beta/B-26"
        let links = blocks.map(AccountLink.init)
        #expect(links == [.account(.claudeCode), .account(.codex)])
        #expect(WorkspaceStrings.accountLink(links[1], bundle: english) == "Opens Codex in Accounts")
        links[1].open(in: navigation)
        #expect(navigation.view == "accounts" && navigation.item == "account.codex")
        navigation.show(Navigation.projects)
        #expect(navigation.item == "beta/B-26")

        // A failed setup check opens the check in Configuration instead, then returns the same way.
        var unset = Workspace152.unavailable.state(state)
        unset.accounts.accounts = [Account(provider: .claudeCode, paused: true), Account(provider: .codex)]
        let broken = try #require(ItemTraceModel(snapshot: unset, item: "beta/B-26"))
        #expect(broken.noAccount?.map(\.reason) == [.paused, .unconfigured])
        let setup = try #require(broken.noAccount?.last.map(AccountLink.init))
        #expect(setup == .setup(.codex) && setup.symbol == "wrench.and.screwdriver")
        #expect(WorkspaceStrings.accountLink(setup, bundle: english) == "Opens the setup check for Codex in Configuration")
        setup.open(in: navigation)
        #expect(navigation.view == Navigation.configuration && navigation.item == "codex")
        navigation.show(Navigation.projects)
        #expect(navigation.item == "beta/B-26")

        // One account free: no blocker to link.
        #expect(try #require(ItemTraceModel(snapshot: Workspace152.ready.state(state), item: "beta/B-26")).noAccount == nil)
    }

    // MARK: Remote builds

    @Test func remoteBuildsSeparateRunningWaitingAndCapacityByRunnerKind() throws {
        let state = try workspace()
        let english = try localisation("en")
        let remote = accounts(state).remoteCI
        #expect(remote.threshold == 4)
        #expect(remote.kinds.map(\.name) == ["macos-15", "ubuntu-latest"])
        let mac = try #require(remote.kind("macos-15"))
        #expect(mac.running == 2 && mac.queued == 6 && mac.saturation != nil && mac.oldestWait == 1440)
        let linux = try #require(remote.kind("ubuntu-latest"))
        #expect(linux.running == 1 && linux.queued == 0 && linux.saturation == nil)
        #expect([0, 1, 6].map { WorkspaceStrings.remoteWaiting($0, bundle: english, locale: en) }
                == ["Nothing waiting", "1 job waiting", "6 jobs waiting"])
        #expect(WorkspaceStrings.remoteCapacity(4, bundle: english, locale: en) == "Holds new work above 4 waiting jobs")
        #expect(WorkspaceStrings.remoteCapacity(1, bundle: english, locale: en) == "Holds new work above 1 waiting job")

        // Unused: no figures, and the setup instead of capacity.
        let unset = accounts(Workspace152.unavailable.state(state)).remoteCI
        #expect(unset.freshness == .noData(.notSet) && unset.kinds.isEmpty)
        // A failed read keeps its kinds, marked stale.
        guard case .stale = accounts(Workspace152.failed.state(state)).remoteCI.freshness else {
            Issue.record("expected stale remote builds"); return
        }
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let bundle = try localisation(locale)
        let language = Locale(identifier: locale)
        for key in WorkspaceStrings.accountKeys {
            #expect(WorkspaceStrings.text(key, bundle: bundle) != key, "\(locale): \(key)")
        }
        let state = try workspace()
        let cards = accounts(state).cards
        var sentences: [String] = cards.flatMap { card in
            [WorkspaceStrings.identity(card, bundle: bundle), WorkspaceStrings.readiness(card.readiness, bundle: bundle),
             WorkspaceStrings.usage(card.usage, now: state.now, bundle: bundle, locale: language),
             WorkspaceStrings.nextReset(card, now: state.now, bundle: bundle, locale: language)]
                + card.readiness.reasons.map { WorkspaceStrings.reason($0, workers: card.workersInUse, bundle: bundle, locale: language) }
                + card.profile.map { WorkspaceStrings.profile($0, bundle: bundle, locale: language) }
        }
        let reasons: [AccountReadinessReason] = [
            .paused, .cooling(remaining: 7200), .cooling(remaining: nil), .unconfigured,
            .reserve(window: .fiveHour, usedPercent: 91, reservePercent: 85), .pacing(usedPercent: 62, pacePercent: 43),
            .unreadable,
        ]
        for reason in reasons {
            sentences.append(WorkspaceStrings.reason(reason, bundle: bundle, locale: language))
            sentences.append(WorkspaceStrings.accountBlock(.init(provider: .codex, reason: reason), bundle: bundle, locale: language))
        }
        for link in [AccountLink.account(.codex), .setup(.codex)] {
            sentences.append(WorkspaceStrings.accountLink(link, bundle: bundle))
        }
        for status in [AccountUsageStatus.read(at: nil), .noReading(nil), .failed("x", keptFigures: true),
                       .failed("x", keptFigures: false), .unavailable("x")] {
            sentences.append(WorkspaceStrings.usage(status, now: nil, bundle: bundle, locale: language))
        }
        for sentence in sentences {
            #expect(!sentence.contains("%@") && !sentence.contains("%lld") && !sentence.isEmpty, "\(locale): \(sentence)")
        }
        #expect(sentences.filter { $0.contains("Codex") }.count >= reasons.count + 3)

        // Zero, one and many read differently wherever a count is shown.
        let counted: [(Int) -> String] = [
            { WorkspaceStrings.reason(.paused, workers: $0, bundle: bundle, locale: language) },
            { WorkspaceStrings.spent(AccountProfileLine(kind: .weekly, window: CapacityWindow(
                window: .weekly, since: Date(), tokens: $0)), bundle: bundle, locale: language) },
            { WorkspaceStrings.remoteWaiting($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.remoteCapacity($0, bundle: bundle, locale: language) },
        ]
        for count in counted {
            let zero = count(0), one = count(1), many = count(6)
            #expect(zero != one && one != many && !zero.contains("0") && many.contains("6"), "\(locale): \(zero) / \(one) / \(many)")
        }
    }

    // MARK: Captures

    @MainActor @Test func everyDesignedStateIsRegisteredForCapture() {
        let names = Set(ViewCatalog.entries.map(\.name))
        for name in ["workspace-152", "workspace-152-ready", "workspace-152-failed", "workspace-152-unavailable",
                     "workspace-152-focused", "workspace-152-projects"] {
            #expect(names.contains(name), "\(name)")
        }
    }
}
