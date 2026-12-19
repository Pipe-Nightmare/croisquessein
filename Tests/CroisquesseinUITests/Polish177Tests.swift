import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private func snapshot(_ fixture: String) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/\(fixture).json")))
}
private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
private let utc = TimeZone(identifier: "UTC")!
private let gb = Locale(identifier: "en_GB")
private let locales = ["en", "es", "de", "fr", "ja"]

/// The cards of `state`, with its sessions counted as the view counts them.
private func card(_ provider: Provider, in state: CroisquesseinSnapshot) throws -> AccountCardModel {
    try #require(AccountsViewModel(snapshot: state, sessions: state.sessions.running.map {
        AccountSession(provider: $0.provider, isRunning: true)
    }).card(provider))
}
private func headline(_ card: AccountCardModel, _ bundle: Bundle) -> String {
    AccountAvailabilityStrings.headline(card.availability, bundle: bundle)
}
private func remedy(_ card: AccountCardModel, _ bundle: Bundle, now: Date?) -> String? {
    AccountAvailabilityStrings.remedy(card.availability, now: now, bundle: bundle, locale: gb, timeZone: utc)
}

/// S-177: each account card leads with one headline, whether it takes new work or the reason the
/// chooser weighs first, with that reason's remedy beside it and every other reason below.
@Suite struct Polish177Tests {
    // MARK: A pause, setup problem or wait is never masked

    @Test func aPausedZeroUseAccountLeadsWithItsPauseAndResume() throws {
        let state = try snapshot("polish-177")
        let english = try localisation("en")
        let claude = try card(.claudeCode, in: state)
        // Zero use on both windows and a passed setup check: still paused, and the headline says so.
        #expect(claude.windows.allSatisfy { $0.usedPercent == 0 } && claude.config == .configured)
        #expect(claude.availability.verdict == .blocked && !claude.availability.takesWork)
        #expect(claude.availability.lead == .paused && claude.availability.others.isEmpty)
        #expect(claude.availability.remedy == .resume)
        #expect(headline(claude, english) == "Paused: takes no new work")
        #expect(remedy(claude, english, now: state.now) == "Press Resume to give it new work")
        #expect(claude.availability.status.symbol == StatusRole.waiting.symbol)
    }

    @Test func aSetupProblemOrUnreadableStoreLeadsOverZeroUse() throws {
        var state = try snapshot("polish-177")
        state.accounts.accounts = Provider.allCases.map { Account(provider: $0) }
        state.config.tools = state.config.tools.map { tool in
            var tool = tool
            if tool.provider == .claudeCode { tool.status = .due }
            return tool
        }
        let english = try localisation("en")
        let claude = try card(.claudeCode, in: state)
        #expect(claude.availability.lead == .unconfigured && claude.availability.remedy == .runSetup)
        #expect(headline(claude, english) == "Takes no new work until its setup check passes")
        #expect(remedy(claude, english, now: state.now) == "Open setup check and run it")
        // A store that cannot be read leaves the pause and setup check unknown: refused, not free.
        state.accounts.store = .failed("database is locked")
        let unread = try card(.claudeCode, in: state)
        #expect(unread.availability.lead == .unreadable && unread.availability.others == [.unconfigured])
        #expect(headline(unread, english) == "Takes no new work: its state could not be read")
        #expect(remedy(unread, english, now: state.now) == "Refused until its pause and setup check can be read")
        let codex = try card(.codex, in: state)
        #expect(!codex.availability.takesWork && codex.availability.lead == .unreadable)
    }

    @Test func aTimedWaitPairsWithItsKnownReturn() throws {
        let state = Workspace152.ready.state(try snapshot("workspace-152"))
        let english = try localisation("en")
        let codex = try card(.codex, in: state)
        #expect(codex.availability.lead == .cooling(remaining: 7200))
        #expect(headline(codex, english) == "Cooling after a limit: takes no new work")
        #expect(remedy(codex, english, now: state.now) == "Back at 11:30, in 2 hours")
        #expect(codex.availability.status.symbol == StatusRole.cooling.symbol)
        // Without a "now" the moment alone; without a known return, what brings it back.
        #expect(AccountAvailabilityStrings.remedy(codex.availability, now: nil, bundle: english, locale: gb,
                                                   timeZone: utc)?.hasPrefix("Back at ") == true)
        let unknown = AccountAvailability(readiness: AccountReadiness(reasons: [.cooling(remaining: nil)]),
                                          usage: .read(at: nil), cooling: nil, account: nil, now: nil)
        #expect(AccountAvailabilityStrings.remedy(unknown, now: nil, bundle: english)
                == "Back once its limit resets and a probe passes")
    }

    @Test func reserveAndPacingPairWithTheResetThatFreesThem() throws {
        let base = try snapshot("workspace-152")
        let english = try localisation("en")
        let now = try #require(base.now)
        // Claude Code ahead of pace: free once 62% of the week has gone, as S-30 releases it.
        let claude = try card(.claudeCode, in: base)
        let usage = try #require(base.ledger.account(.claudeCode))
        let caughtUp = try #require(ResetSchedule.release(
            Eligibility([.pacing(usedPercent: 62, pacePercent: 43.15)]), usage: usage, at: now))
        #expect(claude.availability.remedy == .pacing(at: caughtUp, remaining: caughtUp.timeIntervalSince(now)))
        #expect(headline(claude, english) == "Ahead of weekly pace: takes no new work")
        #expect(remedy(claude, english, now: now)
                == "Frees at Fri 17:09, in 1 day, 8 hours, or turn Weekly pacing off in Set rules")
        // Codex resumed: above its reserve until the weekly window resets.
        var resumed = base
        resumed.accounts.accounts = Provider.allCases.map { Account(provider: $0) }
        let codex = try card(.codex, in: resumed)
        let reset = try #require(base.ledger.account(.codex)?.window(.weekly).resetsAt)
        #expect(codex.availability.remedy == .reserve(at: reset, remaining: reset.timeIntervalSince(now)))
        #expect(headline(codex, english) == "Above its reserve: takes no new work")
        #expect(remedy(codex, english, now: now)
                == "Frees at Sun 18:00, in 3 days, 8 hours, or raise the reserve in Set rules")
        #expect(AccountAvailabilityStrings.remedy(codex.availability, now: nil, bundle: english, locale: gb,
                                                   timeZone: utc)?.hasSuffix(", or raise the reserve in Set rules") == true)
        // No reset ahead: nothing promised, the rule named.
        let stuck = AccountAvailability(
            readiness: AccountReadiness(reasons: [.reserve(window: .weekly, usedPercent: 91, reservePercent: 85)]),
            usage: .read(at: nil), cooling: nil, account: AccountUsage(provider: .codex), now: now)
        #expect(stuck.remedy == .reserve(at: nil, remaining: nil))
        #expect(AccountAvailabilityStrings.remedy(stuck, now: now, bundle: english)
                == "No reset known; raise the reserve in Set rules")
        let unpaced = AccountAvailability(
            readiness: AccountReadiness(reasons: [.pacing(usedPercent: 62, pacePercent: 40)]),
            usage: .read(at: nil), cooling: nil, account: nil, now: nil)
        #expect(AccountAvailabilityStrings.remedy(unpaced, now: nil, bundle: english)
                == "Frees as the week goes on, or turn Weekly pacing off in Set rules")
    }

    // MARK: Unknown is not permission

    @Test func unknownUsageStaysDistinctFromPermissionToRun() throws {
        let state = try snapshot("polish-177")
        let english = try localisation("en")
        let codex = try card(.codex, in: state)
        // Nothing refuses it, so the chooser would let it run; its usage is still unknown.
        #expect(codex.readiness.canTakeNext && codex.usage == .noReading("no session logs under ~/.codex/sessions yet"))
        #expect(codex.availability.verdict == .availableUsageUnknown && codex.availability.takesWork)
        #expect(headline(codex, english) == "Available for new work; usage unknown")
        #expect(remedy(codex, english, now: state.now) == "Its reserve and pacing go unchecked until usage is read")
        #expect(codex.availability.status.symbol != StatusRole.landed.symbol)
        // Health, source and capacity stay below the headline, each on its own.
        #expect(codex.windows.allSatisfy { !$0.hasData } && codex.explainsMissing)
        #expect(WorkspaceStrings.usageDetail(codex.usage) == "no session logs under ~/.codex/sessions yet")
        #expect(codex.profile.count == 2 && codex.profile.allSatisfy { $0.capacity == nil })
        // A failed read with nothing kept is unknown too; one that kept its figures is not.
        for (status, verdict) in [(AccountUsageStatus.failed("x", keptFigures: false), AccountAvailability.Verdict.availableUsageUnknown),
                                  (.failed("x", keptFigures: true), .available), (.read(at: nil), .available)] {
            let availability = AccountAvailability(readiness: AccountReadiness(reasons: []), usage: status,
                                                   cooling: nil, account: nil, now: nil)
            #expect(availability.verdict == verdict)
        }
        // Read and free: plainly available, with nothing to do.
        let ready = try card(.claudeCode, in: Workspace152.ready.state(try snapshot("workspace-152")))
        #expect(ready.availability.verdict == .available && ready.availability.remedy == .none)
        #expect(headline(ready, english) == "Available for new work")
        #expect(remedy(ready, english, now: nil) == nil)
        #expect(ready.availability.status.symbol == StatusRole.landed.symbol)
    }

    @Test func aClosedLedgerIsUnknownUnlessSomethingKnownRefuses() throws {
        let state = Workspace152.unavailable.state(try snapshot("workspace-152"))
        let english = try localisation("en")
        // Codex is paused and its setup check failed: known blockers lead, the pause first. Claude
        // Code has none, and nothing about its usage is known, so it is not shown as free.
        let codex = try card(.codex, in: state)
        #expect(codex.availability.verdict == .blocked)
        #expect(codex.availability.lead == .paused && codex.availability.others == [.unconfigured])
        let claude = try card(.claudeCode, in: state)
        #expect(claude.availability.verdict == .unknown && !claude.availability.takesWork)
        #expect(headline(claude, english) == "Availability unknown")
        #expect(remedy(claude, english, now: state.now) == "Nothing is assumed until the usage ledger opens")
        #expect(claude.availability.status.symbol == "questionmark.circle.fill")
    }

    // MARK: The chooser's precedence

    @Test func twoBlockersFollowTheChoosersOrderAndAnItemSkipBlocksNoAccount() throws {
        let now = Date(timeIntervalSince1970: 1_797_500_000)
        let until = now.addingTimeInterval(3600)
        let usage: [WorkRefusal] = [.cooling(until: until), .reserve(window: .weekly, usedPercent: 91, reservePercent: 85)]
        // The chooser's own answer for a paused account whose setup check failed, cooling above its reserve.
        let decided = Eligibility.decide(paused: true, canary: .unconfigured("x"), usage: Eligibility(usage))
        let cooling = AccountCooling(window: .fiveHour, until: until, remaining: 3600)
        let readiness = AccountReadiness(paused: true, cooling: cooling, config: .unconfigured(reason: "x"),
                                         refusals: usage)
        let expected: [AccountReadinessReason] = decided.refusals.map { refusal in
            switch refusal {
            case .paused: .paused
            case .unconfigured, .canaryDue: .unconfigured
            case .cooling: .cooling(remaining: 3600)
            case .reserve(let window, let used, let reserve): .reserve(window: window, usedPercent: used, reservePercent: reserve)
            case .pacing(let used, let pace): .pacing(usedPercent: used, pacePercent: pace)
            case .unreadable: .unreadable
            }
        }
        #expect(readiness.reasons == expected)
        let availability = AccountAvailability(readiness: readiness, usage: .read(at: nil), cooling: cooling,
                                               account: nil, now: now)
        #expect(availability.lead == .paused && availability.others.count == 3)
        // An item-specific skip (the tier this item needs) passes Codex over for that item alone: the
        // account itself still takes new work, and its headline never names an item.
        let candidates = [
            AccountCandidate(provider: .claudeCode, eligibility: decided, usage: AccountUsage(provider: .claudeCode)),
            AccountCandidate(provider: .codex, eligibility: .eligible, usage: AccountUsage(provider: .codex)),
        ]
        let pick = AccountChooser.choose(tier: 1, candidates: candidates, order: .standard,
                                         allowsTier: { provider, _ in provider != .codex }, at: now)
        #expect(pick.chosen == nil)
        #expect(pick.passedOver.map(\.reason) == [decided.description, "tier 1 not allowed"])
        #expect(decided.description.hasPrefix("paused"))
        var state = try snapshot("workspace-152")
        state.accounts.accounts = Provider.allCases.map { Account(provider: $0) }
        state.ledger.accounts = state.ledger.accounts.map { account in
            var account = account
            account.eligibility = .eligible
            return account
        }
        let codex = try card(.codex, in: state)
        #expect(codex.availability.takesWork)
        let english = try localisation("en")
        #expect(headline(codex, english) == "Available for new work")
        for key in AccountAvailabilityStrings.keys {
            #expect(!AccountAvailabilityStrings.text(key, bundle: english).lowercased().contains("item"))
        }
    }

    // MARK: Words in every locale

    @Test(arguments: locales)
    func everyHeadlineAndRemedyIsTranslatedAndNamesTheRealControl(_ locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        for key in AccountAvailabilityStrings.keys {
            let text = AccountAvailabilityStrings.text(key, bundle: bundle)
            #expect(text != key, "\(locale) lacks \(key)")
            #expect(!text.isEmpty)
            let english = AccountAvailabilityStrings.text(key, bundle: english)
            #expect(text.components(separatedBy: "%").count == english.components(separatedBy: "%").count,
                    "\(locale) \(key) changes the arguments")
            if locale != "en" { #expect(text != english, "\(locale) \(key) is untranslated") }
        }
        // Each remedy names the button or rule the card actually shows, in the same words.
        func remedy(_ remedy: AccountAvailability.Remedy) -> String {
            let availability = AccountAvailability(readiness: AccountReadiness(reasons: [.paused]), usage: .read(at: nil),
                                                   cooling: nil, account: nil, now: nil)
            return AccountAvailabilityStrings.remedy(availability.with(remedy), now: nil, bundle: bundle) ?? ""
        }
        let resume = AccountsStrings.string("accounts.action.resume", bundle: bundle)
        let setRules = AccountsStrings.string("accounts.action.setRules", bundle: bundle)
        let setup = WorkspaceStrings.text("workspace.account.setup", bundle: bundle)
        let pacing = WorkspaceStrings.text("workspace.account.rules.pacing", bundle: bundle)
        #expect(remedy(.resume).contains(resume))
        #expect(remedy(.runSetup).contains(setup))
        for timed in [AccountAvailability.Remedy.reserve(at: nil, remaining: nil), .reserve(at: Date(), remaining: nil),
                      .reserve(at: Date(), remaining: 60), .pacing(at: nil, remaining: nil),
                      .pacing(at: Date(), remaining: nil), .pacing(at: Date(), remaining: 60)] {
            #expect(remedy(timed).contains(setRules), "\(locale) \(timed)")
            if case .pacing = timed { #expect(remedy(timed).contains(pacing), "\(locale) \(timed)") }
        }
    }

    @Test(arguments: locales)
    func theSpokenHeadlineCountsRunningWorkInEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let language = Locale(identifier: locale)
        let state = try snapshot("polish-177")
        var claude = try card(.claudeCode, in: state)
        // Zero, one and two workers carrying on under a pause read three different ways.
        var spoken: [String] = []
        for workers in [0, 1, 2] {
            claude = AccountCardModel(copying: claude, workersInUse: workers)
            let text = AccountAvailabilityStrings.spoken(claude, now: state.now, bundle: bundle, locale: language,
                                                         timeZone: utc)
            #expect(text.hasPrefix(AccountAvailabilityStrings.headline(claude.availability, bundle: bundle)))
            #expect(text.contains(AccountAvailabilityStrings.remedy(claude.availability, now: state.now, bundle: bundle) ?? "?"))
            #expect(text.contains(WorkspaceStrings.reason(.paused, workers: workers, bundle: bundle, locale: language)))
            spoken.append(text)
        }
        #expect(Set(spoken).count == 3)
        // Two blockers: the other one is spoken after "Also holding it back".
        let base = try snapshot("workspace-152")
        let codex = try card(.codex, in: base)
        let text = AccountAvailabilityStrings.spoken(codex, now: base.now, bundle: bundle, locale: language, timeZone: utc)
        let also = try #require(text.range(of: AccountAvailabilityStrings.also(bundle: bundle)))
        let reserve = WorkspaceStrings.reason(codex.availability.others[0], bundle: bundle, locale: language)
        #expect(text[also.upperBound...].contains(reserve))
    }

    // MARK: Drawn

    @Test(arguments: [CaptureAppearance.light, .dark]) @MainActor
    func theCaptureDrawsEachHeadlinesStatus(_ appearance: CaptureAppearance) throws {
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let bitmap = try #require(Capture.render(view: "polish-177", snapshot: try snapshot("polish-177"),
                                                 appearance: appearance))
        // The paused headline in the waiting role, the unknown usage in the attention role.
        let colours = [StatusRole.waiting.role, StatusRole.attention.role].map { role in
            let color = role.value(in: scheme)
            return UInt32(color.red) | UInt32(color.green) << 8 | UInt32(color.blue) << 16 | 0xFF00_0000
        }
        var totals = [0, 0]
        bitmap.pixels.withUnsafeBytes { rgba in
            for offset in stride(from: 0, to: rgba.count, by: 4) {
                let pixel = UInt32(littleEndian: rgba.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                for index in colours.indices where colours[index] == pixel { totals[index] += 1 }
            }
        }
        #expect(totals.allSatisfy { $0 > 0 }, "\(totals)")
    }
}

private extension AccountAvailability {
    /// The same availability with `remedy` in its place, to word each remedy.
    func with(_ remedy: Remedy) -> AccountAvailability {
        AccountAvailability(verdict: verdict, lead: lead, others: others, remedy: remedy)
    }
}

private extension AccountCardModel {
    /// `card` with `workersInUse` running workers.
    init(copying card: AccountCardModel, workersInUse: Int) {
        self.init(provider: card.provider, hue: card.hue, anchor: card.anchor, windows: card.windows,
                  cooling: card.cooling, config: card.config, workersInUse: workersInUse)
        paused = card.paused
        rule = card.rule
        limits = card.limits
        canary = card.canary
        identity = card.identity
        readiness = card.readiness
        availability = card.availability
        usage = card.usage
        nextReset = card.nextReset
        nextResetRemaining = card.nextResetRemaining
        profile = card.profile
    }
}
