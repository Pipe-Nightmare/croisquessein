import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-161.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

/// The fixture with `change` made to its JSON first.
private func workspace(_ change: (inout [String: Any]) -> Void) throws -> CroisquesseinSnapshot {
    var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: workspaceState)) as? [String: Any])
    change(&json)
    return try CroisquesseinSnapshot.decode(from: JSONSerialization.data(withJSONObject: json))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

private let utc = TimeZone(identifier: "UTC")!
private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar
}()

private let alpha = "example/alpha"
private let beta = "example/beta"
private let gamma = "example/gamma"

private func current(_ state: CroisquesseinSnapshot) -> WorkspaceStatus {
    WorkspaceStatus(host: "Studio", lastRefresh: state.now)
}

private func overview(
    _ state: CroisquesseinSnapshot, status: WorkspaceStatus? = nil, last: String? = beta, minute: Int = 8 * 60
) -> OverviewModel {
    OverviewModel(snapshot: state, status: status ?? current(state), lastProject: last, morningMinute: minute, calendar: calendar)
}

@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// S-161: Overview is the first local destination. It projects one snapshot once: the projects
/// needing attention first, running and scheduled work, the service's health, the accounts that may
/// take work, the last refresh and the morning summary. Every count opens the list holding exactly
/// what it counted, and the project last open stays marked on return.
@Suite @MainActor struct Workspace161Tests {
    // MARK: What Overview shows

    @Test func overviewShowsAttentionWorkHealthAccountsAndTheMorningSummary() throws {
        let state = try workspace()
        let model = overview(state)
        #expect(model.health == .current(at: date("2026-12-18T09:30:00Z")))
        #expect(model.requests == 3 && model.decisions == 2)
        #expect(model.running == 1 && model.scheduled == date("2026-12-18T14:00:00Z"))
        #expect(model.ready == 5)
        #expect(model.available == 1 && model.accounts == 2 && model.unread == 0, "codex is cooling")
        #expect(!model.isCleanIdle)

        // Exceptions first, the heaviest first; the quiet project after them.
        #expect(model.projects.map(\.repository) == [beta, alpha, gamma])
        #expect(model.exceptions.map(\.repository) == [beta, alpha] && model.quiet.map(\.repository) == [gamma])
        let betaRow = try #require(model.projects.first)
        #expect(betaRow.requests == 2 && betaRow.total == 4 && betaRow.ready == 1 && betaRow.isLast)
        #expect(betaRow.held == [.init(state: .waitingOnDecision, count: 1), .init(state: .waitingOnItem, count: 2)])
        let alphaRow = model.projects[1]
        #expect(alphaRow.requests == 1 && alphaRow.held == [.init(state: .waitingOnDecision, count: 1)] && !alphaRow.isLast)
        #expect(model.projects[2].ready == 2 && !model.projects[2].needsAttention)

        // The morning summary covers the day to 08:00, from the same records.
        let summary = try #require(model.summary)
        #expect(summary.since == date("2026-12-17T08:00:00Z") && summary.cutoff == date("2026-12-18T08:00:00Z"))
        #expect(summary.landed == [MorningSummary.Item(id: "B-25", repository: beta)])
        #expect(summary.parked.map(\.item.id) == ["S-36", "S-18"])
        #expect(summary.parked.map(\.reason) == ["parked by hand: waits for the new icon set", "token rule: 2,000,000 tokens in 20 minutes"])
        #expect(summary.inboxCount == 3)
        #expect(summary.coolingUntil == [.codex: date("2026-12-18T14:00:00Z")])
        #expect(summary.tokens == [.codex: 48_200], "the session that ended before the period is left out")
    }

    @Test func oneDecisionSharedWithTheInboxCountsOnce() throws {
        // The fixture lists D-70 twice in the Inbox and both decisions in the decisions read too.
        let state = try workspace()
        #expect(overview(state).requests == 3 && overview(state).decisions == 2)
        // A decision only the decisions read lists is still one decision, not none.
        let unlisted = try workspace { json in
            var inbox = json["inbox"] as! [String: Any]
            inbox["entries"] = (inbox["entries"] as! [[String: Any]]).filter { $0["id"] as? String != "decision:example/beta:D-04" }
            json["inbox"] = inbox
        }
        #expect(overview(unlisted).decisions == 2 && overview(unlisted).requests == 2)
        // One only the Inbox lists counts once as well.
        let unread = try workspace { json in
            var queue = json["queue"] as! [String: Any]
            queue["decisions"] = []
            json["queue"] = queue
        }
        #expect(overview(unread).decisions == 2)
        // The project's own count agrees with the total: each request belongs to one project.
        #expect(overview(state).projects.map(\.requests).reduce(0, +) == overview(state).requests)
    }

    // MARK: Every count opens its exact list

    @Test func eachHeldCountOpensProjectsFilteredToExactlyThoseRows() throws {
        let state = try workspace()
        let model = overview(state)
        let navigation = Navigation()
        // A search and filter left on beta do not survive opening a count: the list is exactly the count.
        navigation.open(project: beta)
        navigation.search = "harbour"
        navigation.filter(.lane, "CHART")
        navigation.open(project: alpha)
        navigation.sort = WorkSort(.title)
        for project in model.exceptions {
            for held in project.held {
                OverviewModel.open(.list(project: project.repository, state: held.state), in: navigation)
                #expect(navigation.view == Navigation.projects && navigation.project == project.repository)
                let shown = ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query).shown
                #expect(shown.count == held.count, "\(project.repository) \(held.state)")
                #expect(shown.allSatisfy { $0.status == held.state && $0.repository == project.repository })
                #expect(!navigation.showsResults)
            }
        }
        // The project's sort stays; only the search and filters give way.
        OverviewModel.open(.list(project: alpha, state: nil), in: navigation)
        #expect(navigation.sort == WorkSort(.title) && navigation.query.filters.isEmpty && navigation.search.isEmpty)
        #expect(ProjectsListModel(snapshot: state, project: alpha, query: navigation.query).shown.count == model.projects[1].total)

        // Ready, across every project.
        OverviewModel.open(.list(project: nil, state: .eligible), in: navigation)
        #expect(navigation.project == nil)
        #expect(ProjectsListModel(snapshot: state, query: navigation.query).shown.count == model.ready)
    }

    @Test func eachSummaryCountAndExceptionOpensItsRecord() throws {
        let state = try workspace()
        let model = overview(state)
        let navigation = Navigation()

        OverviewModel.open(.inbox, in: navigation)
        #expect(navigation.view == Navigation.inbox && InboxViewModel(snapshot: state).count == model.requests)
        OverviewModel.open(.decisions, in: navigation)
        #expect(navigation.view == Navigation.questions)
        OverviewModel.open(.sessions, in: navigation)
        #expect(navigation.view == Navigation.sessions)
        OverviewModel.open(.accounts, in: navigation)
        #expect(navigation.view == "accounts")
        OverviewModel.open(.project(gamma), in: navigation)
        #expect(navigation.view == Navigation.projects && navigation.project == gamma)

        // The summary's lines, in the notification's order, each with what it opens.
        let lines = model.summaryLines
        let parked = try #require(model.summary?.parked)
        #expect(lines.map(\.line) == [
            .landed(1), .landedItem(.init(id: "B-25", repository: beta)),
            .parked(2), .parkedItem(parked[0]), .parkedItem(parked[1]),
            .inbox(3), .tokens(.claudeCode, 0), .reset(.codex, date("2026-12-18T14:00:00Z")), .tokens(.codex, 48_200),
        ])
        #expect(lines.map(\.link) == [
            nil, .result(execution: "00000000-0000-4000-8000-000000001611", project: beta),
            nil, .history(item: "S-36"), .result(execution: "00000000-0000-4000-8000-000000001612", project: beta),
            .inbox, nil, .accounts, nil,
        ])
        // A landed item opens its stored attempt in Results; a park with no attempt, its history.
        OverviewModel.open(.result(execution: "00000000-0000-4000-8000-000000001611", project: beta), in: navigation)
        #expect(navigation.view == Navigation.projects && navigation.project == beta && navigation.showsResults)
        #expect(Navigation.execution(in: navigation.item) == "00000000-0000-4000-8000-000000001611")
        OverviewModel.open(.history(item: "S-36"), in: navigation)
        #expect(navigation.view == Navigation.activity && Navigation.historyItem(in: navigation.item) == "S-36")
        // Outside a window nothing opens.
        OverviewModel.open(.inbox, in: nil)
    }

    // MARK: Returning

    @Test func returningToOverviewKeepsTheLastProjectMarkedAndContinuesThereInPlace() throws {
        let state = try workspace()
        let store = MemoryStore()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: store)
        navigation.show(Navigation.overview)
        #expect(navigation.lastProject == nil)
        let marked = overview(state, last: navigation.lastProject).projects.filter(\.isLast)
        #expect(marked.isEmpty)

        // Open beta's blocked rows from Overview, pick one, then go elsewhere and come back.
        OverviewModel.open(.list(project: beta, state: .waitingOnItem), in: navigation)
        navigation.item = "beta/B-26"
        navigation.sidebarTag = "accounts"
        navigation.sidebarTag = Navigation.overview
        #expect(navigation.view == Navigation.overview && navigation.lastProject == beta)
        let model = overview(state, last: navigation.lastProject)
        #expect(model.projects.first { $0.isLast }?.repository == beta)
        #expect(store.hosts["Studio"]?.project == beta, "kept per host")

        // Continue returns to beta at its place: the filter and row it was left with.
        OverviewModel.open(.project(beta), in: navigation)
        #expect(navigation.view == Navigation.projects && navigation.item == "beta/B-26")
        #expect(navigation.query.filters.state == .waitingOnItem)

        // A relaunch on the same host still marks it.
        let relaunched = Navigation()
        relaunched.attach(host: "Studio", store: store)
        #expect(relaunched.lastProject == beta)
    }

    // MARK: Health

    @Test func cleanIdleAMissingServiceAndAStaleReadingAreDistinct() throws {
        let state = try workspace()
        let idle = Workspace161.idle(state)
        let now = try #require(state.now)
        let clean = overview(idle)
        #expect(clean.isCleanIdle && clean.health == .current(at: now))
        #expect(clean.requests == 0 && clean.running == 0 && clean.scheduled == nil && clean.exceptions.isEmpty)

        let stale = overview(idle, status: WorkspaceStatus(host: "Studio", lastRefresh: now, failure: "interrupted"))
        #expect(stale.health == .stale(since: now) && !stale.isCleanIdle)
        let missing = overview(idle, status: WorkspaceStatus(host: "Studio", lastRefresh: nil, failure: "no answer"))
        #expect(missing.health == .missing && !missing.isCleanIdle)
        let unasked = overview(idle, status: WorkspaceStatus(host: "Studio", lastRefresh: nil))
        #expect(unasked.health == .missing)
        // A capture with no status reads at the snapshot's moment, or as missing with none.
        #expect(OverviewModel(snapshot: idle, status: nil).health == .current(at: now))
        #expect(OverviewModel(snapshot: .empty, status: nil).health == .missing)
        // Work in hand is not idle even on a current reading.
        #expect(!overview(state).isCleanIdle)

        let en = try localisation("en")
        let locale = Locale(identifier: "en_GB")
        let words = [clean.health, stale.health, missing.health].map {
            OverviewStrings.health($0, bundle: en, locale: locale, timeZone: utc)
        }
        #expect(words[0].hasPrefix("Up to date at ") && words[0].hasSuffix("9:30"))
        #expect(words[1].hasPrefix("Last refresh failed; showing what was read at ") && words[1].hasSuffix("9:30"))
        #expect(words[2] == "Background service not reached yet")
    }

    @Test func accountsWithNoReadingAreUnknownAndPausedOnesAreNotAvailable() throws {
        let unread = try workspace { json in
            var ledger = json["ledger"] as! [String: Any]
            ledger["accounts"] = (ledger["accounts"] as! [[String: Any]]).filter { $0["provider"] as? String != "codex" }
            json["ledger"] = ledger
        }
        let model = overview(unread)
        #expect(model.unread == 1 && model.available == 1 && model.accounts == 2)
        let paused = try workspace { json in
            json["accounts"] = ["accounts": [["provider": "claude-code", "paused": true], ["provider": "codex", "paused": false]],
                                "store": ["open": [String: Any]()]]
        }
        #expect(overview(paused).available == 0)
    }
    /// B-41: an account whose setup check has not passed is not available, as the Accounts card
    /// and the chooser already say (S-177), even when it is not paused and its usage allows work.
    @Test func anAccountWhoseSetupCheckFailedIsNotAvailable() throws {
        var failed = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-171.json")))
        let tool = try #require(failed.config.tools.firstIndex { $0.provider == .codex })
        failed.config.tools[tool].status = .unconfigured
        let model = overview(failed)
        #expect(model.available == 0 && model.accounts == 2 && model.unread == 0)
        let english = try localisation("en")
        #expect(OverviewStrings.accounts(model.available, of: model.accounts, bundle: english, locale: Locale(identifier: "en"))
                == "Accounts available: 0 of 2")
    }

    // MARK: Summary period

    @Test func summaryFiguresMatchTheSameSnapshotAndPeriod() throws {
        let state = try workspace()
        let model = overview(state)
        let summary = try #require(model.summary)
        // The summary's Inbox figure is Overview's own.
        #expect(summary.inboxCount == model.requests)
        // The morning summary notification opens Overview, where the same summary is shown.
        #expect(NotificationMessage.morningSummary(summary).destination.view == Navigation.overview)
        // An attempt after the cutoff waits for tomorrow's summary; a later time takes it in.
        #expect(!summary.landed.contains { $0.id == "S-39" })
        let nine = try #require(overview(state, minute: 9 * 60).summary)
        #expect(nine.cutoff == date("2026-12-18T09:00:00Z") && nine.landed.map(\.id) == ["B-25", "S-39"])
        // Before today's time, the summary is yesterday's.
        let ten = try #require(overview(state, minute: 10 * 60).summary)
        #expect(ten.cutoff == date("2026-12-17T10:00:00Z") && ten.since == date("2026-12-16T10:00:00Z"))
        #expect(ten.landed.map(\.id) == ["S-37"])
        // History that cannot be read gives no summary rather than one of zeros; nor does a bad time.
        let failed = try workspace { json in json["results"] = ["results": [], "failure": "database is locked"] }
        #expect(overview(failed).summary == nil && overview(failed).summaryLines.isEmpty)
        let none = try workspace { json in json["results"] = nil }
        #expect(overview(none).summary == nil)
        #expect(overview(state, minute: 1440).summary == nil)
        #expect(OverviewModel(snapshot: .empty, status: nil).summary == nil)

        // Overview draws the notification's own copy, line for line.
        let en = try localisation("en")
        let locale = Locale(identifier: "en_GB")
        let body = MorningSummaryText.body(summary, bundle: en, locale: locale, timeZone: utc)
        #expect(body == model.summaryLines.map { MorningSummaryText.text($0.line, bundle: en, locale: locale, timeZone: utc) }
            .joined(separator: "\n"))
        #expect(body.hasPrefix("1 item landed\nexample/beta/B-25\n2 items parked\nexample/alpha/S-36: parked by hand"))
        #expect(OverviewStrings.period(summary, bundle: en, locale: locale, timeZone: utc) == "17 Dec at 08:00 to 18 Dec at 08:00"
            || OverviewStrings.period(summary, bundle: en, locale: locale, timeZone: utc) == "17 Dec, 08:00 to 18 Dec, 08:00")
        // A quiet day says so first.
        let quiet = try #require(overview(Workspace161.idle(try workspace { json in
            json["results"] = ["results": []]
            json["decisions"] = ["decisions": []]
            json["sessions"] = ["sessions": []]
        }), minute: 8 * 60).summary)
        #expect(MorningSummaryText.lines(quiet).first == .quiet)
        #expect(MorningSummaryText.text(.quiet, bundle: en) == "No work was recorded in this period.")
    }

    // MARK: The sidebar and the window

    @Test func overviewLeadsTheLocalSidebarAndFollowsTheSummaryTime() async throws {
        let workspace = try #require(ViewCatalog.sidebarSections.first)
        #expect(workspace.group == .workspace)
        #expect(workspace.entries.map(\.name) == [Navigation.overview, Navigation.projects, Navigation.sessions])
        let entry = try #require(ViewCatalog.entry(named: Navigation.overview))
        guard case .sidebar(let title, let symbol) = entry.placement else {
            Issue.record("Overview is not in the sidebar")
            return
        }
        #expect(title() == OverviewStrings.text("workspace.overview.title") && symbol == "square.grid.2x2")

        // The window takes the morning summary time from Settings → Notifications.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-161-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let menu = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        #expect(menu.window.morningSummaryMinute == NotificationSettings.defaultMorningSummaryMinute)
        await menu.setNotificationSettings(NotificationSettings(morningSummaryMinute: 7 * 60 + 15)).value
        #expect(menu.window.morningSummaryMinute == 7 * 60 + 15)
        let relaunched = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await relaunched.reload()
        #expect(relaunched.window.morningSummaryMinute == 7 * 60 + 15)
    }

    @Test func everyDesignedStateDrawsInBothAppearances() throws {
        let state = try workspace()
        let size = CGSize(width: 1280, height: 1100)
        var drawn: [CaptureBitmap] = []
        for name in ["workspace-161", "workspace-161-stale", "workspace-161-missing", "workspace-161-idle", "workspace-161-blocked"] {
            let light = try #require(Capture.render(view: name, snapshot: state, appearance: .light, size: size), "\(name)")
            let dark = try #require(Capture.render(view: name, snapshot: state, appearance: .dark, size: size), "\(name)")
            #expect(light != dark, "\(name)")
            drawn.append(light)
        }
        for index in drawn.indices.dropFirst() { #expect(drawn[index] != drawn[0]) }
        // The bare destination draws too, with no window around it.
        #expect(Capture.render(view: Navigation.overview, snapshot: state, appearance: .light, size: size) != nil)
    }

    // MARK: Labels

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyLabelReadsInEachLanguageWithZeroOneAndMany(language: String) throws {
        let bundle = try localisation(language)
        let board = try boardLocalisation(language)
        let locale = Locale(identifier: language)
        for key in OverviewStrings.keys {
            let text = OverviewStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && text != key, "\(language) \(key)")
        }
        let counted: [(Int) -> String] = [
            { OverviewStrings.requests($0, bundle: bundle, locale: locale) },
            { OverviewStrings.decisions($0, bundle: bundle, locale: locale) },
            { OverviewStrings.running($0, bundle: bundle, locale: locale) },
            { OverviewStrings.unread($0, bundle: bundle, locale: locale) },
            { OverviewStrings.projectRequests($0, bundle: bundle, locale: locale) },
        ]
        for label in counted {
            let zero = label(0), one = label(1), many = label(3)
            #expect(!zero.contains("%") && !one.contains("%") && !many.contains("%"), "\(language) \(many)")
            #expect(!zero.contains("0") && one.contains("1") && many.contains("3"), "\(language): \(zero) / \(one) / \(many)")
            #expect(Set([zero, one, many]).count == 3)
        }
        let accounts = OverviewStrings.accounts(1, of: 2, bundle: bundle, locale: locale)
        #expect(accounts.contains("1") && accounts.contains("2") && !accounts.contains("%"))
        let held = OverviewStrings.held(.init(state: .waitingOnItem, count: 2), bundle: bundle, boardBundle: board, locale: locale)
        #expect(held.contains("2") && held.contains(BoardStatus.waitingOnItem.word(bundle: board)))
        #expect(OverviewStrings.openProject("beta", bundle: bundle).contains("beta"))
        #expect(OverviewStrings.continueIn("beta", bundle: bundle).contains("beta"))
        let scheduled = OverviewStrings.scheduled(date("2026-12-18T14:00:00Z"), bundle: bundle, locale: locale, timeZone: utc)
        #expect(scheduled.contains("18") && !scheduled.contains("%") && scheduled != OverviewStrings.scheduled(nil, bundle: bundle))
        #expect(OverviewStrings.scheduled(nil, bundle: bundle) == OverviewStrings.text("workspace.overview.scheduled.none", bundle: bundle))
        for health in [OverviewModel.Health.missing, .stale(since: date("2026-12-18T09:27:00Z")), .current(at: date("2026-12-18T09:30:00Z"))] {
            let text = OverviewStrings.health(health, bundle: bundle, locale: locale, timeZone: utc)
            #expect(!text.contains("%"), "\(language) \(text)")
        }
        let summary = try #require(overview(try workspace()).summary)
        let period = OverviewStrings.period(summary, bundle: bundle, locale: locale, timeZone: utc)
        #expect(!period.contains("%") && period.contains("17") && period.contains("18"))
        // The sidebar's spoken name is the visible one.
        #expect(SidebarGroup.workspace.title(bundle: bundle) != "workspace.group.workspace")

        if language == "en" {
            #expect([0, 1, 3].map { OverviewStrings.requests($0, bundle: bundle, locale: locale) }
                == ["Nothing needs you", "1 request needs you", "3 requests need you"])
            #expect([0, 1, 3].map { OverviewStrings.decisions($0, bundle: bundle, locale: locale) }
                == ["No open decisions", "1 open decision", "3 open decisions"])
            #expect([0, 1, 3].map { OverviewStrings.running($0, bundle: bundle, locale: locale) }
                == ["Nothing running", "1 session running", "3 sessions running"])
            #expect(accounts == "Accounts available: 1 of 2")
            #expect(held == "Waiting on an item: 2" || held.hasSuffix(": 2"))
            #expect(OverviewStrings.text("workspace.overview.title", bundle: bundle) == "Overview")
        }
    }
}
