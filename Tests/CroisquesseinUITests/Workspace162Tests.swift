import AppKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-162.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let english = Locale(identifier: "en_GB")
private let alpha = "example/alpha"
private let beta = "example/beta"
private let d70 = "decision:example/alpha:D-70"
private let d04 = "decision:example/beta:D-04"
private let stopped = "item:beta/S-18"
private let stoppedAttempt = "00000000-0000-4000-8000-000000001622"
private let landedAttempt = "00000000-0000-4000-8000-000000001623"
private let singleRun = "run-20261218T080000Z"
private let twoAttemptRun = "run-20261217T140000Z"

/// The menu states the slice keeps, each made from the one fixture, as the captures draw them.
typealias Menu162 = Workspace162.Menu

/// A Mac notification as it was posted for an Inbox entry that the fixture no longer lists.
private func closed(_ id: String, _ kind: InboxItem.Kind, subject: String, repository: String?, attempt: String? = nil)
    -> NotificationMessage.Destination
{
    NotificationMessage.inbox(InboxItem(
        id: id, kind: kind, subject: subject, title: "Closed work", repository: repository, reason: "Closed", attempt: attempt
    )).destination
}

/// A service that answers every snapshot with the fixture and counts the reads.
private final class FixtureConnection: ServiceConnector, ServiceConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0
    private let snapshot: CroisquesseinSnapshot
    var snapshotReads: Int { lock.withLock { reads } }

    init(_ snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
    }

    func connect() async throws -> any ServiceConnection { self }
    func invalidate() {}

    func send(_ data: Data) async throws -> Data {
        switch try ServiceWire.decode(ServiceRequest.self, from: data) {
        case .snapshot:
            lock.withLock { reads += 1 }
            return try ServiceWire.encode(ServiceResponse.snapshot(snapshot))
        default:
            return try ServiceWire.encode(ServiceResponse.refused("unexpected request"))
        }
    }
}

/// S-162: outside the window the menu keeps its four states and its actions, and every Mac
/// notification and menu line opens its exact record by key, whether or not the window is open.
/// A request that has left the Inbox opens its work's saved result; with nothing saved, the
/// surface it lands on says so.
@Suite @MainActor struct Workspace162Tests {
    // MARK: The menu's states

    @Test(arguments: Menu162.allCases)
    func eachMenuStateShowsUsageResetsTheBestAccountSessionsAndTheDistinctInboxCount(_ menu: Menu162) throws {
        let en = try localisation("en")
        let state = menu.snapshot(try workspace())
        let glance = MenuBarGlance(snapshot: state)
        #expect(glance.state == menu.expected)
        #expect(MenuBarIconState(snapshot: state) == menu.expected)

        // Usage and the next reset for each account, with each figure's source. A cooling account's
        // window reads as the cooldown's full window, inferred, and resets when the cooldown ends.
        let claude = try #require(glance.account(.claudeCode))
        let codex = try #require(glance.account(.codex))
        #expect(MenuBarContent.Strings.usage(claude, bundle: en, locale: english) == (menu == .cooling
            ? "Five-hour 100% (inferred) · Weekly 41% (reported)" : "Five-hour 62% (reported) · Weekly 41% (reported)"))
        #expect(MenuBarContent.Strings.nextReset(claude, now: glance.now, bundle: en, locale: english)
            == (menu == .cooling ? "Next reset in 4 hours, 30 minutes" : "Next reset in 3 hours, 30 minutes"))
        #expect(MenuBarContent.Strings.usage(codex, bundle: en, locale: english)
            == "Five-hour 100% (\(menu == .idle ? "reported" : "inferred")) · Weekly (no data)")
        #expect(MenuBarContent.Strings.nextReset(codex, now: glance.now, bundle: en, locale: english)
            == "Next reset in 4 hours, 30 minutes")
        #expect(MenuBarContent.Strings.accountName(codex, bundle: en) == (menu == .idle ? "Codex" : "Codex · cooling"))
        #expect(MenuBarContent.Strings.accountName(claude, bundle: en) == (menu == .cooling ? "Claude Code · cooling" : "Claude Code"))

        // The best account, the running sessions and the Inbox count, each request once.
        #expect(MenuBarContent.Strings.bestAccount(state.ledger.bestAccount, bundle: en)
            == (menu == .cooling ? "Best account now: none" : "Best account now: Claude Code"))
        let running = menu == .attention || menu == .running
        #expect(glance.runningSessions == (running ? 1 : 0))
        #expect(MenuBarContent.Strings.sessions(glance.runningSessions, bundle: en, locale: english)
            == (running ? "1 session running" : "No sessions running"))
        // The fixture lists D-70 twice: the menu, the Inbox and its badge all count it once.
        #expect(glance.inboxCount == InboxViewModel(snapshot: state).count)
        #expect(glance.inboxCount == (menu == .attention ? 2 : 0))
        #expect(MenuBarContent.Strings.state(glance.state, bundle: en)
            == ["attention": "Needs attention", "running": "Running", "cooling": "All accounts cooling", "idle": "Idle"][menu.rawValue])
    }

    // MARK: The menu's actions

    @Test func openAppPauseAllAndTheUnattendedStartReachTheExistingControls() throws {
        let state = try workspace()
        let en = try localisation("en")
        #expect(MenuBarContent.Strings.open(bundle: en) == "Open Croisquessein")

        // Pause all pauses every account, and once all are paused it resumes them.
        var pressed: [Provider: Bool] = [:]
        let pauseAll = MenuBarGlance(snapshot: state).pauseAll
        #expect(pauseAll.pauses && pauseAll.isEnabled && MenuBarContent.Strings.pauseAll(pauseAll, bundle: en) == "Pause all")
        pauseAll.press(setPaused: { pressed[$0] = $1 }, log: { _ in })
        #expect(pressed == [.claudeCode: true, .codex: true])
        let allPaused = AccountsState(accounts: state.accounts.accounts.map { Account(provider: $0.provider, paused: true) })
        #expect(!PauseAll(accounts: allPaused).pauses)

        // The unattended start reuses the reviewed selection and says which, never wider.
        let runControl = RunControlModel(capture: try #require(state.runControl), now: state.now, run: state.hostedRun)
        let reviewed = try #require(state.hostedRun?.reviewed)
        #expect(runControl.unattendedRequest.scope == reviewed.scope && runControl.unattendedRequest.bound == reviewed.bound)
        #expect(runControl.unattendedRequest.mode == .unattended)
        #expect(RunScopeReviewModel.reviewedLine(runControl.reviewed)?.isEmpty == false)
    }

    @Test func quittingTheAppLeavesTheBackgroundServiceAlone() {
        let delegate = AppDelegate()
        // Closing the window keeps the app and its menu; quitting it stops nothing but the app,
        // since launchd owns the agent and the app holds only a client.
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
        #expect(!delegate.responds(to: #selector(NSApplicationDelegate.applicationWillTerminate(_:))))
        #expect(!delegate.responds(to: #selector(NSApplicationDelegate.applicationShouldTerminate(_:))))
    }

    // MARK: Menu lines open their records

    @Test(arguments: Menu162.allCases)
    func eachMenuLineOpensTheSameRecordAsItsNotification(_ menu: Menu162) throws {
        let state = menu.snapshot(try workspace())
        let glance = MenuBarGlance(snapshot: state)
        let link = glance.stateLink(config: state.config)
        switch menu {
        case .attention: #expect(link == .inbox)
        case .running: #expect(link == .sessions)
        case .cooling: #expect(link == MenuBarLink(view: MenuBarLink.accounts))
        case .idle: #expect(link == MenuBarLink(view: Navigation.overview))
        }
        // The cooling line and the cooling notification lead to the same place.
        #expect(MenuBarLink(view: MenuBarLink.accounts).view == NotificationMessage.allAccountsCooling(since: .distantPast).destination.view)
        #expect(MenuBarLink.inbox.view == NotificationMessage.inbox(state.inbox.entries.first ?? InboxItem(
            id: d70, kind: .deferredDecision, subject: "D-70", reason: "")).destination.view)
        #expect(MenuBarLink.account(.codex) == MenuBarLink(view: "accounts", item: "account.codex"))
        let parked = LiveSession(item: "beta/S-18", provider: .codex, status: .parked)
        #expect(MenuBarLink.parked(parked) == MenuBarLink(view: Navigation.sessions, item: "beta/S-18"))
        #expect(MenuBarLink.tool(.codex) == MenuBarLink(view: Navigation.configuration, item: "codex"))
    }

    @Test func aNeedsAttentionStateWithNoRequestsOpensWhatNeedsIt() {
        let parked = SessionsState(sessions: [LiveSession(item: "beta/S-18", provider: .codex, status: .parked)])
        #expect(MenuBarGlance(accounts: AccountsState(), sessions: parked).stateLink() == .parked(parked.parked[0]))
        let tool = ConfigState(tools: [ToolConfig(provider: .codex, status: .unconfigured, reason: "canary failed")])
        #expect(MenuBarGlance(accounts: AccountsState(), config: tool).stateLink(config: tool) == .tool(.codex))
    }

    @Test func aMenuLineOpensItsRecordWithTheWindowClosed() {
        let integration = NotificationAppIntegration()
        var activations = 0
        integration.activate = { activations += 1 }
        integration.open(.account(.codex))
        #expect(integration.navigation.view == "accounts" && integration.navigation.item == "account.codex")
        #expect(integration.activation == 1 && activations == 1)
        integration.open(.inbox)
        #expect(integration.navigation.view == Navigation.inbox && integration.navigation.item == nil)
        #expect(integration.activation == 2)
    }

    // MARK: Notifications open exact records

    @Test func anOpenRequestOpensThatRequest() throws {
        let state = try workspace()
        let navigation = Navigation()
        let entry = try #require(state.inbox.entries.first { $0.id == stopped })
        navigation.open(notification: NotificationMessage.inbox(entry).destination, in: state)
        #expect(navigation.view == Navigation.inbox && navigation.item == stopped && navigation.request == stopped)
    }

    @Test func aRequestForClosedWorkOpensTheAttemptItNamed() throws {
        var state = try workspace()
        let entry = try #require(state.inbox.entries.first { $0.id == stopped })
        state.inbox = InboxState(entries: state.inbox.entries.filter { $0.id != stopped })
        let navigation = Navigation()
        navigation.open(notification: NotificationMessage.inbox(entry).destination, in: state)
        #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(stoppedAttempt))
        #expect(navigation.project == beta && navigation.showsResults)
        let detail = try #require(ResultDetailModel(snapshot: state, selection: navigation.item))
        #expect(detail.result?.execution == stoppedAttempt && detail.item == "beta/S-18")
    }

    @Test func aRequestForClosedWorkWithNoAttemptOpensItsNewestSavedResult() throws {
        let state = try workspace()
        let navigation = Navigation()
        navigation.open(notification: closed("item:alpha/S-44", .built, subject: "alpha/S-44", repository: alpha), in: state)
        #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(landedAttempt))
        #expect(navigation.project == alpha && navigation.showsResults)
        let detail = try #require(ResultDetailModel(snapshot: state, selection: navigation.item))
        #expect(detail.result?.execution == landedAttempt && !detail.inQueue)
    }

    @Test func closedWorkWithNothingSavedLandsWhereTheMissingEvidenceIsExplained() throws {
        let state = try workspace()
        // An item with no stored attempt: Projects shows it with no result and offers its history.
        let navigation = Navigation()
        navigation.open(notification: closed("item:alpha/S-45", .tierFailure, subject: "alpha/S-45", repository: alpha), in: state)
        #expect(navigation.view == Navigation.projects && navigation.item == "alpha/S-45" && navigation.project == nil)
        let missing = try #require(ResultDetailModel(snapshot: state, selection: navigation.item))
        #expect(missing.result == nil && missing.destination == .history && missing.unavailable == nil)

        // An attempt the store no longer holds: Results says it is no longer in history.
        let gone = Navigation()
        gone.open(notification: closed(
            "item:alpha/S-46", .runawayStop, subject: "alpha/S-46", repository: alpha,
            attempt: "00000000-0000-4000-8000-000000001699"), in: state)
        #expect(gone.item == Navigation.resultKey("00000000-0000-4000-8000-000000001699") && gone.project == alpha)
        let absent = try #require(ResultDetailModel(snapshot: state, selection: gone.item))
        #expect(absent.item == nil && absent.result == nil)

        // With the store closed, the same result says history is unavailable.
        var unread = state
        unread.results = nil
        let closedStore = Navigation()
        closedStore.open(notification: closed("item:alpha/S-44", .built, subject: "alpha/S-44", repository: alpha), in: unread)
        #expect(closedStore.item == "alpha/S-44")
        #expect(ResultDetailModel(snapshot: unread, selection: closedStore.item)?.unavailable == "")
    }

    @Test func anAnsweredQuestionOpensItsRecordInDecisions() throws {
        let state = try workspace()
        let navigation = Navigation()
        navigation.open(notification: closed(d04, .deferredDecision, subject: "D-04", repository: beta), in: state)
        #expect(navigation.view == Navigation.questions && navigation.item == d04 && navigation.request == d04)
        #expect(state.inbox.answered.contains { $0.entry.id == d04 })
    }

    @Test func otherClosedRequestsOpenTheSurfaceThatHandledThem() throws {
        let state = try workspace()
        let review = Navigation()
        review.open(notification: closed("run:run-7", .gateDigest, subject: "run-7", repository: alpha), in: state)
        #expect(review.view == Navigation.sessions && review.item == "run-7")
        let tool = Navigation()
        tool.open(notification: closed("canary:codex", .failedCanary, subject: "codex", repository: nil), in: state)
        #expect(tool.view == Navigation.configuration && tool.item == "codex")
    }

    @Test func aFinishedRunOpensItsSavedResultOrItsActivity() throws {
        let state = try workspace()
        // One attempt: that attempt's result, directly.
        let single = Navigation()
        single.open(notification: NotificationMessage.runFinished(id: singleRun).destination, in: state)
        #expect(single.view == Navigation.projects && single.item == Navigation.resultKey(landedAttempt) && single.project == alpha)
        // Several: Activity on the run, which lists each attempt with its result.
        let several = Navigation()
        several.open(notification: NotificationMessage.runFinished(id: twoAttemptRun).destination, in: state)
        #expect(several.view == Navigation.activity && several.item == twoAttemptRun)
        #expect(Navigation.activityFilter(in: twoAttemptRun) == DecisionLogFilter(run: twoAttemptRun))
        // None recorded: Activity on the run, which says nothing matches rather than another run.
        let none = Navigation()
        none.open(notification: NotificationMessage.runFinished(id: "run-unknown").destination, in: state)
        #expect(none.view == Navigation.activity && none.item == "run-unknown")
    }

    @Test func coolingAndTheMorningSummaryOpenAccountsAndOverview() throws {
        let state = try workspace()
        let cooling = Navigation()
        cooling.open(notification: NotificationMessage.allAccountsCooling(since: .distantPast).destination, in: state)
        #expect(cooling.view == "accounts" && cooling.item == nil)
        let summary = Navigation()
        let morning = MorningSummary(since: .distantPast, cutoff: .distantPast, input: MorningSummaryInput(
            outcomes: [], decisions: [], inbox: InboxState(), cooldowns: [:], sessions: []))
        summary.open(notification: NotificationMessage.morningSummary(morning).destination, in: state)
        #expect(summary.view == Navigation.overview && summary.item == nil)
    }

    @Test func aRequestIsFoundByItsKeyNeverByItsTitle() throws {
        var state = try workspace()
        // A request with D-70's title but its own id has closed: D-70 stays where it was.
        let twin = InboxItem(id: "decision:example/alpha:D-71", kind: .deferredDecision, subject: "D-71",
                             title: "Choose how long receipts are kept", repository: alpha, reason: "Twin")
        let navigation = Navigation()
        navigation.open(notification: NotificationMessage.inbox(twin).destination, in: state)
        #expect(navigation.view == Navigation.questions && navigation.item == twin.id)

        // A notification posted before S-162 carries the request alone, and opens that request.
        state.inbox = InboxState()
        let legacy = Navigation()
        legacy.open(notification: .init(view: Navigation.inbox, item: stopped), in: state)
        #expect(legacy.view == Navigation.inbox && legacy.item == stopped)
        let bare = Navigation()
        bare.open(notification: .init(view: Navigation.inbox), in: state)
        #expect(bare.view == Navigation.inbox && bare.item == nil)
        let activity = Navigation()
        activity.open(notification: .init(view: Navigation.activity), in: state)
        #expect(activity.view == Navigation.activity && activity.item == nil)
    }

    @Test func aPostedNotificationCarriesItsTargetByKeyAndReadsItBack() throws {
        let entry = try #require(try workspace().inbox.entries.first { $0.id == stopped })
        let destination = NotificationMessage.inbox(entry).destination
        let info = UserNotifier.userInfo(destination)
        #expect(info["view"] == Navigation.inbox && info["item"] == stopped && info["subject"] == "beta/S-18")
        #expect(info["surface"] == "stoppedAttempt" && info["project"] == beta && info["attempt"] == stoppedAttempt)
        #expect(!info.values.contains("Tide gauge sync"), "the title never travels")
        #expect(UserNotifier.destination(info) == destination)
        // Older notifications without a target, and anything without a view.
        #expect(UserNotifier.destination(["view": "accounts"]) == .init(view: "accounts"))
        #expect(UserNotifier.destination(["view": "inbox", "item": stopped, "surface": "item"]) == .init(view: "inbox", item: stopped))
        #expect(UserNotifier.destination(["item": stopped]) == nil)
        // A destination with a target decodes from a record written before S-162.
        let old = Data(#"{"view":"inbox","item":"item:beta/S-18"}"#.utf8)
        #expect(try JSONDecoder().decode(NotificationMessage.Destination.self, from: old) == .init(view: "inbox", item: stopped))
    }

    @Test func aClickThatOpensTheClosedWindowWaitsForTheServicesFirstAnswer() async throws {
        let state = try workspace()
        let connection = FixtureConnection(state)
        let model = MenuBarModel(client: ServiceClient(connector: connection), defaultCLISearchPath: .init(folders: []))
        let integration = NotificationAppIntegration()
        var activations = 0
        integration.activate = { activations += 1 }
        #expect(model.window.lastRefresh == nil)

        // Read against the empty snapshot, the open request would look closed.
        let entry = try #require(state.inbox.entries.first { $0.id == stopped })
        await integration.open(NotificationMessage.inbox(entry).destination, model: model)
        #expect(connection.snapshotReads == 1)
        #expect(integration.navigation.view == Navigation.inbox && integration.navigation.item == stopped)
        #expect(integration.activation == 1 && activations == 1)
        #expect(integration.snapshot == model.window.snapshot)

        // Once read, a later click reads the snapshot the app already holds.
        await integration.open(NotificationMessage.runFinished(id: singleRun).destination, model: model)
        #expect(connection.snapshotReads == 1)
        #expect(integration.navigation.item == Navigation.resultKey(landedAttempt) && integration.activation == 2)
    }

    @Test func eachCapturedLandingIsWhereItsNotificationOpens() throws {
        let state = try workspace()
        let expected: [(Workspace162.Landing, String, String?)] = [
            (.request, Navigation.inbox, stopped), (.result, Navigation.projects, Navigation.resultKey(landedAttempt)),
            (.missing, Navigation.projects, "alpha/S-45"), (.run, Navigation.activity, twoAttemptRun),
            (.cooling, "accounts", nil), (.summary, Navigation.overview, nil),
        ]
        let morning = MorningSummary(since: .distantPast, cutoff: .distantPast, input: MorningSummaryInput())
        #expect(Workspace162.notification(.summary, in: state) == NotificationMessage.morningSummary(morning).destination)
        for (landing, view, item) in expected {
            let navigation = Navigation()
            navigation.open(notification: Workspace162.notification(landing, in: state), in: state)
            #expect(navigation.view == view && navigation.item == item, "\(landing)")
        }
        for menu in Menu162.allCases {
            #expect(MenuBarGlance(snapshot: menu.snapshot(state)).state == menu.expected)
        }
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func theMenusVisibleAndSpokenLabelsAreTranslated(_ language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        let english = try localisation("en")
        // Zero, one and several: every count has its own words.
        let inbox = [0, 1, 2].map { InboxStrings.count($0, bundle: bundle, locale: locale) }
        let sessions = [0, 1, 2].map { MenuBarContent.Strings.sessions($0, bundle: bundle, locale: locale) }
        for counted in [inbox, sessions] {
            #expect(Set(counted).count == 3, "\(counted)")
            #expect(counted.allSatisfy { !$0.isEmpty && !$0.contains("%") })
        }
        #expect(inbox[2].contains("2") && sessions[2].contains("2"))
        // Each state's word and the glyph's spoken name.
        let words = MenuBarIconState.allCases.map { MenuBarContent.Strings.state($0, bundle: bundle) }
        #expect(Set(words).count == MenuBarIconState.allCases.count)
        for state in MenuBarIconState.allCases {
            let spoken = MenuBarContent.Strings.glyphLabel(state, bundle: bundle)
            #expect(spoken.contains(AppIdentity.name) && spoken.contains(MenuBarContent.Strings.state(state, bundle: bundle)))
        }
        for line in [MenuBarContent.Strings.open(bundle: bundle), MenuBarContent.Strings.bestAccount(.codex, bundle: bundle),
                     MenuBarContent.Strings.bestAccount(nil, bundle: bundle)] {
            #expect(!line.isEmpty && !line.contains("menu."))
        }
        // Every notification kind has a title and a body, so each destination's notification reads.
        for kind in NotificationKind.allCases {
            let title = NotifyStrings.string("notify.title.\(kind.rawValue)", bundle: bundle)
            #expect(!title.isEmpty && title != "notify.title.\(kind.rawValue)")
            if language != "en" {
                #expect(title != NotifyStrings.string("notify.title.\(kind.rawValue)", bundle: english), "\(kind)")
            }
        }
    }
}
