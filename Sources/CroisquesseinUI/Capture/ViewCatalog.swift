import CroisquesseinKit
import SwiftUI

/// One view the capture tool can draw, by name, from a snapshot.
public struct CatalogEntry: Identifiable {
    /// Where the view appears besides the capture tool.
    public enum Placement {
        /// Only in captures: a specimen, or a whole window drawn in plain stacks.
        case captureOnly
        /// Also in the main window's sidebar, with its title and SF Symbol.
        case sidebar(title: () -> String, symbol: String)
    }

    /// The `--view` name, which is also the capture's file name: lower case, hyphenated.
    public let name: String
    public let placement: Placement
    /// Builds the view from a snapshot. Captures call it with the state file's snapshot.
    public let makeView: @MainActor (CroisquesseinSnapshot) -> AnyView
    /// The count a sidebar destination shows beside its title (S-142), or nil for none. Zero shows
    /// nothing.
    public let badge: (@MainActor (CroisquesseinSnapshot) -> Int)?

    public var id: String { name }

    public init<V: View>(
        _ name: String, placement: Placement = .captureOnly,
        badge: (@MainActor (CroisquesseinSnapshot) -> Int)? = nil,
        view: @escaping @MainActor (CroisquesseinSnapshot) -> V
    ) {
        self.name = name
        self.placement = placement
        self.badge = badge
        self.makeView = { AnyView(view($0)) }
    }
}

/// Every view the capture tool knows, and the main views the window's sidebar lists.
///
/// A hub file (LANES.md): a slice registers its view with one `CatalogEntry` line in `entries`.
@MainActor
public enum ViewCatalog {
    public static var entries: [CatalogEntry] {
        [
            CatalogEntry("remote-board") { RemoteBoardPanel.capture($0, stale: false) },
            CatalogEntry("remote-board-stale") { RemoteBoardPanel.capture($0, stale: true) },
            CatalogEntry("remote-sessions") { RemoteBoardPanel.capture($0, stale: false, pane: .sessions) },
            CatalogEntry("remote-sessions-stale") { RemoteBoardPanel.capture($0, stale: true, pane: .sessions) },
            CatalogEntry("remote-accounts") { RemoteBoardPanel.capture($0, stale: false, pane: .accounts) },
            CatalogEntry("remote-accounts-stale") { RemoteBoardPanel.capture($0, stale: true, pane: .accounts) },
            CatalogEntry("remote-dispatch") { _ in RemoteBoardPanel.dispatchCapture(nil) },
            CatalogEntry("remote-dispatch-offline") { _ in RemoteBoardPanel.dispatchCapture(nil, stale: true) },
            CatalogEntry("remote-dispatch-pending") { _ in RemoteBoardPanel.dispatchCapture(.pending) },
            CatalogEntry("remote-dispatch-started") { _ in RemoteBoardPanel.dispatchCapture(DispatchFixture.started) },
            CatalogEntry("remote-dispatch-refused") { _ in RemoteBoardPanel.dispatchCapture(.refused(.alreadyStarted)) },
            CatalogEntry("remote-dispatch-waiting") { _ in RemoteBoardPanel.dispatchCapture(.waiting(.noAccount)) },
            CatalogEntry("remote-dispatch-canary") { _ in RemoteBoardPanel.dispatchCapture(DispatchFixture.canaryWait) },
            CatalogEntry("remote-dispatch-unknown") { _ in RemoteBoardPanel.dispatchCapture(.unknown) },
            CatalogEntry("remote-dispatch-long") { _ in RemoteBoardPanel.longDispatchCapture() },
            CatalogEntry("pad-dispatch") { _ in PadDispatchCapture(outcome: nil) },
            CatalogEntry("pad-dispatch-pending") { _ in PadDispatchCapture(outcome: .pending) },
            CatalogEntry("pad-dispatch-started") { _ in PadDispatchCapture(outcome: DispatchFixture.started) },
            CatalogEntry("pad-dispatch-refused") { _ in PadDispatchCapture(outcome: .refused(.alreadyStarted)) },
            CatalogEntry("pad-dispatch-canary") { _ in PadDispatchCapture(outcome: DispatchFixture.canaryWait) },
            CatalogEntry("pad-dispatch-unknown") { _ in PadDispatchCapture(outcome: .unknown) },
            CatalogEntry("remote-follow-pending") { _ in RemoteBoardPanel.followCapture(.landing) },
            CatalogEntry("remote-follow-confirmed") { _ in RemoteBoardPanel.followCapture(.confirmed) },
            CatalogEntry("pad-follow-pending") { _ in PadFollowCapture(state: .landing) },
            CatalogEntry("pad-follow-confirmed") { _ in PadFollowCapture(state: .confirmed) },
            CatalogEntry("remote-host") { _ in HostPanel(preview: true) },
            CatalogEntry("remote-setup") { _ in RemoteScene(model: RemoteMode()) },
            CatalogEntry("remote-connected") { snapshot in
                RemoteScene(model: RemoteMode(status: .connected, host: "Studio", updated: snapshot.now ?? Date(timeIntervalSince1970: 1797177600)))
            },
            CatalogEntry("remote-refused") { _ in RemoteScene(model: RemoteMode(status: .refused)) },
            CatalogEntry("remote-incompatible") { _ in RemoteScene(model: RemoteMode(status: .incompatible)) },
            CatalogEntry("pull-request-settings") { _ in PullRequestSettingsSection.capture },
            CatalogEntry("worker-policy") { _ in WorkerPolicySection.capture(.configured) },
            CatalogEntry("worker-policy-missing") { _ in WorkerPolicySection.capture(.missing) },
            CatalogEntry("worker-policy-warning") { _ in WorkerPolicySection.capture(.warning) },
            CatalogEntry("worker-policy-excluded") { _ in WorkerPolicySection.capture(.excluded) },
            CatalogEntry("notification-settings") { _ in NotificationSettingsCapture(settings: .init()) },
            CatalogEntry("notification-quiet-hours") { _ in
                NotificationSettingsCapture(settings: .init(quietHoursEnabled: true, allowedDuringQuietHours: [.allAccountsCooling]))
            },
            CatalogEntry("empty") { MainWindow.CaptureBody(snapshot: $0) },
            CatalogEntry("specimen") { _ in Specimen() },
            CatalogEntry("motion") { _ in MotionSpecimen() },
            // S-161: the first local destination, exceptions first; every count opens its list.
            CatalogEntry(Navigation.overview, placement: .sidebar(
                title: { OverviewStrings.text("workspace.overview.title") }, symbol: "square.grid.2x2")) {
                OverviewView(snapshot: $0)
            },
            // S-161 over Tests/Fixtures/state/workspace-161.json (capture at 1280x1100): Overview with
            // two projects needing attention, the heaviest first, beta last opened, a run and a
            // schedule, one account cooling and the morning summary; the same reading gone stale;
            // the service never reached; clean idle; and Projects opened from beta's blocked count.
            CatalogEntry("workspace-161") { Workspace161.overview($0, .attention) },
            CatalogEntry("workspace-161-stale") { Workspace161.overview($0, .stale) },
            CatalogEntry("workspace-161-missing") { Workspace161.overview($0, .missing) },
            CatalogEntry("workspace-161-idle") { Workspace161.overview($0, .idle) },
            CatalogEntry("workspace-161-blocked") { Workspace161.blocked($0) },
            // S-162 over Tests/Fixtures/state/workspace-162.json: the menu in each state it keeps
            // (capture at 520x720), then the window (capture at 1280x1000) where each notification
            // lands with it closed: an open request, closed work's saved result, closed work with
            // nothing saved, a finished run's activity, cooling and the morning summary.
            CatalogEntry("workspace-162") { Workspace162.menu($0, .attention) },
            CatalogEntry("workspace-162-running") { Workspace162.menu($0, .running) },
            CatalogEntry("workspace-162-cooling") { Workspace162.menu($0, .cooling) },
            CatalogEntry("workspace-162-idle") { Workspace162.menu($0, .idle) },
            CatalogEntry("workspace-162-request") { Workspace162.landing($0, .request) },
            CatalogEntry("workspace-162-result") { Workspace162.landing($0, .result) },
            CatalogEntry("workspace-162-missing") { Workspace162.landing($0, .missing) },
            CatalogEntry("workspace-162-run") { Workspace162.landing($0, .run) },
            CatalogEntry("workspace-162-accounts") { Workspace162.landing($0, .cooling) },
            CatalogEntry("workspace-162-summary") { Workspace162.landing($0, .summary) },
            // S-163 over Tests/Fixtures/state/workspace-163.json: the narrow journey (capture at 700x640)
            // from a blocked row on the queue's second page through its prerequisite in another
            // project, that row's two unavailable accounts, a closed prerequisite's saved result,
            // and Back to the list on the same page with the row selected; the same blocked row
            // after a failed read beside a long urgent title; and an opened release drawn a page at
            // a time (capture at 1180x900).
            CatalogEntry("workspace-163") { Workspace163.narrow($0, .blocked) },
            CatalogEntry("workspace-163-traced") { Workspace163.narrow($0, .traced) },
            CatalogEntry("workspace-163-saved") { Workspace163.narrow($0, .saved) },
            CatalogEntry("workspace-163-result") { Workspace163.narrow($0, .result) },
            CatalogEntry("workspace-163-list") { Workspace163.narrow($0, .list) },
            CatalogEntry("workspace-163-stale") { Workspace163.narrow($0, .stale) },
            CatalogEntry("workspace-163-release") { Workspace163.release($0) },
            // S-167 over Tests/Fixtures/state/workspace-131.json: beta's B-26 opened by a link while the
            // all-projects search for S-13 leaves it out of the list, so its note says so and offers
            // the clearing action. Its hidden and per-tab prompts reuse workspace-132, -135, -136 and
            // -137 with `--focus` on a row those views do not show.
            CatalogEntry("polish-167") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle,
                                            memory: .capture132(ProjectPlace(selection: "beta/B-26", search: "S-13")))
                    .environment(\.captureLinked, true)
            },
            // S-168 over workspace-132.json: two projects' B-26 searched outside the Waiting filter,
            // each with its own Show and Search all states; over polish-168.json alpha's B-26 waits,
            // so only beta's is hidden and the callout offers Show it.
            CatalogEntry("polish-168") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, memory: .capture132(
                    ProjectPlace(filters: ["state=waitingOnItem"], selection: "alpha/S-132", search: "B-26")))
            },
            // S-169 over workspace-134.json: beta's B-26 followed from alpha's S-139, whose project has
            // its own B-26. The inspector leads with beta, names the alpha origin and both returns, and
            // each review names its project. Over polish-169.json a refresh has dropped beta's B-26,
            // which stays named, with no review in its place.
            CatalogEntry("polish-169") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, memory: .capture132(
                    ProjectPlace(selection: "alpha/S-139"), project: "example/alpha"))
                    .environment(\.captureTrace, "beta/B-26")
            },
            // S-170 over polish-170.json: alpha's S-204, which has only its title, waits on beta's held
            // S-202 while alpha shows its own S-202. Next names beta first, above one title-only notice.
            CatalogEntry("polish-170") { workspace133($0, selection: "alpha/S-204") },
            // S-178 over polish-178.json: alpha's S-123 held on its first attempt, opened by a link,
            // inside its item's group under the later landing, with the attempt's evidence open.
            CatalogEntry("polish-178") {
                workspace137($0, selection: result137(5))
                    .environment(\.captureLinked, true)
                    .environment(\.captureEvidence, true)
            },
            // S-182 over polish-182.json: beta's S-50 waiting 4 minutes for UI access, its earlier Claude
            // Code session opened by a link to that attempt, so its output shows under its hand-off reason.
            CatalogEntry("polish-182") {
                workspace147($0, .focus(Navigation.resultKey("00000000-0000-4000-8000-000000000450")))
            },
            // S-175 over workspace-155.json: Configuration opened from Settings on example/gamma's checkout
            // with "gamma" searched, so that field is ringed among the matches under Back to Settings; over
            // polish-175.json that project has gone, so the notice names it and the search finds nothing.
            CatalogEntry("polish-175") { Polish175.configuration($0) },
            // S-174 over polish-174.json: the window as it opens once the service has answered that no
            // queue command is set, on Overview with Connect a project. Over workspace-130.json the same
            // launch lands on Overview with its data; a variant whose command is set and not read yet
            // shows progress, and a state with no `now`, as empty.json, is a service that never answered.
            CatalogEntry("polish-174") { MainWindow.launchCapture($0) },
            // S-176 over workspace-155.json: Codex's fast model changed to Sparrow in a draft, reviewed old
            // and new beside each provider's default and fast settings; over polish-176.json Codex has no
            // default model, so Save waits for one, and Claude Code's fast settings are inherited.
            CatalogEntry("polish-176") { WorkerPolicySection.compareCapture($0) },
            // S-177 over polish-177.json: Claude Code paused at zero use, its headline leading with the
            // pause and Resume, and Codex free with no usage read, available with its usage unknown.
            // workspace-152-ready shows a timed wait (Codex cooling) and workspace-152 two blockers.
            CatalogEntry("polish-177") { AccountsView(snapshot: $0) },
            // S-171 over polish-171.json: alpha's urgent defect B-26, first in the queue, names its missing
            // prompt with Set up prompt above its details, and Work this item drops to a secondary action.
            CatalogEntry("polish-171") { workspace133($0, selection: "alpha/B-26") },
            // S-188 over recovery-188.json: Claude Code paused and Codex's setup check failed, so the review of
            // alpha's B-26 says no account can take work, with each card's reason and its route; over
            // polish-171.json Codex is restored: one account has room and B-26 still cannot start.
            CatalogEntry("recovery-188") { DispatchReviewView.capture($0, key: "alpha/B-26") },
            // S-189 over recovery-189.json: alpha's S-171 was reviewed while it could start, then a refresh
            // showed its pull request awaiting review: the review says it expired, that nothing was sent to it
            // or to beta's S-171, and Start is off.
            CatalogEntry("recovery-189") { DispatchReviewView.expiredCapture($0, key: "alpha/S-171") },
            // S-192 over recovery-192.json: alpha open with nine short ordinary rows and nothing selected; at
            // 900 × 450 three rows show together under the header's alpha and Work alpha, above the pager.
            CatalogEntry("recovery-192") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle,
                                            memory: .capture132(ProjectPlace(), project: "example/alpha"))
            },
            // S-194 over recovery-194.json: Decisions on beta's D-04, the second project's D-04, which takes a
            // written ruling; D-09, whose record the source no longer lists, with its attempt to review; D-08,
            // whose options could not be read; and beta's D-04 after its reply was lost.
            CatalogEntry("recovery-194") { recovery194($0, question: "decision:example/beta:D-04") },
            CatalogEntry("recovery-194-missing") { recovery194($0, question: "decision:example/beta:D-09") },
            CatalogEntry("recovery-194-unreadable") { recovery194($0, question: "decision:example/beta:D-08") },
            CatalogEntry("recovery-194-unconfirmed") {
                recovery194($0, question: "decision:example/beta:D-04", status: .uncertain("timed out"))
            },
            // S-193 over recovery-193.json: alpha's queue filtered to WORKSPACE and searched to S-140, which
            // is selected. Run setup says Work lane reviews all 3 of the lane's items at most 1 item, and
            // Work this item starts only S-140; the confirmation of a one-item run names the lane, 2 that
            // can start and 1 waiting; once the lane filter is cleared the same review says the open
            // selection is now the project, nothing was sent, and S-140 stays selected.
            CatalogEntry("recovery-193-setup") { recovery193($0, .setup) },
            CatalogEntry("recovery-193") { recovery193($0, .review) },
            CatalogEntry("recovery-193-moved") { recovery193($0, .moved) },
            // S-195 over recovery-195.json: no active work, so Sessions lists its three latest attempts, each
            // naming its number and title over its project: alpha's and beta's S-50 and beta's two attempts.
            // Returned from beta's second attempt's result, that row is ringed.
            CatalogEntry("recovery-195") { MainWindow.workspaceCapture($0, selection: Navigation.sessions, run: .idle) },
            CatalogEntry("recovery-195-returned") {
                MainWindow.workspaceCapture($0, selection: Navigation.sessions, run: .idle)
                    .environment(\.navigation, Navigation(
                        view: Navigation.sessions, item: Navigation.recentKey("00000000-0000-4000-8000-000000000451")))
            },
            // S-196 over recovery-196.json: polish-181's Inbox after alpha/S-23's saved result was opened
            // and its request answered meanwhile; Back to Inbox says it has gone and selects no neighbour.
            CatalogEntry("recovery-196") { MainWindow.workspaceCapture($0, selection: Navigation.inbox, run: .idle)
                .environment(\.navigation, Navigation.recovery196()) },
            // S-197 over recovery-197.json: a search for B-26 keeps both projects' items, and the second's review
            // says its tap sent nothing because the item changed on the Studio between press and release.
            CatalogEntry("recovery-197") { Recovery197.mac($0) },
            // S-172 over polish-172.json: alpha's WORKSPACE lane reviewed for 3 items, its summary naming
            // the lane beside 1 can start and 1 waiting, S-140 starting on Codex and the 4 rows left out
            // folded; the same review unfolded; out of date once a refresh dropped S-141; and the
            // queue searched to S-140 in that lane, warning that a run covers both rows.
            CatalogEntry("polish-172") { polish172($0, .folded) },
            CatalogEntry("polish-172-open") { polish172($0, .open) },
            CatalogEntry("polish-172-stale") { polish172($0, .stale) },
            CatalogEntry("polish-172-list") { polish172($0, .list) },
            // S-184 over polish-184.json, where no project declares lanes: Lanes in all projects with the
            // tab's summary, Ungrouped work and one explanation with its settings link; alpha's HISTORY
            // lane opened at its 1 Held item; Roadmap's summary, beta's history unknown and its
            // unversioned work in no release; alpha's partial v1.5.0 opened, its denominator a lower bound.
            CatalogEntry("polish-184") { polish184($0, .lanes) },
            CatalogEntry("polish-184-lane") { polish184($0, .lane) },
            CatalogEntry("polish-184-roadmap") { polish184($0, .roadmap) },
            CatalogEntry("polish-184-release") { polish184($0, .release) },
            // S-185 over polish-185.json, workspace-161 with D-04 no longer asked and gamma's S-8 in a
            // reported landing: Overview with 1 question for you apart from 2 items waiting on
            // decisions, one of which has no question; the same with no questions left; and the
            // blocked list it opens, with Back to Overview.
            CatalogEntry("polish-185") { polish185($0, .overview) },
            CatalogEntry("polish-185-none") { polish185($0, .none) },
            CatalogEntry("polish-185-list") { polish185($0, .list) },
            CatalogEntry("projects", placement: .sidebar(title: { WorkspaceStrings.text("workspace.projects") },
                                                         symbol: "folder")) { ProjectsView(snapshot: $0) },
            // The column board keeps its capture name; its items now open in Projects (S-130).
            CatalogEntry("board") { BoardView(snapshot: $0) },
            CatalogEntry("workspace-130") { MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle) },
            CatalogEntry("workspace-130-scheduled") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .scheduled)
            },
            CatalogEntry("workspace-130-running") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .running)
            },
            CatalogEntry("workspace-130-sessions") {
                MainWindow.workspaceCapture($0, selection: Navigation.sessions, run: .scheduled)
            },
            CatalogEntry("workspace-130-failed") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, failed: true)
            },
            CatalogEntry("workspace-131") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, memory: .capture131(project: "example/beta"))
            },
            CatalogEntry("workspace-131-all") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, memory: .capture131(project: nil))
            },
            CatalogEntry("workspace-131-collapsed") {
                MainWindow.workspaceCapture(
                    $0, selection: Navigation.projects, run: .idle, memory: .capture131(project: "example/beta", collapsed: true))
            },
            CatalogEntry("workspace-131-accounts") {
                MainWindow.workspaceCapture($0, selection: "accounts", run: .idle, memory: .capture131(project: "example/beta"))
            },
            CatalogEntry("workspace-131-unpinned") {
                MainWindow.workspaceCapture(
                    $0, selection: Navigation.projects, run: .idle,
                    memory: .capture131(project: "example/alpha", pinned: ["example/beta"]))
            },
            // S-132: find a repeated number, narrow it to one lane, filter every way, sort in
            // reverse, page on, and a search with no matches beside its one clearing action.
            CatalogEntry("workspace-132") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle,
                                            memory: .capture132(ProjectPlace(selection: "beta/B-26", search: "B-26")))
            },
            CatalogEntry("workspace-132-lane") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, memory: .capture132(
                    ProjectPlace(filters: ["lane=CHART"], selection: "beta/B-26", search: "B-26")))
            },
            CatalogEntry("workspace-132-filtered") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, memory: .capture132(
                    ProjectPlace(filters: ["version=v1.4.0", "state=eligible", "kind=2"], selection: "alpha/S-131"),
                    project: "example/alpha"))
            },
            CatalogEntry("workspace-132-sorted") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, memory: .capture132(
                    ProjectPlace(sort: "-rank", selection: "alpha/S-132"), project: "example/alpha"))
            },
            CatalogEntry("workspace-132-page") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle,
                                            memory: .capture132(ProjectPlace(selection: "beta/S-16")))
                    .environment(\.capturePage, 1)
            },
            CatalogEntry("workspace-132-empty") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, memory: .capture132(
                    ProjectPlace(filters: ["lane=WORKSPACE"], search: "B-26")))
            },
            // S-133: one selection opens the whole item beside the list: a long issue's prose,
            // criteria, files and source; a legacy row with only a locator; a row naming only a
            // skill; dropped detail; an empty source; the same issue after a failed read; nothing
            // selected. Capture `workspace-133` at 700 points wide for the narrow layout.
            CatalogEntry("workspace-133") { workspace133($0, selection: "alpha/B-41") },
            CatalogEntry("workspace-133-legacy") { workspace133($0, selection: "alpha/H-7") },
            CatalogEntry("workspace-133-skill") { workspace133($0, selection: "beta/H-3") },
            CatalogEntry("workspace-133-mismatched") { workspace133($0, selection: "beta/B-9") },
            CatalogEntry("workspace-133-malformed") { workspace133($0, selection: "beta/S-21") },
            CatalogEntry("workspace-133-empty") { workspace133($0, selection: "alpha/S-134") },
            CatalogEntry("workspace-133-stale") { workspace133(.staleQueue($0), selection: "alpha/B-41") },
            CatalogEntry("workspace-133-none") { workspace133($0, selection: nil) },
            // S-134: a blocked row's waits, unlocks and next step; the prerequisite it waits on,
            // followed from outside the project's lane filter, with Back to the row it left; an
            // owed ruling; a ready row no account can start now; a row parked by hand; a cycle; a
            // prerequisite the queue does not hold.
            CatalogEntry("workspace-134") { workspace133($0, selection: "alpha/S-140") },
            CatalogEntry("workspace-134-traced") {
                MainWindow.workspaceCapture($0, selection: Navigation.projects, run: .idle, memory: .capture132(
                    ProjectPlace(filters: ["lane=WORKSPACE"], selection: "alpha/S-140"), project: "example/alpha"))
                    .environment(\.captureTrace, "alpha/S-139")
            },
            CatalogEntry("workspace-134-ruling") { workspace133($0, selection: "alpha/S-141") },
            CatalogEntry("workspace-134-ready") { workspace133($0, selection: "beta/B-26") },
            CatalogEntry("workspace-134-parked") { workspace133($0, selection: "alpha/H-8") },
            CatalogEntry("workspace-134-cycle") { workspace133($0, selection: "beta/S-20") },
            CatalogEntry("workspace-134-missing") { workspace133($0, selection: "beta/S-22") },
            // S-135: Lanes in all projects; one project's declared, undeclared, empty and unassigned
            // lanes; a project whose source declares none; a kind filter that keeps a mixed lane one
            // group; the mixed lane opened; a declared empty lane opened; the Queue tab; stale lanes.
            CatalogEntry("workspace-135") { workspace135($0, ProjectPlace(tab: .lanes, selection: "alpha/B-26")) },
            CatalogEntry("workspace-135-project") {
                workspace135($0, ProjectPlace(tab: .lanes, selection: "alpha/B-26"), project: "example/alpha")
            },
            CatalogEntry("workspace-135-legacy") {
                workspace135($0, ProjectPlace(tab: .lanes, selection: "beta/B-26"), project: "example/beta")
            },
            CatalogEntry("workspace-135-filtered") {
                workspace135($0, ProjectPlace(tab: .lanes, filters: ["kind=2"], selection: "alpha/S-139"))
            },
            CatalogEntry("workspace-135-lane") {
                workspace135($0, ProjectPlace(tab: .lanes, selection: "alpha/S-139"),
                             lane: LaneKey(repository: "example/alpha", lane: "LOOP"))
            },
            CatalogEntry("workspace-135-empty") {
                workspace135($0, ProjectPlace(tab: .lanes, selection: nil), project: "example/alpha",
                             lane: LaneKey(repository: "example/alpha", lane: "DOCS"))
            },
            CatalogEntry("workspace-135-queue") { workspace135($0, ProjectPlace(tab: .queue, selection: "alpha/B-26")) },
            CatalogEntry("workspace-135-stale") {
                workspace135(.staleQueue($0), ProjectPlace(tab: .lanes, selection: "alpha/B-26"))
            },
            // S-136: Roadmap in all projects; one project's current, upcoming, parked and unversioned
            // groups; the current release opened with nothing ready; the parked release opened; a
            // project whose source sends no release records; a kind filter; stale counts.
            CatalogEntry("workspace-136") { workspace136($0, ProjectPlace(tab: .roadmap, selection: "beta/B-26")) },
            CatalogEntry("workspace-136-project") {
                workspace136($0, ProjectPlace(tab: .roadmap, selection: "alpha/S-150"), project: "example/alpha")
            },
            CatalogEntry("workspace-136-current") {
                workspace136($0, ProjectPlace(tab: .roadmap, selection: "alpha/S-139"), project: "example/alpha",
                             release: ReleaseKey(repository: "example/alpha", version: "v1.4.0"))
            },
            CatalogEntry("workspace-136-parked") {
                workspace136($0, ProjectPlace(tab: .roadmap, selection: nil), project: "example/alpha",
                             release: ReleaseKey(repository: "example/alpha", version: "v2.0.0"))
            },
            CatalogEntry("workspace-136-legacy") {
                workspace136($0, ProjectPlace(tab: .roadmap, selection: "beta/B-26"), project: "example/beta")
            },
            CatalogEntry("workspace-136-filtered") {
                workspace136($0, ProjectPlace(tab: .roadmap, filters: ["kind=2"], selection: "alpha/S-150"), project: "example/alpha")
            },
            CatalogEntry("workspace-136-stale") {
                workspace136(.staleQueue($0), ProjectPlace(tab: .roadmap, selection: "alpha/S-150"), project: "example/alpha")
            },
            // S-137: Results in all projects with the second of two attempts at a removed item open,
            // then its first; the removed row still selected in the queue, showing its saved result;
            // a removed row with nothing saved; one project's results; history unavailable; the
            // decision log's result links; then one capture for each other state.
            CatalogEntry("workspace-137") { workspace137($0, selection: result137(2)) },
            CatalogEntry("workspace-137-first") { workspace137($0, selection: result137(1)) },
            CatalogEntry("workspace-137-removed") { workspace137($0, results: false, selection: "alpha/S-120") },
            CatalogEntry("workspace-137-missing") { workspace137($0, results: false, selection: "alpha/S-127") },
            CatalogEntry("workspace-137-project") {
                workspace137($0, selection: result137(7), project: "example/alpha")
            },
            CatalogEntry("workspace-137-unavailable") {
                workspace137(.withoutResults($0), selection: "alpha/S-120")
            },
            CatalogEntry("workspace-137-activity") { DecisionLogView(snapshot: $0) },
            CatalogEntry("workspace-137-queued") { workspace137($0, selection: result137(3)) },
            CatalogEntry("workspace-137-pull-request") { workspace137($0, selection: result137(4)) },
            CatalogEntry("workspace-137-held") { workspace137($0, selection: result137(5)) },
            CatalogEntry("workspace-137-built") { workspace137($0, selection: result137(6)) },
            CatalogEntry("workspace-137-blocked") { workspace137($0, selection: result137(7)) },
            CatalogEntry("workspace-137-deferred") { workspace137($0, selection: result137(8)) },
            CatalogEntry("workspace-137-escalated") { workspace137($0, selection: result137(9)) },
            CatalogEntry("workspace-137-unconfirmed") { workspace137($0, selection: result137(10)) },
            CatalogEntry("workspace-137-parked") { workspace137($0, selection: result137(11)) },
            CatalogEntry("workspace-137-withdrawn") { workspace137($0, selection: result137(12)) },
            CatalogEntry("workspace-137-stopped") { workspace137($0, selection: result137(13)) },
            CatalogEntry("workspace-137-unknown") { workspace137($0, selection: result137(14)) },
            // S-138: an item's landing page, followed from queued (gating) to rejected to repaired,
            // a pull request awaiting its maintainer beside a verified merge, a held change in its
            // combined landing and the project's held groups, then each pending, refused and
            // failed verification apart.
            CatalogEntry("workspace-138") { workspace138($0, selection: "alpha/S-160") },
            CatalogEntry("workspace-138-rejected") { workspace138($0, selection: "alpha/S-161") },
            CatalogEntry("workspace-138-repaired") { workspace138($0, selection: "alpha/S-162") },
            CatalogEntry("workspace-138-pull-request") { workspace138($0, selection: "alpha/S-163") },
            CatalogEntry("workspace-138-merged") { workspace138($0, selection: "alpha/S-164") },
            CatalogEntry("workspace-138-held") { workspace138($0, selection: "alpha/S-165") },
            CatalogEntry("workspace-138-held-results") {
                workspace138($0, results: true, selection: result138(8), project: "example/alpha")
            },
            CatalogEntry("workspace-138-unconfirmed") { workspace138($0, selection: "alpha/S-168") },
            CatalogEntry("workspace-138-unrelated") { workspace138($0, selection: "alpha/S-169") },
            CatalogEntry("workspace-138-refused") { workspace138($0, selection: "alpha/S-170") },
            CatalogEntry("workspace-138-failed") { workspace138($0, selection: "alpha/S-171") },
            CatalogEntry("workspace-138-not-followed") { workspace138($0, selection: "alpha/S-172") },
            CatalogEntry("workspace-138-unavailable") { workspace138($0, selection: "alpha/S-173") },
            CatalogEntry("workspace-138-reported") { workspace138($0, selection: "alpha/S-174") },
            // S-139: Work this item's review before anything starts: Croisquessein's own choice,
            // ready on Codex; a drop on the paused account; a collision at the worker limit with
            // an effort fallback and a tier set by hand; the second of two projects showing B-26;
            // no account free; a drop past a busy runner; then a start, and a stale confirmation.
            CatalogEntry("workspace-139") { workspace139($0, .automatic) },
            CatalogEntry("workspace-139-paused") { workspace139($0, .paused) },
            CatalogEntry("workspace-139-collision") { workspace139($0, .collision) },
            CatalogEntry("workspace-139-duplicate") { workspace139($0, .duplicate) },
            CatalogEntry("workspace-139-waiting") { workspace139($0, .waiting) },
            CatalogEntry("workspace-139-remote-ci") { workspace139($0, .remoteCI) },
            CatalogEntry("workspace-139-started") { workspace139($0, .started) },
            CatalogEntry("workspace-139-changed") { workspace139($0, .changed) },
            // S-140: a run kept to its selection: the WORKSPACE lane's review with one row to take
            // and the rest left out; the same review once that row has its outcome; the run
            // stopped with the other lanes untouched; and a release narrowed to one kind.
            CatalogEntry("workspace-140") { workspace140($0, .lane) },
            CatalogEntry("workspace-140-empty") { workspace140($0, .empty) },
            CatalogEntry("workspace-140-stopped") { workspace140($0, .stopped) },
            CatalogEntry("workspace-140-release") { workspace140($0, .release) },
            // S-141 over Tests/Fixtures/state/workspace-141.json: the review of alpha's WORKSPACE
            // lane, attended for 3 items with both resets offered; unattended until 12:00, which
            // only the Codex reset precedes; until 11:00, before every reset; a bound of no items;
            // Manual chosen; the schedule it made, shown with its selection over Sessions; and the
            // menu's unattended start reusing it.
            CatalogEntry("workspace-141") { workspace141($0, .attended) },
            CatalogEntry("workspace-141-deadline") { workspace141($0, .deadline) },
            CatalogEntry("workspace-141-no-reset") { workspace141($0, .noReset) },
            CatalogEntry("workspace-141-invalid") { workspace141($0, .invalid) },
            CatalogEntry("workspace-141-manual") { workspace141($0, .manual) },
            CatalogEntry("workspace-141-scheduled") {
                MainWindow.workspaceCapture($0, selection: Navigation.sessions, run: .scheduled)
            },
            CatalogEntry("workspace-141-menu") { MenuBarContent.CaptureBody(snapshot: $0) },
            CatalogEntry("accounts", placement: .sidebar(title: { AccountsStrings.string("accounts.title") }, symbol: "gauge.with.dots.needle.67percent")) { AccountsView(snapshot: $0) },
            CatalogEntry("sessions", placement: .sidebar(title: { SessionsStrings.string("sessions.title") }, symbol: "waveform.path.ecg")) { SessionsView(snapshot: $0) },
            CatalogEntry(Navigation.inbox, placement: .sidebar(title: { InboxStrings.string("inbox.title") },
                                                               symbol: "tray"),
                         badge: { InboxViewModel(snapshot: $0).count }) { InboxView(snapshot: $0) },
            // S-142 over Tests/Fixtures/state/workspace-142.json: one Inbox of all nine kinds with a
            // decision listed twice, ranked by blocked work then age, each with its reason, the
            // actions it offers and the surface it opens; the same Inbox once the runaway stop is
            // requeued; a requeue refused after the stop became a built result; and nothing owed.
            CatalogEntry("workspace-142") { workspace142($0, .triage) },
            CatalogEntry("workspace-142-resolved") { workspace142($0, .resolved) },
            CatalogEntry("workspace-142-refused") { workspace142($0, .refused) },
            CatalogEntry("workspace-142-empty") { workspace142($0, .empty) },
            CatalogEntry(Navigation.questions, placement: .sidebar(
                title: { QuestionStrings.text("workspace.decisions.title") }, symbol: "questionmark.bubble")) {
                DecisionsView(snapshot: $0)
            },
            // S-143 over Tests/Fixtures/state/workspace-143.json: Decisions by project with D-70 open,
            // its recommendation, rationale, alternatives and the items it blocks; the same record
            // opened from the Inbox; options with no recommendation; a legacy question answered in
            // free text; options the source sent malformed; nothing chosen; and no open questions.
            CatalogEntry("workspace-143") { workspace143($0, .decisions("decision:example/alpha:D-70")) },
            CatalogEntry("workspace-143-inbox") { workspace143($0, .inbox("decision:example/alpha:D-70")) },
            CatalogEntry("workspace-143-unrecommended") { workspace143($0, .decisions("decision:example/alpha:D-71")) },
            CatalogEntry("workspace-143-legacy") { workspace143($0, .decisions("decision:example/beta:D-04")) },
            CatalogEntry("workspace-143-malformed") { workspace143($0, .decisions("decision:example/beta:D-08")) },
            CatalogEntry("workspace-143-none") { workspace143($0, .decisions(nil)) },
            CatalogEntry("workspace-143-empty") { workspace143($0, .empty) },
            // S-144 over Tests/Fixtures/state/workspace-144.json: D-70 answered by choosing an option
            // or in writing, from Decisions and from the Inbox; the chosen option ready to send; the
            // ruling sending, awaiting its source, unconfirmed after a lost reply and refused by the
            // writer; the Answered list with a chosen and a written ruling reopened after their
            // requests have gone, each with the work it resumes; and no confirmed answers yet.
            CatalogEntry("workspace-144") { workspace144($0, .decisions(nil)) },
            CatalogEntry("workspace-144-inbox") { workspace144($0, .inbox) },
            CatalogEntry("workspace-144-chosen") { workspace144($0, .chosen) },
            CatalogEntry("workspace-144-sending") { workspace144($0, .decisions(.answering)) },
            CatalogEntry("workspace-144-waiting") { workspace144($0, .decisions(.waitingForDecisionSource)) },
            CatalogEntry("workspace-144-unconfirmed") { workspace144($0, .decisions(.uncertain("timed out"))) },
            CatalogEntry("workspace-144-refused") {
                workspace144($0, .decisions(.refused("exited 7: The decision tool refused this ruling.")))
            },
            CatalogEntry("workspace-144-answered") { workspace144($0, .answered("decision:example/alpha:D-69")) },
            CatalogEntry("workspace-144-answered-written") {
                workspace144($0, .answered("decision:example/beta:D-03"))
            },
            CatalogEntry("workspace-144-answered-empty") { workspace144($0, .noAnswers) },
            // S-145 over Tests/Fixtures/state/workspace-145.json: alpha's D-04, a question without options,
            // talked through twice on Codex with a follow-up ready to reopen the conversation, in
            // Decisions and the Inbox; a third turn on its way, stopped and refused by the account
            // checks; beta's D-04 under the same id with nothing said yet; and the ruling recorded
            // separately below the discussion.
            CatalogEntry("workspace-145") { workspace145($0, .discussed) },
            CatalogEntry("workspace-145-inbox") { workspace145($0, .inbox) },
            CatalogEntry("workspace-145-start") { workspace145($0, .start) },
            CatalogEntry("workspace-145-replying") { workspace145($0, .third(.replying)) },
            CatalogEntry("workspace-145-stopped") { workspace145($0, .third(.cancelled)) },
            CatalogEntry("workspace-145-refused") {
                workspace145($0, .third(.refused(
                    "Codex cannot take work now: paused by the person at the Mac.")))
            },
            CatalogEntry("workspace-145-record") { workspace145($0, .record) },
            // S-146 over Tests/Fixtures/state/workspace-146.json: a built result reviewed in the Inbox
            // with its branch, evidence and the dispositions its project allows; one held back by the
            // built result it is stacked on; one whose project leaves it to its repository owner; a
            // merge waiting for the forge's confirmation; a tier failure offering only the other
            // tiers; a candidate beside the improvement filed earlier; the return's reason written,
            // the disposition on its way and refused; and the merge-bound attempt open in Results.
            CatalogEntry("workspace-146") { workspace146($0, .inbox(review146)) },
            CatalogEntry("workspace-146-blocked") { workspace146($0, .inbox("item:alpha/S-42")) },
            CatalogEntry("workspace-146-owner") { workspace146($0, .inbox("item:beta/S-50")) },
            CatalogEntry("workspace-146-merge") { workspace146($0, .inbox("item:alpha/S-77")) },
            CatalogEntry("workspace-146-tier") { workspace146($0, .inbox("item:beta/S-61")) },
            CatalogEntry("workspace-146-filed") { workspace146($0, .filed) },
            CatalogEntry("workspace-146-return") { workspace146($0, .returning) },
            CatalogEntry("workspace-146-sending") { workspace146($0, .status(review146, .answering)) },
            CatalogEntry("workspace-146-refused") {
                workspace146($0, .status("item:alpha/S-42", .refused(
                    InboxActionError.acceptanceBlocked(["alpha/S-41"]).description)))
            },
            CatalogEntry("workspace-146-results") { workspace146($0, .results) },
            // S-147 over Tests/Fixtures/state/workspace-147.json: a running run's workers, one resumed
            // on another account after its first session reached its limit and one parked by a
            // runaway rule; the moment of that interruption, before the replacement starts; the
            // parked attempt and a stored one opened from the Inbox; the resumed worker's final
            // result in Results; an idle page offering history; and a booked start on its own.
            CatalogEntry("workspace-147") { workspace147($0, .running) },
            CatalogEntry("workspace-147-interrupted") { workspace147($0, .interrupted) },
            CatalogEntry("workspace-147-stopped") { workspace147($0, .focus(stopped147)) },
            CatalogEntry("workspace-147-stored") { workspace147($0, .focus(stored147)) },
            CatalogEntry("workspace-147-result") { workspace147($0, .result) },
            CatalogEntry("workspace-147-idle") { workspace147($0, .idle) },
            CatalogEntry("workspace-147-scheduled") { workspace147($0, .scheduled) },
            CatalogEntry("workspace-148") { workspace148($0, .gate) },
            CatalogEntry("workspace-148-inbox") { workspace148($0, .inbox) },
            CatalogEntry("workspace-148-milestone") { workspace148($0, .milestone) },
            CatalogEntry("workspace-148-replanned") { workspace148($0, .replanned) },
            CatalogEntry("workspace-148-unattended") { workspace148($0, .unattended) },
            // S-149 over Tests/Fixtures/state/workspace-149.json: a run's two workers with the run's
            // stops and the pause of new work, each with its target and consequence; one worker's
            // clean stop waiting on its confirmation; that worker stopped while its peer and the
            // run's stops carry on; new work paused with both workers still running; the run
            // stopping after its current work with Stop now still offered; the run ended by Stop now
            // with its reason; and a runaway stop opened from the Inbox with its retry and drop.
            CatalogEntry("workspace-149") { workspace149($0, .running) },
            CatalogEntry("workspace-149-confirm") { workspace149($0, .confirm) },
            CatalogEntry("workspace-149-stopped") { workspace149($0, .stopped) },
            CatalogEntry("workspace-149-paused") { workspace149($0, .paused) },
            CatalogEntry("workspace-149-after-current") { workspace149($0, .afterCurrent) },
            CatalogEntry("workspace-149-ended") { workspace149($0, .ended) },
            CatalogEntry("workspace-149-runaway") { workspace149($0, .runaway) },
            // S-150 over Tests/Fixtures/state/workspace-150.json: Activity grouped by project and
            // item, each item's events oldest first under the attempt each belongs to; the completed
            // run filtered, its hand-off attempt selected with its technical evidence open; a closed
            // item's two attempts compared beside the answer that resumed it, the first selected;
            // filters that keep nothing, with Reset; the store closed, each event saying why its
            // attempt cannot be opened; and nothing recorded at all.
            CatalogEntry("workspace-150") { workspace150($0) },
            CatalogEntry("workspace-150-run") {
                workspace150($0, filter: DecisionLogFilter(run: run150), selection: execution150(4))
            },
            CatalogEntry("workspace-150-compare") {
                workspace150($0, filter: DecisionLogFilter(item: "alpha/S-120"), selection: execution150(1))
            },
            CatalogEntry("workspace-150-empty") {
                workspace150($0, filter: DecisionLogFilter(project: "example/beta", account: .claudeCode),
                             selection: execution150(2))
            },
            CatalogEntry("workspace-150-unavailable") {
                workspace150(withoutHistory150($0), filter: DecisionLogFilter(run: run150))
            },
            CatalogEntry("workspace-150-none") { _ in workspace150(CroisquesseinSnapshot()) },
            // S-179 over workspace-150.json: Activity unfiltered, every item one line, S-121's timeline
            // open on its hand-off attempt: who started it, the hand-off, each end and the final result.
            CatalogEntry("polish-179") { workspace150($0, selection: execution150(4)) },
            // B-37 over workspace-150.json: alpha's S-120 first attempt, followed from Activity, open in
            // Projects → Results beside the list with Back to Activity.
            CatalogEntry("polish-179-result") {
                workspace137($0, selection: result137(1), project: "example/alpha")
                    .environment(\.captureResultReturn, Navigation.activity)
            },
            // B-40 over workspace-150.json: the same attempt as a request's saved result, opened from
            // the Inbox, beside the list with Back to Inbox.
            CatalogEntry("polish-181-result") {
                workspace137($0, selection: result137(1), project: "example/alpha")
                    .environment(\.captureResultReturn, Navigation.inbox)
            },
            // S-180 over polish-180.json: Claude Code's 7-day total followed to Activity, which holds only
            // that account's events in that period under its Period chip, with Back to Metrics.
            CatalogEntry("polish-180") { state in
                workspace150(state, filter: DecisionLogFilter(
                    account: .claudeCode, period: ActivityPeriod(days: 7, end: state.now ?? .distantPast)))
                    .environment(\.captureActivityReturn, Navigation.metrics)
            },
            // S-181 over polish-181.json: the Inbox with alpha's S-23 stopped at 6.4 times its normal rate
            // against a recorded limit of 3, its saved result one click away; S-41's long diff open, the
            // other long evidence collapsed, and beta's S-61 asking to confirm Drop.
            CatalogEntry("polish-181") { state in
                MainWindow.workspaceCapture(state, selection: Navigation.inbox, run: .idle)
                    .environment(\.captureInbox, InboxCapture(expanded: ["item:alpha/S-41"], dropping: "item:beta/S-61"))
            },
            // S-183 over polish-183.json: alpha's D-70 with a long title, context and recommendation in
            // the window on Decisions. Beside the list at 1280 wide; alone with Back at 900 and 700.
            CatalogEntry("polish-183") { state in
                MainWindow.workspaceCapture(state, selection: Navigation.questions, run: .idle)
                    .environment(\.navigation, Navigation(view: Navigation.questions, item: "decision:example/alpha:D-70"))
            },
            // S-151 over Tests/Fixtures/state/workspace-151.json: the run's events offering Replay run;
            // its replay as recorded, waiting, with Codex's reserve raised to 80%, and refused; a run
            // logged before inputs were recorded; a run with no decisions; and Back to event.
            CatalogEntry("workspace-151") { workspace151($0, filter: DecisionLogFilter(run: run151)) },
            CatalogEntry("workspace-151-recorded") { workspace151($0, replay: replay151($0, change: nil)) },
            CatalogEntry("workspace-151-loading") {
                workspace151($0, replay: replay151($0, change: change151, answered: false))
            },
            CatalogEntry("workspace-151-reserve") { workspace151($0, replay: replay151($0, change: change151)) },
            CatalogEntry("workspace-151-refused") {
                workspace151($0, replay: replay151($0, change: change151, refusal: refusal151))
            },
            CatalogEntry("workspace-151-legacy") {
                workspace151($0, replay: replay151($0, change: nil, origin: "alpha/S-159"))
            },
            CatalogEntry("workspace-151-none") {
                workspace151($0, replay: replay151($0, change: nil, recorded: []))
            },
            CatalogEntry("workspace-151-returned") {
                workspace151($0, filter: DecisionLogFilter(run: run151), focus: origin151($0))
            },
            // S-152 over Tests/Fixtures/state/workspace-152.json: two equal cards that can take no
            // next item (Claude Code ahead of weekly pace with a verified label and a reported 0%
            // five-hour window; Codex paused with its worker carrying on, above its reserve on an
            // estimated weekly window, its five-hour window missing), remote builds by runner kind;
            // Claude Code ready while Codex cools; a failed read kept beside nothing read yet; the
            // ledger unavailable with a failed setup check and remote builds to set up; Codex's card
            // opened from a Projects blocker; and Projects linking each account's blocker.
            CatalogEntry("workspace-152") { AccountsView(snapshot: $0) },
            CatalogEntry("workspace-152-ready") { AccountsView(snapshot: Workspace152.ready.state($0)) },
            CatalogEntry("workspace-152-failed") { AccountsView(snapshot: Workspace152.failed.state($0)) },
            CatalogEntry("workspace-152-unavailable") { AccountsView(snapshot: Workspace152.unavailable.state($0)) },
            CatalogEntry("workspace-152-focused") {
                AccountsView(snapshot: $0)
                    .environment(\.navigation, Navigation(view: "accounts", item: AccountAnchor(provider: .codex).name))
            },
            CatalogEntry("workspace-152-projects") { workspace133($0, selection: "beta/B-26") },
            // S-153 over Tests/Fixtures/state/workspace-153.json: Accounts with Rules below remote
            // builds (Claude Code first in the selection order, Codex's limits set and its sessions
            // read from its own folder); Rules alone; Codex's one rules editor, opened from Rules or
            // its card; a typed reserve of 120 refused with 85% kept; and both accounts on place 1.
            CatalogEntry("workspace-153") { AccountsView(snapshot: $0) },
            CatalogEntry("workspace-153-rules") { Workspace153.rules($0) },
            CatalogEntry("workspace-153-sheet") { AccountsView(snapshot: Workspace153.sheet($0)) },
            CatalogEntry("workspace-153-refused") {
                AccountsView(snapshot: $0, captureDraft: Workspace153.refused($0))
            },
            CatalogEntry("workspace-153-tied") { Workspace153.rules(Workspace153.tied($0)) },
            // S-154 over Tests/Fixtures/state/workspace-154.json: Configuration opened from the Inbox on
            // Codex's failed canary (its CLI not found, Rerun held by the 30-minute floor); Repair
            // opening the CLI search path; the corrected path with the floor passed; Codex passing
            // after its rerun; Claude Code due beside Codex failed; refusals kept visible; and
            // Project sources with two projects' checkouts.
            CatalogEntry("workspace-154") { ConfigView(snapshot: $0, capture: ConfigCaptureState(focus: .codex)) },
            CatalogEntry("workspace-154-repair") {
                ConfigView(snapshot: $0, part: .tools, capture: ConfigCaptureState(focus: .codex, repairing: .cliSearchPath))
            },
            CatalogEntry("workspace-154-rerun") {
                ConfigView(snapshot: Workspace154.corrected($0), part: .health, capture: ConfigCaptureState(focus: .codex))
            },
            CatalogEntry("workspace-154-passed") {
                ConfigView(snapshot: Workspace154.passed($0), part: .health, capture: ConfigCaptureState(focus: .codex))
            },
            CatalogEntry("workspace-154-due") { ConfigView(snapshot: Workspace154.due($0), part: .health) },
            CatalogEntry("workspace-154-refused") {
                ConfigView(snapshot: $0, part: .all, capture: Workspace154.refused)
            },
            CatalogEntry("workspace-154-projects") { ConfigView(snapshot: $0, part: .projects) },
            // S-155 over Tests/Fixtures/state/workspace-155.json: Configuration's Execution, Landing and
            // Integrations groups with their stored values; a relative queue folder refused with the
            // stored row kept; and every group after one value in each was changed and reopened.
            CatalogEntry("workspace-155") { ConfigView(snapshot: $0, part: .execution) },
            CatalogEntry("workspace-155-landing") { ConfigView(snapshot: $0, part: .landing) },
            CatalogEntry("workspace-155-integrations") { ConfigView(snapshot: $0, part: .integrations) },
            CatalogEntry("workspace-155-refused") {
                ConfigView(snapshot: $0, part: .landing, capture: Workspace155.refused)
            },
            CatalogEntry("workspace-155-reopened") { ConfigView(snapshot: Workspace155.reopened($0), part: .all) },
            // S-156 over Tests/Fixtures/state/workspace-156.json: Settings open in the window while a run
            // works, the service running but not registered to start at login, then registered; quiet
            // hours across midnight with notifications refused; the service unreachable, connection
            // setup still there; and the Settings command's window, the same form.
            CatalogEntry("workspace-156") { Workspace156.window($0, .unregistered) },
            CatalogEntry("workspace-156-registered") { Workspace156.window($0, .registered) },
            CatalogEntry("workspace-156-quiet") { Workspace156.window($0, .quiet) },
            CatalogEntry("workspace-156-offline") { Workspace156.window($0, .offline, failed: true) },
            CatalogEntry("workspace-156-command") { _ in Workspace156.command(.quiet) },
            // S-157 over Tests/Fixtures/state/workspace-157.json: the Mac's remote client with only the
            // destinations the host permits, fresh, stale on Accounts with pause off, its Settings, never
            // connected, a fresh empty queue, incompatible and refused; the iPad's labelled sidebar,
            // collapsed and on Settings (capture those at 1194x834); and the host's Connected devices.
            CatalogEntry("workspace-157") { Workspace157.mac($0, .fresh) },
            CatalogEntry("workspace-157-stale") { Workspace157.mac($0, .stale) },
            CatalogEntry("workspace-157-settings") { Workspace157.mac($0, .settings) },
            CatalogEntry("workspace-157-never") { Workspace157.mac($0, .never) },
            CatalogEntry("workspace-157-empty") { Workspace157.mac($0, .empty) },
            CatalogEntry("workspace-157-incompatible") { Workspace157.mac($0, .incompatible) },
            CatalogEntry("workspace-157-refused") { Workspace157.mac($0, .refused) },
            CatalogEntry("workspace-157-pad") { Workspace157.pad($0, .sidebar) },
            CatalogEntry("workspace-157-pad-collapsed") { Workspace157.pad($0, .collapsed) },
            CatalogEntry("workspace-157-pad-settings") { Workspace157.pad($0, .settings) },
            CatalogEntry("workspace-157-host") { _ in Workspace157.hostPanel() },
            // S-158 over Tests/Fixtures/state/workspace-158.json: the Mac's remote client browsing the
            // Studio's queue, a search keeping one item and none, then one item's review ready, pending,
            // unknown after a lost reply, started on the Studio's account, refused, waiting on another
            // item, offered no target and stale; the iPad's review under its queue and its search
            // (capture those at 1194x834), and the review alone with Back (capture at 390x844).
            CatalogEntry("workspace-158") { Workspace158.mac($0, .browse) },
            CatalogEntry("workspace-158-search") { Workspace158.mac($0, .search) },
            CatalogEntry("workspace-158-none") { Workspace158.mac($0, .none) },
            CatalogEntry("workspace-158-review") { Workspace158.mac($0, .review) },
            CatalogEntry("workspace-158-pending") { Workspace158.mac($0, .pending) },
            CatalogEntry("workspace-158-unknown") { Workspace158.mac($0, .unknown) },
            CatalogEntry("workspace-158-started") { Workspace158.mac($0, .started) },
            CatalogEntry("workspace-158-refused") { Workspace158.mac($0, .refused) },
            CatalogEntry("workspace-158-waiting") { Workspace158.mac($0, .waiting) },
            CatalogEntry("workspace-158-notarget") { Workspace158.mac($0, .notarget) },
            CatalogEntry("workspace-158-stale") { Workspace158.mac($0, .stale) },
            CatalogEntry("workspace-158-pad") { Workspace158.pad($0, .wide) },
            CatalogEntry("workspace-158-pad-search") { Workspace158.pad($0, .search) },
            CatalogEntry("workspace-158-pad-compact") { Workspace158.pad($0, .compact) },
            // S-164 over Tests/Fixtures/state/polish-164.json: the host chooser over the Mac's open review
            // before a check, while one runs and after the new host did not answer; then over the iPad's
            // queue and review (capture those at 1194x834).
            CatalogEntry("polish-164") { Polish164.mac($0, .choosing) },
            CatalogEntry("polish-164-checking") { Polish164.mac($0, .checking) },
            CatalogEntry("polish-164-failed") { Polish164.mac($0, .failed) },
            CatalogEntry("polish-164-pad") { Polish164.pad($0, .choosing) },
            CatalogEntry("polish-164-pad-failed") { Polish164.pad($0, .failed) },
            // S-165 over Tests/Fixtures/state/workspace-158.json: one search over the Mac's remote Board with
            // S-82's review beside it, as cards and as the list, at 1033x562 and 1920x1080; the list with the
            // link dropped; a search that keeps nothing (capture those at 1033x562); then the iPad's queue
            // with the same search as cards, as the list and keeping nothing (capture those at 1194x834).
            CatalogEntry("polish-165") { Polish165.mac($0, .cards) },
            CatalogEntry("polish-165-list") { Polish165.mac($0, .list) },
            CatalogEntry("polish-165-large") { Polish165.mac($0, .cards) },
            CatalogEntry("polish-165-list-large") { Polish165.mac($0, .list) },
            CatalogEntry("polish-165-stale") { Polish165.mac($0, .stale) },
            CatalogEntry("polish-165-none") { Polish165.mac($0, .none) },
            CatalogEntry("polish-165-pad") { Polish165.pad($0, .cards) },
            CatalogEntry("polish-165-pad-list") { Polish165.pad($0, .list) },
            CatalogEntry("polish-165-pad-none") { Polish165.pad($0, .none) },
            // S-166 over Tests/Fixtures/state/polish-166.json: five long items in five lanes on the Mac's
            // narrowest remote window as cards and as the list, and its Settings (capture those at 1033x562);
            // the iPad in narrow Split View at the largest type, browsing and reviewing (capture at 414x834).
            CatalogEntry("polish-166") { Polish166.view($0, .cards) },
            CatalogEntry("polish-166-list") { Polish166.view($0, .list) },
            CatalogEntry("polish-166-settings") { Polish166.view($0, .settings) },
            CatalogEntry("polish-166-pad") { Polish166.view($0, .pad) },
            CatalogEntry("polish-166-pad-review") { Polish166.view($0, .padReview) },
            // S-159 over Tests/Fixtures/state/workspace-159.json: the Mac's remote client at its narrowest
            // window (capture at 1033x760) stopping one of two sessions, sent, stopped, lost and offline,
            // and pausing one of two accounts, with a missing reading beside a zero one, paused, lost and
            // offline; the iPad in landscape (capture at 1194x834) stopping one session, pausing one account.
            CatalogEntry("workspace-159") { Workspace159.mac($0, .sessions) },
            CatalogEntry("workspace-159-stopping") { Workspace159.mac($0, .stopping) },
            CatalogEntry("workspace-159-stopped") { Workspace159.mac($0, .stopped) },
            CatalogEntry("workspace-159-unknown") { Workspace159.mac($0, .unknown) },
            CatalogEntry("workspace-159-offline") { Workspace159.mac($0, .offline) },
            CatalogEntry("workspace-159-accounts") { Workspace159.mac($0, .accounts) },
            CatalogEntry("workspace-159-paused") { Workspace159.mac($0, .paused) },
            CatalogEntry("workspace-159-pause-unknown") { Workspace159.mac($0, .pauseUnknown) },
            CatalogEntry("workspace-159-accounts-offline") { Workspace159.mac($0, .accountsOffline) },
            CatalogEntry("workspace-159-pad") { Workspace159.pad($0, .sessions) },
            CatalogEntry("workspace-159-pad-accounts") { Workspace159.pad($0, .accounts) },
            // S-160 over Tests/Fixtures/state/workspace-160.json (capture at 1280x1400): Metrics over 30
            // days; Claude Code's 7-day bar selected with what is behind it; Codex's empty 7 days with
            // nothing recorded; a commit compared with the configuration before it; a commit with none
            // before it; and Activity opened from the selected bar, with Back to Metrics.
            CatalogEntry("workspace-160") { Workspace160.metrics($0, MetricsPlace()) },
            CatalogEntry("workspace-160-selected") {
                Workspace160.metrics($0, MetricsPlace(days: 7, focus: .account(.claudeCode)))
            },
            CatalogEntry("workspace-160-none") { Workspace160.metrics($0, MetricsPlace(days: 7, focus: .account(.codex))) },
            CatalogEntry("workspace-160-compare") {
                Workspace160.metrics($0, MetricsPlace(focus: .commit(.claudeCode, Workspace160.newer)))
            },
            CatalogEntry("workspace-160-first") {
                Workspace160.metrics($0, MetricsPlace(focus: .commit(.codex, Workspace160.newer)))
            },
            CatalogEntry("workspace-160-activity") { Workspace160.activity($0) },
            CatalogEntry("inbox-answer-editor") { InboxView.answerEditorCapture($0) },
            CatalogEntry("inbox-drop-editor") { InboxView.dropEditorCapture($0) },
            CatalogEntry("improvement-refused-push-settings") { _ in ImprovementSettingsSection.refusedPushCapture },
            CatalogEntry("decision-tool-settings") { _ in DecisionToolSettingsSection.capture },
            CatalogEntry("remote-ci-settings") { _ in RemoteCISettingsSection.capture },
            CatalogEntry("remote-ci-override") { _ in DropRefusalView.remoteCICapture },
            // Activity (S-150): S-36's decision log, renamed; its catalog name stays `decisions`.
            CatalogEntry(Navigation.activity, placement: .sidebar(
                title: { ActivityStrings.text("workspace.activity.title") }, symbol: "list.bullet.rectangle")) {
                DecisionLogView(snapshot: $0)
            },
            CatalogEntry("config", placement: .sidebar(title: { ConfigStrings.string("config.title") },
                                                       symbol: "slider.horizontal.3")) { ConfigView(snapshot: $0) },
            CatalogEntry("gate") { GateSheet.capture($0) },
            CatalogEntry("digest") { DigestSheet.capture($0) },
            CatalogEntry("metrics", placement: .sidebar(title: { MetricsStrings.string("metrics.title") },
                                                        symbol: "chart.bar.xaxis")) { MetricsView(snapshot: $0) },
            // S-156: the Settings command's controls, the same object in the window.
            CatalogEntry(Navigation.settings, placement: .sidebar(
                title: { WorkspaceStrings.text("workspace.settings") }, symbol: "gearshape")) { _ in
                InstallationSettingsPage()
            },
            CatalogEntry("runcontrol") { RunControl.capture($0) },
            CatalogEntry("menubar") { MenuBarContent.CaptureBody(snapshot: $0) },
        ] + Polish186.entries // S-186: all ten destinations in the window, over polish-186 or empty.json.
    }

    /// The completed run the `workspace-150` captures filter by.
    static let run150 = "run-20261217T070000Z"

    /// The `workspace-150` fixture's attempt `number`'s execution.
    static func execution150(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }

    /// The `workspace-150` fixture with the store closed: no attempts can be read.
    static func withoutHistory150(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var shown = snapshot
        shown.results = nil
        return shown
    }

    /// A `workspace-150` capture: Activity in the window with `filter` set and `selection` selected.
    private static func workspace150(
        _ snapshot: CroisquesseinSnapshot, filter: DecisionLogFilter = .none, selection: String? = nil
    ) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.activity, run: .idle)
            .environment(\.decisionLogFilter, filter)
            .environment(\.activitySelection, selection)
    }

    // MARK: workspace-151

    /// The run the `workspace-151` captures replay.
    static let run151 = "run-20261218T080000Z"

    /// The alternative the `workspace-151` captures compare: Codex's reserve raised from 70% to 80%.
    static let change151 = ActivityReplay.Change(account: .codex, reserve: 80)

    /// Why the `workspace-151-refused` capture's comparison could not run.
    static let refusal151 = "the background service refused the request: the background service's store is unavailable"

    /// The `workspace-151` decisions as the store records them: the snapshot's log, which carries no
    /// inputs, with what each automatic choice of the replayed run was made from. Codex at 75% and
    /// 88% of its five-hour window against a 70% reserve; Claude Code at 40% and, later, paused. A
    /// choice by hand, an outcome and the earlier run's decisions recorded none.
    static func recorded151(_ snapshot: CroisquesseinSnapshot) -> [Decision] {
        snapshot.decisions.decisions.map { logged in
            Decision(
                at: logged.at, run: logged.run, item: logged.item, repository: logged.repository, kind: logged.kind,
                account: logged.account, reason: logged.reason, inputs: inputs151(logged))
        }
    }

    private static func inputs151(_ logged: LoggedDecision) -> DecisionInputs? {
        guard logged.run == run151 else { return nil }
        switch (logged.item, logged.kind) {
        case ("alpha/S-160", .dispatch): return automatic151(logged, codexUsed: 75, claude: [])
        case ("alpha/S-161", .wait): return automatic151(logged, codexUsed: 88, claude: [.paused])
        case ("beta/B-30", .dispatch): return DecisionInputs(mode: .byHand, item: ItemInputs(id: logged.item, tier: 1))
        default: return nil
        }
    }

    private static func automatic151(_ logged: LoggedDecision, codexUsed: Double, claude: [WorkRefusal]) -> DecisionInputs {
        let reset = Date(timeIntervalSince1970: 1_797_591_600) // 2026-12-18T11:00:00Z
        func window(_ used: Double) -> [UsageWindowReading] {
            [UsageWindowReading(
                kind: .fiveHour, figure: UsageWindow(kind: .fiveHour, usedPercent: used, resetsAt: reset),
                source: .reported, observedAt: logged.at)]
        }
        var rules = AccountRules()
        rules[.claudeCode] = AccountRule(reservePercent: 85, weeklyPacing: false)
        rules[.codex] = AccountRule(reservePercent: 70, weeklyPacing: false)
        return DecisionInputs(
            mode: .automatic, item: ItemInputs(id: logged.item, tier: 2, itemClass: .slice),
            accounts: [
                AccountInputs(provider: .claudeCode, refusals: claude, windows: window(40), nextReset: reset),
                AccountInputs(
                    provider: .codex, refusals: [.reserve(window: .fiveHour, usedPercent: codexUsed, reservePercent: 70)],
                    windows: window(codexUsed), nextReset: reset),
            ],
            settings: SettingsInputs(
                accountRules: rules, accountOrder: .standard, tierRules: SettingsInputs.tierRules { _, _ in true }))
    }

    /// The `workspace-151` event a replay opens from: `item`'s dispatch or wait in the run.
    static func origin151(_ snapshot: CroisquesseinSnapshot, item: String = "alpha/S-160") -> String? {
        ActivityModel(snapshot: snapshot).events.first { event in
            event.item == item && ActivityReplay(opening: event) != nil
        }?.id
    }

    /// The `workspace-151` replay opened from `origin`'s choice, answered by the replay engine from
    /// `recorded` (the fixture's decisions with their inputs) as recorded and then with `change`, or
    /// left waiting for it, or refused with `refusal`.
    static func replay151(
        _ snapshot: CroisquesseinSnapshot, change: ActivityReplay.Change?, origin: String = "alpha/S-160",
        recorded: [Decision]? = nil, answered: Bool = true, refusal: String? = nil
    ) -> ActivityReplay? {
        let model = ActivityModel(snapshot: snapshot)
        guard let id = origin151(snapshot, item: origin), let event = model.events.first(where: { $0.id == id }),
              var replay = ActivityReplay(opening: event) else { return nil }
        let decisions = (recorded ?? recorded151(snapshot)).filter { $0.run == replay.run }
        replay.receive(Replay.compare(decisions), for: nil)
        guard let change else { return replay }
        replay.choose(change.account)
        replay.adjust(by: (change.reserve - (replay.reserve ?? change.reserve)) / ActivityReplay.step)
        replay.request(change)
        if let refusal {
            replay.fail(refusal, for: change)
        } else if answered {
            let settings = (try? change.settings()) ?? ReplaySettings()
            replay.receive(Replay.compare(decisions, settings: settings), for: change)
        }
        return replay
    }

    /// A `workspace-151` capture: Activity filtered to `filter`, with `replay` open over it, or
    /// returned from one to the event `focus`.
    private static func workspace151(
        _ snapshot: CroisquesseinSnapshot, filter: DecisionLogFilter = .none, replay: ActivityReplay? = nil,
        focus: String? = nil
    ) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.activity, run: .idle)
            .environment(\.decisionLogFilter, filter)
            .environment(\.activityReplay, replay)
            .environment(\.activityFocus, focus)
    }

    /// A `workspace-133` capture: all projects with `selection` open in the inspector.
    private static func workspace133(_ snapshot: CroisquesseinSnapshot, selection: String?) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.projects, run: .idle,
                                    memory: .capture132(ProjectPlace(selection: selection)))
    }

    /// A `workspace-135` capture: Projects at `place`, with `lane` opened from the Lanes tab.
    private static func workspace135(
        _ snapshot: CroisquesseinSnapshot, _ place: ProjectPlace, project: String? = nil, lane: LaneKey? = nil
    ) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.projects, run: .idle,
                                    memory: .capture132(place, project: project))
            .environment(\.captureLane, lane)
    }

    /// A `workspace-136` capture: Projects at `place`, with `release` opened from the Roadmap tab.
    private static func workspace136(
        _ snapshot: CroisquesseinSnapshot, _ place: ProjectPlace, project: String? = nil, release: ReleaseKey? = nil
    ) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.projects, run: .idle,
                                    memory: .capture132(place, project: project))
            .environment(\.captureRelease, release)
    }

    /// A `workspace-137` capture: Projects at all projects, or `project`, with the Results filter
    /// on unless `results` is false, and `selection` open in the inspector.
    private static func workspace137(
        _ snapshot: CroisquesseinSnapshot, results: Bool = true, selection: String?, project: String? = nil
    ) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.projects, run: .idle,
                                    memory: .capture132(ProjectPlace(selection: selection, results: results ? true : nil),
                                                        project: project))
    }

    /// A `workspace-138` capture: Projects at all projects, or `project`, with `selection` open in
    /// the inspector, on the queue or with the Results filter on.
    private static func workspace138(
        _ snapshot: CroisquesseinSnapshot, results: Bool = false, selection: String?, project: String? = nil
    ) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.projects, run: .idle,
                                    memory: .capture132(ProjectPlace(selection: selection, results: results ? true : nil),
                                                        project: project))
    }

    /// One designed state of the `workspace-139` review.
    enum Review139 {
        case automatic, paused, collision, duplicate, waiting, remoteCI, started, changed
    }

    /// A `workspace-139` capture: Projects with the reviewed row selected and, over it, the review
    /// the dispatcher answers for that state. Its target is the fixture's row; its account lines
    /// are the dispatcher's own words for the fixture's accounts.
    private static func workspace139(_ snapshot: CroisquesseinSnapshot, _ state: Review139) -> some View {
        let key = state == .duplicate ? "beta/B-26" : "alpha/S-139"
        var shown = snapshot
        if state == .waiting, let index = shown.accounts.accounts.firstIndex(where: { $0.provider == .codex }) {
            shown.accounts.accounts[index].paused = true
        }
        let item = snapshot.queue.items.first { $0.id == key }
            ?? QueueItem(id: key, title: key, repository: "example/alpha", itemClass: .slice, version: "v1.4.0",
                         lane: "WORKSPACE", landing: "origin/master")
        let preview = review139(item, state)
        let outcome: DropOutcome? = switch state {
        case .started: .started(decision: "\(item.id) → Codex, tier 2, cheapest eligible in the cost order; "
            + "Claude Code passed over: paused")
        case .changed: .refused(reasons: [StartRefusal.changedSinceReview.description])
        default: nil
        }
        let projects = Array(Set(snapshot.queue.items.map(\.repository))).sorted()
        return ZStack {
            workspace133(shown, selection: key)
            Color.black.opacity(0.28)
            DispatchReviewView(
                model: DispatchReviewModel(preview: preview, projects: projects), shownOutcome: outcome,
                expanded: state != .started && state != .changed)
                .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        }
    }

    /// One designed state of the `workspace-140` selected run.
    enum Run140 {
        case lane, empty, stopped, release
    }

    /// A `workspace-140` capture: alpha's Lanes tab with WORKSPACE open, or its Roadmap with
    /// v1.4.0 open and the Slice kind filter, and over it the review of a run of that selection
    /// or, once the run has stopped, the run control with its reason.
    private static func workspace140(_ snapshot: CroisquesseinSnapshot, _ state: Run140) -> some View {
        let project = "example/alpha"
        let lane = LaneKey(repository: project, lane: "WORKSPACE")
        let release = ReleaseKey(repository: project, version: "v1.4.0")
        let place = state == .release
            ? ProjectPlace(tab: .roadmap, filters: ["kind=\(QueueItem.ItemClass.slice.rawValue)"])
            : ProjectPlace(tab: .lanes)
        let shownLane = state == .stopped || state == .release ? nil : lane
        let scope = ProjectsView.runScope(
            project: project, filters: WorkFilters(names: place.filters), lane: shownLane,
            release: state == .release ? release : nil) ?? RunScope(repository: project)
        let unavailable: [String: RunReview.Unavailable] = state == .empty ? ["alpha/S-140": .settled] : [:]
        let review = RunReview(queue: snapshot.queue, scope: scope, poolLimit: 2, unavailable: unavailable)
        let projects = Array(Set(snapshot.queue.items.map(\.repository))).sorted()
        return ZStack(alignment: state == .stopped ? .topTrailing : .center) {
            workspace136(snapshot, place, project: project, release: state == .release ? release : nil)
                .environment(\.captureLane, shownLane)
            Color.black.opacity(0.28)
            Group {
                if state == .stopped {
                    RunControl(model: RunControlModel(capture: snapshot.runControl ?? .init(), now: snapshot.now,
                                                      run: snapshot.hostedRun),
                               ledger: snapshot.ledger)
                        .padding(14)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
                        .padding(.top, 64)
                        .padding(.trailing, 21)
                } else {
                    RunScopeReviewView(
                        model: RunScopeReviewModel(review: review, mode: .unattended, bound: .items(3), projects: projects),
                        canStart: !review.candidates.isEmpty)
                }
            }
            .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        }
    }

    /// One designed state of S-193's bounded start.
    enum Start193 { case setup, review, moved }

    /// An S-193 capture: alpha's queue filtered to the WORKSPACE lane and searched to S-140, which is
    /// selected, under run setup's reach lines and run control, or under the checked review of a
    /// one-item run of the lane. `.moved` clears the lane filter behind the same review.
    private static func recovery193(_ snapshot: CroisquesseinSnapshot, _ state: Start193) -> some View {
        let project = "example/alpha"
        let place = ProjectPlace(filters: ["lane=WORKSPACE"], selection: "alpha/S-140", search: "S-140")
        let shown = state == .moved ? ProjectPlace(selection: "alpha/S-140", search: "S-140") : place
        let model = ProjectsListModel(snapshot: snapshot, project: project, query: WorkQuery(place: place))
        let scope = ProjectsView.runScope(project: project, filters: WorkFilters(names: place.filters))
            ?? RunScope(repository: project)
        let current = ProjectsView.runScope(project: project, filters: WorkFilters(names: shown.filters))
        let control = RunControlModel(capture: snapshot.runControl ?? .init(), now: snapshot.now)
        let review = RunReview(queue: snapshot.queue, scope: scope, poolLimit: 2,
                               unavailable: ProjectsView.unavailable(in: snapshot))
        return ZStack(alignment: state == .setup ? .topTrailing : .center) {
            workspace136(snapshot, shown, project: project)
            Color.black.opacity(0.28)
            Group {
                if state == .setup {
                    VStack(alignment: .leading, spacing: 10) {
                        WorkReachLines(lines: ProjectsView.workReach(
                            model, scope: scope, queue: snapshot.queue, bound: control.bound, selected: place.selection))
                        RunControl(model: control, ledger: snapshot.ledger, reviewSelection: {})
                    }
                    .padding(14)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
                    .padding(.top, 64)
                    .padding(.trailing, 21)
                } else {
                    RunScopeReviewView(
                        model: RunScopeReviewModel(review: review, mode: control.reviewMode, bound: control.bound,
                                                   projects: model.projects,
                                                   check: RunScopeCheck.check(review, in: snapshot, within: current)),
                        canStart: true)
                }
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        }
    }

    /// One designed state of the `polish-172` review of a lane run.
    enum Scope172 {
        case folded, open, stale, list
    }

    /// A `polish-172` capture: alpha's Lanes tab with WORKSPACE open under its checked review, or
    /// the queue searched to one row of that lane.
    /// The states S-184's captures show.
    enum Totals184 { case lanes, lane, roadmap, release }

    /// An S-184 capture: Projects in all projects with the inspector on the opened tab's, lane's or
    /// release's summary, as it is until an item is chosen. alpha's S-139 stays selected throughout.
    private static func polish184(_ snapshot: CroisquesseinSnapshot, _ state: Totals184) -> some View {
        let alpha = "example/alpha"
        let tab: ProjectTab = state == .lanes || state == .lane ? .lanes : .roadmap
        return workspace136(snapshot, ProjectPlace(tab: tab, selection: "alpha/S-139"),
                            release: state == .release ? ReleaseKey(repository: alpha, version: "v1.5.0") : nil)
            .environment(\.captureLane, state == .lane ? LaneKey(repository: alpha, lane: "HISTORY") : nil)
            .environment(\.captureCount, state == .lane ? .state(.held) : nil)
            .environment(\.captureSummary, true)
    }

    /// The states S-185's captures show.
    enum Counts185 { case overview, none, list }
    /// An S-185 capture: Overview in the window with beta last opened, as S-161 draws it, with no
    /// question left for `.none`; or what its blocked count opens, every project's rows waiting on
    /// a decision, with Back to Overview above them.
    private static func polish185(_ snapshot: CroisquesseinSnapshot, _ state: Counts185) -> some View {
        let memory = WorkspaceMemory(view: Navigation.overview, project: Workspace161.last)
        switch state {
        case .overview:
            return AnyView(MainWindow.workspaceCapture(snapshot, selection: Navigation.overview, run: .running, memory: memory))
        case .none:
            var asked = snapshot
            asked.queue.decisions = []
            asked.inbox = InboxState(entries: asked.inbox.entries.filter { $0.kind != .deferredDecision })
            return AnyView(MainWindow.workspaceCapture(asked, selection: Navigation.overview, run: .running, memory: memory))
        case .list:
            let navigation = Navigation(memory: memory)
            navigation.openList(project: nil, state: .waitingOnDecision)
            navigation.item = "beta/S-21"
            return AnyView(MainWindow.workspaceCapture(snapshot, selection: Navigation.projects, run: .running,
                                                       memory: navigation.memory, returnsToOverview: true))
        }
    }
    private static func polish172(_ snapshot: CroisquesseinSnapshot, _ state: Scope172) -> some View {
        let project = "example/alpha"
        let lane = LaneKey(repository: project, lane: "WORKSPACE")
        let scope = ProjectsView.runScope(project: project, filters: WorkFilters(), lane: lane) ?? RunScope(repository: project)
        let review = RunReview(queue: snapshot.queue, scope: scope, poolLimit: 2, unavailable: ProjectsView.unavailable(in: snapshot))
        var shown = snapshot
        if state == .stale { shown.queue.items.removeAll { $0.id == "alpha/S-141" } }
        let projects = Array(Set(snapshot.queue.items.map(\.repository))).sorted()
        let model = RunScopeReviewModel(review: review, mode: .unattended, bound: .items(3), projects: projects,
                                        check: RunScopeCheck.check(review, in: shown))
        return ZStack {
            if state == .list {
                workspace136(snapshot, ProjectPlace(filters: ["lane=WORKSPACE"], search: "S-140"), project: project)
            } else {
                workspace136(shown, ProjectPlace(tab: .lanes), project: project).environment(\.captureLane, lane)
                Color.black.opacity(0.28)
                RunScopeReviewView(model: model, canStart: true, exclusionsOpen: state == .open)
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
            }
        }
    }

    /// One designed state of the `workspace-141` review's mode and bound.
    enum Review141 {
        case attended, deadline, noReset, invalid, manual
    }

    /// A `workspace-141` capture: alpha's Lanes tab with WORKSPACE open and over it the review of a
    /// run of that lane, with its mode, bound and the resets it can be scheduled at.
    private static func workspace141(_ snapshot: CroisquesseinSnapshot, _ state: Review141) -> some View {
        let project = "example/alpha"
        let lane = LaneKey(repository: project, lane: "WORKSPACE")
        let now = snapshot.now ?? Date(timeIntervalSince1970: 0)
        let control: RunControlState = switch state {
        case .attended: RunControlState(mode: .attended, itemCount: 3)
        case .deadline: RunControlState(mode: .unattended, boundKind: .until, deadline: now.addingTimeInterval(2.5 * 3600))
        case .noReset: RunControlState(mode: .unattended, boundKind: .until, deadline: now.addingTimeInterval(1.5 * 3600))
        case .invalid: RunControlState(mode: .attended, itemCount: 0)
        case .manual: RunControlState(mode: .manual, itemCount: 3)
        }
        let model = RunControlModel(capture: control, now: snapshot.now, ledger: snapshot.ledger)
        let scope = ProjectsView.runScope(project: project, filters: WorkFilters(), lane: lane) ?? RunScope(repository: project)
        let review = RunReview(queue: snapshot.queue, scope: scope, poolLimit: 2)
        let projects = Array(Set(snapshot.queue.items.map(\.repository))).sorted()
        let canStart = model.boundValid && model.mode != .manual && !review.candidates.isEmpty
        return ZStack {
            workspace136(snapshot, ProjectPlace(tab: .lanes), project: project, release: nil)
                .environment(\.captureLane, lane)
            Color.black.opacity(0.28)
            RunScopeReviewView(
                model: RunScopeReviewModel(review: review, mode: model.reviewMode, bound: model.bound, projects: projects),
                canStart: canStart, control: model, resetsOpen: true)
                .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        }
    }

    private static func review139(_ item: QueueItem, _ state: Review139) -> DispatchPreview {
        let target = DispatchPreview.Target(item)
        let codexChosen = DispatchPreview.Account(provider: .codex, chosen: true, excluded: false, note: nil)
        let claudePaused = DispatchPreview.Account(provider: .claudeCode, chosen: false, excluded: true, note: "paused")
        let worker = DispatchPreview.Worker(
            cliDefault: false, model: "gpt-5.5-codex", effort: "high", units: 1, route: "capable", cliVersion: "0.173.0")
        switch state {
        case .automatic, .started, .changed:
            return DispatchPreview(target: target, choice: .automatic, account: .codex,
                                   accounts: [claudePaused, codexChosen], running: 1, workerLimit: 2, worker: worker)
        case .paused:
            return DispatchPreview(
                target: target, choice: .explicit(.claudeCode), account: .claudeCode,
                accounts: [DispatchPreview.Account(provider: .claudeCode, chosen: true, excluded: true, note: "paused"),
                           DispatchPreview.Account(provider: .codex, chosen: false, excluded: false, note: nil)],
                refusals: ["paused"], running: 1, workerLimit: 2, worker: DispatchPreview.Worker(cliDefault: true))
        case .collision:
            var fallback = worker
            fallback.effort = nil
            fallback.effortFallback = true
            return DispatchPreview(
                target: target, choice: .automatic, account: .codex, accounts: [claudePaused, codexChosen],
                collisions: ["S-12: overlapping owned paths Sources/Board/DispatchReview.swift and Sources/Board/"],
                running: 2, workerLimit: 2, tier: 3, tierOverride: 3, worker: fallback)
        case .duplicate:
            return DispatchPreview(
                target: target, choice: .automatic, account: .codex, accounts: [claudePaused, codexChosen],
                skipped: ["not in the current version"], orderNext: "S-139", running: 1, workerLimit: 2, worker: worker)
        case .waiting:
            return DispatchPreview(
                target: target, choice: .automatic, account: nil,
                accounts: [claudePaused, DispatchPreview.Account(provider: .codex, chosen: false, excluded: true, note: "paused")],
                wait: ItemWait.noKnownReset.description, running: 0, workerLimit: 2)
        case .remoteCI:
            return DispatchPreview(
                target: target, choice: .explicit(.codex), account: .codex,
                accounts: [claudePaused, codexChosen],
                refusals: ["remote CI saturated (macos-latest: 12 queued, threshold 5)"], running: 1, workerLimit: 2,
                remoteCIOverride: "remote CI saturated (macos-latest: 12 queued, threshold 5)", worker: worker)
        }
    }

    /// The `workspace-142` states.
    enum Inbox142 { case triage, resolved, refused, empty }

    /// The runaway stop the `workspace-142` fixture resolves or refuses.
    static let stop142 = "item:alpha/S-23"

    /// A `workspace-142` capture: the window on the Inbox, with the sidebar's badge.
    private static func workspace142(_ snapshot: CroisquesseinSnapshot, _ state: Inbox142) -> some View {
        var snapshot = snapshot
        let inbox = snapshot.inbox
        switch state {
        case .triage:
            break
        case .resolved:
            snapshot.inbox = InboxState(entries: inbox.entries.filter { $0.id != stop142 }, actionStatus: inbox.actionStatus)
        case .refused:
            // The stop's worker finished before the requeue arrived: the same request is now a
            // built result, which offers no requeue.
            let entries = inbox.entries.map { entry in
                entry.id != stop142 ? entry : InboxItem(
                    id: entry.id, kind: .built, subject: entry.subject, title: entry.title, repository: entry.repository,
                    at: entry.at, reason: "The worker finished after the stop and is waiting for acceptance.",
                    lastOutput: entry.lastOutput, snapshotDiff: entry.snapshotDiff, blockedItems: entry.blockedItems,
                    attempt: entry.attempt)
            }
            snapshot.inbox = InboxState(entries: entries, actionStatus: inbox.actionStatus.merging(
                [stop142: .refused(InboxActionError.notOffered.description)]) { $1 })
        case .empty:
            snapshot.inbox = InboxState()
        }
        return MainWindow.workspaceCapture(snapshot, selection: Navigation.inbox, run: .idle)
    }

    /// The `workspace-143` states: Decisions or the Inbox with a question open, or no questions.
    enum Question143 {
        case decisions(String?)
        case inbox(String)
        case empty
    }

    /// A `workspace-143` capture: the window on Decisions or the Inbox, with the question open as
    /// the window's navigation would have it.
    private static func workspace143(_ snapshot: CroisquesseinSnapshot, _ state: Question143) -> some View {
        var snapshot = snapshot
        let navigation: Navigation
        switch state {
        case .decisions(let question):
            navigation = Navigation(view: Navigation.questions, item: question)
        case .inbox(let question):
            navigation = Navigation(view: Navigation.inbox, item: question)
        case .empty:
            snapshot.inbox = InboxState(entries: snapshot.inbox.entries.filter { $0.kind != .deferredDecision })
            snapshot.queue.decisions = []
            navigation = Navigation(view: Navigation.questions)
        }
        return MainWindow.workspaceCapture(snapshot, selection: navigation.view ?? Navigation.questions, run: .idle)
            .environment(\.navigation, navigation)
    }

    /// A `recovery-194` capture (S-194): the window on Decisions with `question` open, its answer in `status`.
    static func recovery194(
        _ snapshot: CroisquesseinSnapshot, question: String, status: InboxActionStatus? = nil
    ) -> some View {
        var snapshot = snapshot
        if let status {
            let inbox = snapshot.inbox
            snapshot.inbox = InboxState(entries: inbox.entries, actionStatus: inbox.actionStatus.merging([question: status]) { $1 },
                                        answered: inbox.answered, discussions: inbox.discussions)
        }
        return MainWindow.workspaceCapture(snapshot, selection: Navigation.questions, run: .idle)
            .environment(\.navigation, Navigation(view: Navigation.questions, item: question))
    }

    /// The `workspace-144` states (S-144): D-70 open on Decisions with its answer in a given state,
    /// in the Inbox, with an option chosen, an answer reopened, or no answers yet.
    enum Answer144 {
        case decisions(InboxActionStatus?)
        case inbox
        case chosen
        case answered(String)
        case noAnswers
    }

    /// A `workspace-144` capture: the window as its navigation would have it, or Decisions alone
    /// where the state is one the window cannot be told to draw.
    @ViewBuilder private static func workspace144(_ snapshot: CroisquesseinSnapshot, _ state: Answer144) -> some View {
        let d70 = "decision:example/alpha:D-70"
        switch state {
        case .decisions(let status):
            let snapshot = status.map { status in
                var snapshot = snapshot
                snapshot.inbox = InboxState(
                    entries: snapshot.inbox.entries, actionStatus: [d70: status], answered: snapshot.inbox.answered)
                return snapshot
            } ?? snapshot
            let navigation = Navigation(view: Navigation.questions, item: d70)
            MainWindow.workspaceCapture(snapshot, selection: Navigation.questions, run: .idle)
                .environment(\.navigation, navigation)
        case .inbox:
            MainWindow.workspaceCapture(snapshot, selection: Navigation.inbox, run: .idle)
                .environment(\.navigation, Navigation(view: Navigation.inbox, item: d70))
        case .chosen:
            DecisionsView(snapshot: snapshot, captureDraft: "Keep 30 days")
                .environment(\.navigation, Navigation(view: Navigation.questions, item: d70))
        case .answered(let entry):
            let id = snapshot.inbox.answered.first { $0.entry.id == entry }?.id
            MainWindow.workspaceCapture(snapshot, selection: Navigation.questions, run: .idle)
                .environment(\.navigation, Navigation(view: Navigation.questions, item: id))
        case .noAnswers:
            let empty: CroisquesseinSnapshot = {
                var snapshot = snapshot
                snapshot.inbox = InboxState(entries: snapshot.inbox.entries, actionStatus: snapshot.inbox.actionStatus)
                return snapshot
            }()
            DecisionsView(snapshot: empty, captureDraft: nil, answered: true)
                .environment(\.navigation, Navigation(view: Navigation.questions))
        }
    }

    /// The `workspace-145` states (S-145): alpha's D-04 discussed, in the Inbox, with a third turn
    /// in a given state, beta's same-numbered question not yet discussed, or a ruling being written.
    enum Discussion145 {
        case discussed
        case inbox
        case start
        case third(DiscussionTurn.State)
        case record
    }

    /// A `workspace-145` capture: Decisions as the window draws it, with the field's words drawn in
    /// place of a person typing them.
    @ViewBuilder private static func workspace145(_ snapshot: CroisquesseinSnapshot, _ state: Discussion145) -> some View {
        let alpha = "decision:example/alpha:D-04"
        let navigation = Navigation(view: Navigation.questions, item: alpha)
        switch state {
        case .discussed:
            DecisionsView(snapshot: snapshot, captureDraft: nil,
                          discussionDraft: "Would Apache 2.0 cost the plugin authors anything extra?")
                .environment(\.navigation, navigation)
        case .inbox:
            MainWindow.workspaceCapture(snapshot, selection: Navigation.inbox, run: .idle)
                .environment(\.navigation, Navigation(view: Navigation.inbox, item: alpha))
        case .start:
            DecisionsView(snapshot: snapshot, captureDraft: nil,
                          discussionDraft: "Does beta ship anything the core's MIT licence does not cover?")
                .environment(\.navigation, Navigation(view: Navigation.questions, item: "decision:example/beta:D-04"))
        case .third(let turnState):
            let snapshot = discussion145(snapshot, alpha, third: turnState)
            DecisionsView(snapshot: snapshot, captureDraft: nil,
                          discussionDraft: "Would Apache 2.0 cost the plugin authors anything extra?")
                .environment(\.navigation, navigation)
        case .record:
            DecisionsView(snapshot: snapshot, captureDraft: "MIT, the same as the core.")
                .environment(\.navigation, navigation)
        }
    }

    /// `snapshot` with a third turn in `entry`'s discussion, in `state`.
    private static func discussion145(
        _ snapshot: CroisquesseinSnapshot, _ entry: String, third state: DiscussionTurn.State
    ) -> CroisquesseinSnapshot {
        var snapshot = snapshot
        let earlier = snapshot.inbox.discussion(entry)?.turns ?? []
        let last = earlier.last
        let now = snapshot.now ?? last?.askedAt ?? Date(timeIntervalSince1970: 0)
        let turn = DiscussionTurn(
            number: earlier.count + 1, prompt: "Would Apache 2.0 cost the plugin authors anything extra?",
            provider: last?.provider, conversation: last?.conversation, state: state,
            askedAt: now, endedAt: state == .replying ? nil : now)
        snapshot.inbox = InboxState(
            entries: snapshot.inbox.entries, actionStatus: snapshot.inbox.actionStatus, answered: snapshot.inbox.answered,
            discussions: snapshot.inbox.discussions.filter { $0.entry != entry }
                + [QuestionDiscussion(entry: entry, turns: earlier + [turn])])
        return snapshot
    }

    /// The `workspace-146` states (S-146): one request in the Inbox, the candidate beside the filed
    /// improvement, a return's reason written, a request with a status, or a result in Projects.
    enum Review146 {
        case inbox(String)
        case filed
        case returning
        case status(String, InboxActionStatus)
        case results
    }

    /// The built result the `workspace-146` fixture accepts or returns.
    static let review146 = "item:alpha/S-41"

    /// A `workspace-146` capture: the window on the Inbox with only the request a state concerns, so
    /// it fits, or Projects' Results on the merge-bound attempt.
    @ViewBuilder private static func workspace146(_ snapshot: CroisquesseinSnapshot, _ state: Review146) -> some View {
        let only = { (ids: Set<String>, status: [String: InboxActionStatus], filed: Bool) -> CroisquesseinSnapshot in
            var shown = snapshot
            shown.inbox = InboxState(entries: snapshot.inbox.entries.filter { ids.contains($0.id) }, actionStatus: status)
            if !filed { shown.improvements = nil }
            return shown
        }
        switch state {
        case .inbox(let id):
            MainWindow.workspaceCapture(only([id], [:], false), selection: Navigation.inbox, run: .idle)
                .environment(\.navigation, Navigation(view: Navigation.inbox, item: id))
        case .filed:
            let candidate = snapshot.inbox.entries.first { $0.kind == .improvementCandidate }?.id ?? ""
            MainWindow.workspaceCapture(only([candidate], [:], true), selection: Navigation.inbox, run: .idle)
        case .returning:
            InboxView.returnEditorCapture(
                only([review146], [:], false), reason: "The preview drops the attempt number on narrow windows.")
                .environment(\.navigation, Navigation(view: Navigation.inbox, item: review146))
        case .status(let id, let status):
            MainWindow.workspaceCapture(only([id], [id: status], false), selection: Navigation.inbox, run: .idle)
                .environment(\.navigation, Navigation(view: Navigation.inbox, item: id))
        case .results:
            MainWindow.workspaceCapture(
                snapshot, selection: Navigation.projects, run: .idle,
                memory: .capture132(ProjectPlace(
                    selection: Navigation.resultKey("00000000-0000-4000-8000-000000000277"), results: true),
                    project: "example/alpha"))
        }
    }

    /// The `workspace-147` states (S-147): Sessions as the fixture has it, at the interruption, with
    /// an attempt opened from the Inbox, the resumed worker's result in Results, idle, or idle with
    /// a booked start.
    enum Sessions147 {
        case running
        case interrupted
        case focus(String)
        case result
        case idle
        case scheduled
    }

    /// The parked attempt the `workspace-147` Inbox opens in Sessions, by its stored execution.
    static let stopped147 = Navigation.resultKey("00000000-0000-4000-8000-000000000477")
    /// A stopped attempt only the store still holds, from an earlier run.
    static let stored147 = Navigation.resultKey("00000000-0000-4000-8000-000000000460")
    /// The resumed worker's final attempt.
    static let final147 = "00000000-0000-4000-8000-000000000451"

    /// A `workspace-147` capture: Sessions on the fixture's run, or Projects' Results on the
    /// resumed worker's final attempt once it has finished and left Sessions.
    @ViewBuilder private static func workspace147(_ snapshot: CroisquesseinSnapshot, _ state: Sessions147) -> some View {
        let idle = { () -> CroisquesseinSnapshot in
            var shown = snapshot
            shown.sessions = SessionsState()
            return shown
        }
        switch state {
        case .running:
            MainWindow.workspaceCapture(snapshot, selection: Navigation.sessions, run: .running)
        case .interrupted:
            MainWindow.workspaceCapture(interrupted147(snapshot), selection: Navigation.sessions, run: .running)
        case .focus(let key):
            MainWindow.workspaceCapture(snapshot, selection: Navigation.sessions, run: .running)
                .environment(\.navigation, Navigation(view: Navigation.sessions, item: key))
        case .result:
            MainWindow.workspaceCapture(
                finished147(snapshot), selection: Navigation.projects, run: .running,
                memory: .capture132(ProjectPlace(selection: Navigation.resultKey(final147), results: true),
                                    project: "example/beta"))
        case .idle:
            MainWindow.workspaceCapture(idle(), selection: Navigation.sessions, run: .idle)
        case .scheduled:
            MainWindow.workspaceCapture(idle(), selection: Navigation.sessions, run: .scheduled)
        }
    }

    /// The fixture at the interruption: the resumed worker's first session has stopped at its
    /// account's limit and is on its way to Codex, with no replacement yet.
    static func interrupted147(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var shown = snapshot
        shown.sessions.sessions = snapshot.sessions.sessions.map { session in
            guard session.item == "beta/S-50", var first = session.earlier.first else { return session }
            first.handoff?.state = .travelling
            return first
        }
        return shown
    }

    /// The fixture after the resumed worker finished: its row has left Sessions.
    static func finished147(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var shown = snapshot
        shown.sessions.sessions.removeAll { $0.item == "beta/S-50" }
        return shown
    }

    enum Sessions148 {
        case gate
        case inbox
        case milestone
        case replanned
        case unattended
    }

    /// The `workspace-148` fixture's earlier unattended run, whose milestones were logged.
    static let unattended148 = "run-20261217T200000Z"

    /// A `workspace-148` capture: the attended run's review in Sessions, opened on its run as the
    /// Inbox opens it, or the Inbox listing it.
    @ViewBuilder private static func workspace148(_ snapshot: CroisquesseinSnapshot, _ state: Sessions148) -> some View {
        let run = snapshot.hostedRun?.run
        switch state {
        case .gate:
            MainWindow.workspaceCapture(snapshot.listingPendingReview(), selection: Navigation.sessions, run: .running)
                .environment(\.navigation, Navigation(view: Navigation.sessions, item: run))
        case .inbox:
            MainWindow.workspaceCapture(snapshot.listingPendingReview(), selection: Navigation.inbox, run: .running)
        case .milestone:
            MainWindow.workspaceCapture(milestone148(snapshot).listingPendingReview(), selection: Navigation.sessions,
                                        run: .running)
                .environment(\.navigation, Navigation(view: Navigation.sessions, item: run))
        case .replanned:
            MainWindow.workspaceCapture(replanned148(snapshot).listingPendingReview(), selection: Navigation.sessions,
                                        run: .running)
                .environment(\.navigation, Navigation(view: Navigation.sessions, item: run))
        case .unattended:
            MainWindow.workspaceCapture(unattendedRun148(snapshot), selection: Navigation.sessions, run: .running)
                .environment(\.navigation, Navigation(view: Navigation.sessions, item: unattended148))
        }
    }

    /// The fixture at its first milestone: three items taken, two awaiting acceptance.
    static func milestone148(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var shown = snapshot
        let gate = gate148(snapshot)
        shown.runCheckpoint = RunCheckpoint(number: 2, content: .digest(MilestoneDigest(
            taken: 3, sinceGate: 3, intervalReached: true, decisions: gate?.decisions ?? [],
            awaitingAcceptance: [
                GateRow(id: "S-901", title: "Index the audit records", repository: "example/alpha",
                        nextAction: "Review the captured audit list."),
                GateRow(id: "S-903", title: "Record manual hand-offs", repository: "example/beta"),
            ])))
        return shown
    }

    /// The fixture after Replan at the milestone: the next review's plan, changed.
    static func replanned148(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var shown = snapshot
        guard var gate = gate148(snapshot) else { return shown }
        gate.plan = [
            GateRow(id: "S-904", title: "Show the last queue refresh", repository: "example/alpha"),
            GateRow(id: "S-902", title: "Show waits on the board", repository: "example/alpha"),
        ]
        gate.bound = .items(2)
        shown.runCheckpoint = RunCheckpoint(number: 3, content: .gate(gate))
        return shown
    }

    /// The fixture with its run unattended: it waits on no review, and its milestones are logged.
    static func unattendedRun148(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var shown = snapshot
        if let request = snapshot.hostedRun?.request {
            shown.hostedRun?.request = RunRequest(mode: .unattended, bound: request.bound, scope: request.scope)
        }
        shown.runCheckpoint = nil
        return shown
    }

    enum Sessions149 {
        case running, confirm, stopped, paused, afterCurrent, ended, runaway
    }

    /// The `workspace-149` worker whose clean stop the captures confirm and then show.
    static let stopped149 = "alpha/S-42"
    /// The runaway stop the `workspace-149` Inbox opens in Sessions.
    static let runaway149 = "item:alpha/S-38"

    /// A `workspace-149` capture: Sessions with its stop and pause controls in one of their states.
    @ViewBuilder private static func workspace149(_ snapshot: CroisquesseinSnapshot, _ state: Sessions149) -> some View {
        switch state {
        case .running:
            MainWindow.workspaceCapture(snapshot, selection: Navigation.sessions, run: .running)
        case .confirm:
            MainWindow.workspaceCapture(snapshot, selection: Navigation.sessions, run: .running)
                .environment(\.sessionStopChoice, workerStop149(snapshot))
        case .stopped:
            MainWindow.workspaceCapture(stoppedWorker149(snapshot), selection: Navigation.sessions, run: .running)
        case .paused:
            MainWindow.workspaceCapture(paused149(snapshot), selection: Navigation.sessions, run: .running)
        case .afterCurrent:
            MainWindow.workspaceCapture(stopping149(snapshot, .afterCurrent), selection: Navigation.sessions,
                                        run: .running)
        case .ended:
            MainWindow.workspaceCapture(ended149(snapshot), selection: Navigation.sessions, run: .running)
        case .runaway:
            MainWindow.workspaceCapture(snapshot, selection: Navigation.sessions, run: .running)
                .environment(\.navigation, request149(snapshot, runaway149))
        }
    }

    /// The clean stop of the fixture's `stopped149` worker, by its execution.
    static func workerStop149(_ snapshot: CroisquesseinSnapshot) -> SessionStops.Choice? {
        SessionRunsModel(snapshot: snapshot).workers.first { $0.item == stopped149 }.flatMap(SessionStops.choice(for:))
    }

    /// The fixture once `stopped149` has been stopped cleanly: its session ended, killed, while its
    /// peer runs on and the run is still running.
    static func stoppedWorker149(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var shown = snapshot
        shown.sessions.sessions = snapshot.sessions.sessions.map { session in
            guard session.item == stopped149 else { return session }
            var stopped = session
            stopped.status = .stopped
            stopped.endedAt = snapshot.now
            stopped.exit = ExitClass.killed.name
            stopped.lease = .none
            stopped.tail = Array(session.tail.suffix(2)) + ["Stopped cleanly"]
            return stopped
        }
        return shown
    }

    /// The fixture with new work paused on every account; both workers still run.
    static func paused149(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var shown = snapshot
        shown.accounts.accounts = snapshot.accounts.accounts.map { Account(provider: $0.provider, paused: true) }
        return shown
    }

    /// The fixture with `request` asked of its run, which is still running.
    static func stopping149(_ snapshot: CroisquesseinSnapshot, _ request: RunStopRequest) -> CroisquesseinSnapshot {
        var shown = snapshot
        shown.hostedRun?.stopping = true
        shown.hostedRun?.stopRequest = request
        return shown
    }

    /// The fixture after Stop now: the run has ended with its reason and its workers have left.
    static func ended149(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var shown = snapshot
        shown.hostedRun?.running = false
        shown.hostedRun?.stopping = false
        shown.hostedRun?.stopRequest = .now
        shown.hostedRun?.stop = RunStop(
            kind: .maintainer, reason: "the maintainer stopped the run", at: snapshot.now ?? Date(timeIntervalSince1970: 0),
            taken: 2)
        shown.sessions = SessionsState()
        return shown
    }

    /// Sessions as the Inbox opens the request `id`.
    static func request149(_ snapshot: CroisquesseinSnapshot, _ id: String) -> Navigation {
        let navigation = Navigation(view: Navigation.inbox)
        if let entry = snapshot.inbox.entries.first(where: { $0.id == id }) { navigation.open(entry.target) }
        return navigation
    }

    private static func gate148(_ snapshot: CroisquesseinSnapshot) -> RunGate? {
        if case .gate(let gate)? = snapshot.runCheckpoint?.content { return gate }
        return nil
    }

    /// The selection key of the `workspace-138` fixture's attempt `number`.
    static func result138(_ number: Int) -> String {
        Navigation.resultKey(String(format: "00000000-0000-4000-8000-%012d", 100 + number))
    }

    /// The selection key of the `workspace-137` fixture's attempt `number`.
    static func result137(_ number: Int) -> String {
        Navigation.resultKey(String(format: "00000000-0000-4000-8000-%012d", number))
    }

    /// Every `--view` name, in catalog order.
    public static var names: [String] { entries.map(\.name) }

    /// The entry called `name`, if any.
    public static func entry(named name: String) -> CatalogEntry? {
        entries.first { $0.name == name }
    }

    /// The views the main window's sidebar lists, in catalog order.
    public static var mainViews: [CatalogEntry] {
        entries.filter {
            if case .sidebar = $0.placement { true } else { false }
        }
    }

    /// Each sidebar group's destinations, in order (S-130). A destination keeps its current name
    /// until the slice that gives it its final one lands; one no group names goes under Management.
    static let groupOrder: [SidebarGroup: [String]] = [
        .workspace: [Navigation.overview, Navigation.projects, Navigation.sessions],
        .attention: ["inbox", Navigation.questions, "decisions"],
        .management: ["accounts", "metrics", "config", Navigation.settings],
    ]

    /// The sidebar: each group that has destinations, with them in the group's order.
    public static var sidebarSections: [SidebarSection] {
        let views = mainViews
        return SidebarGroup.allCases.compactMap { group in
            let named = groupOrder[group] ?? []
            let listed = named.compactMap { name in views.first { $0.name == name } }
            let rest = group == .management
                ? views.filter { view in !groupOrder.values.contains { $0.contains(view.name) } }
                : []
            let entries = listed + rest
            return entries.isEmpty ? nil : SidebarSection(group: group, entries: entries)
        }
    }
}

/// A heading in the main window's sidebar (S-130).
public enum SidebarGroup: String, CaseIterable, Sendable {
    case workspace, attention, management

    public func title(bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text("workspace.group.\(rawValue)", bundle: bundle)
    }
}

/// One sidebar group and its destinations.
public struct SidebarSection: Identifiable {
    public let group: SidebarGroup
    public let entries: [CatalogEntry]

    public var id: SidebarGroup { group }
}

extension WorkspaceMemory {
    /// The `workspace-131` captures' memory: both fixture projects pinned, each at its own `B-26`.
    static func capture131(
        project: String?, pinned: [String] = ["example/alpha", "example/beta"], collapsed: Bool = false
    ) -> WorkspaceMemory {
        WorkspaceMemory(
            view: Navigation.projects, project: project, pinned: pinned, pinsCollapsed: collapsed,
            places: [
                "example/alpha": ProjectPlace(selection: "alpha/B-26"),
                "example/beta": ProjectPlace(selection: "beta/B-26"),
                WorkspaceMemory.allProjects: ProjectPlace(selection: "beta/B-26"),
            ])
    }
}

extension WorkspaceMemory {
    /// The `workspace-132` captures' memory: `place` for `project`, all projects unless named.
    static func capture132(_ place: ProjectPlace, project: String? = nil) -> WorkspaceMemory {
        WorkspaceMemory(view: Navigation.projects, project: project,
                        places: [project ?? WorkspaceMemory.allProjects: place])
    }
}

extension CroisquesseinSnapshot {
    /// `self` from a store that is not open: no result history at all (`workspace-137-unavailable`).
    static func withoutResults(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = snapshot
        state.results = nil
        return state
    }

    /// `self` after its queue command failed five minutes after the last good read, which it keeps:
    /// the `workspace-133-stale` capture.
    static func staleQueue(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = snapshot
        let now = state.now ?? Date(timeIntervalSince1970: 0)
        state.queue.queueRead = CommandRead(
            isSet: true, readAt: now.addingTimeInterval(-300),
            failure: CommandFailure(at: now, problem: .exited(
                2, stderr: "queue: cannot read origin/master: fatal: unable to access the remote")))
        return state
    }
}

/// S-154's capture variants over `workspace-154.json`, each a change to the fixture's snapshot.
enum Workspace154 {
    /// The folder the corrected search path adds, where Codex is found.
    static let fixtureFolder = "~/Developer/fixture-bin"

    /// Codex's search path corrected and its CLI found, at 09:16, after its 30-minute floor.
    static func corrected(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = snapshot
        state.now = date("2026-12-18T09:16:00Z")
        if var setup = state.config.setup {
            setup.searchPath.folders.append(fixtureFolder)
            setup.clis = setup.clis.map { entry in
                entry.provider == .codex
                    ? CLIEntry(provider: .codex, status: .found(path: fixtureFolder + "/codex", version: "0.0.2-fixture"))
                    : entry
            }
            state.config.setup = setup
        }
        return state
    }

    /// The corrected state after Codex's rerun passed: its status alone changed.
    static func passed(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = corrected(snapshot)
        state.config.tools = state.config.tools.map { tool in
            guard tool.provider == .codex else { return tool }
            var passed = tool
            passed.status = .configured
            passed.reason = nil
            passed.lastRun = state.now
            passed.nextAllowed = state.now?.addingTimeInterval(Canary.interval)
            return passed
        }
        let inbox = state.inbox
        state.inbox = InboxState(
            entries: inbox.entries.filter { $0.kind != .failedCanary }, actionStatus: inbox.actionStatus,
            answered: inbox.answered, discussions: inbox.discussions)
        return state
    }

    /// Claude Code due after a render that changed its rules, beside Codex still failed.
    static func due(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = snapshot
        state.config.tools = state.config.tools.map { tool in
            guard tool.provider == .claudeCode else { return tool }
            var due = tool
            due.status = .due
            return due
        }
        return state
    }

    /// A rerun the service refused and a settle time typed as words: both kept in view.
    static let refused = ConfigCaptureState(
        focus: .codex,
        fieldRefusals: ["source.settle": ConfigSetupModel.Refusal.seconds(typed: "soon").text()],
        checkRefusals: [.codex: WorkspaceStrings.rerunRefused("the store could not be written")])

    private static func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text) ?? Date(timeIntervalSince1970: 0)
    }
}

/// S-155's capture variants over `workspace-155.json`.
/// S-156: the Settings states the `workspace-156` captures draw.
@MainActor
enum Workspace156 {
    /// The service as the fixture's moment found it: running since 07:00.
    static func running(_ snapshot: CroisquesseinSnapshot) -> ServiceStatus {
        let now = snapshot.now ?? Date(timeIntervalSince1970: 0)
        return .running(EngineIdentity(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000156") ?? UUID(), processID: 4156,
            startedAt: now.addingTimeInterval(-7200)))
    }

    /// Quiet from 22:30 until 06:15 the next morning, with the all-cooling alert let through.
    static let overnight = NotificationSettings(
        quietHoursEnabled: true, startMinute: 22 * 60 + 30, endMinute: 6 * 60 + 15,
        allowedDuringQuietHours: [.allAccountsCooling], morningSummaryMinute: 7 * 60 + 45)

    enum Variant { case unregistered, registered, quiet, offline }

    static func state(_ variant: Variant, snapshot: CroisquesseinSnapshot = .empty) -> InstallationCaptureState {
        switch variant {
        case .unregistered:
            InstallationCaptureState(service: running(snapshot), login: .notRegistered, startsAtLogin: false)
        case .registered:
            InstallationCaptureState(service: running(snapshot), login: .enabled)
        case .quiet:
            InstallationCaptureState(service: running(snapshot), login: .enabled, permission: .denied, notifications: overnight)
        case .offline:
            InstallationCaptureState(
                service: .unavailable("the connection to the background service was interrupted"), login: .enabled,
                notifications: overnight)
        }
    }

    /// The window on Settings, with the fixture's run still working.
    static func window(_ snapshot: CroisquesseinSnapshot, _ variant: Variant, failed: Bool = false) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.settings, run: .running, failed: failed)
            .environment(\.installationCapture, state(variant, snapshot: snapshot))
    }

    /// The Settings command's window: the same form, alone. Capture it at the window's size.
    static func command(_ variant: Variant) -> some View {
        InstallationSettingsCapture(state: state(variant))
    }
}

enum Workspace155 {
    /// The folder typed for example/alpha's merge queue: relative, so it is refused before it is sent.
    static let refusedFolder = "lockkeeper/alpha"

    /// example/alpha's status folder retyped as a relative path: refused, the stored row kept.
    static var refused: ConfigCaptureState {
        ConfigCaptureState(fieldRefusals: [
            "\(ConfigRunSection.mergeQueue.rawValue).example/alpha":
                MergeQueueSettingsSection.Strings.string(MergeQueueSettingsSection.Strings.refusalKey(.relativeHome)),
        ])
    }

    /// One value changed in each group, as Configuration shows them when reopened: a 30-second
    /// grace period, one pull request update and the remote build queue read every 10 minutes.
    static func reopened(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = snapshot
        state.config.setup?.execution.stop.gracePeriod = 30
        state.config.setup?.landing.outcomes.pullRequestUpdateLimit = 1
        state.config.setup?.integrations.remoteCI.intervalMinutes = 10
        return state
    }
}

/// The `workspace-152` capture variants (S-152), each a change to the fixture's snapshot.
/// S-153's capture variants over `workspace-153.json`.
@MainActor enum Workspace153 {
    /// Accounts → Rules alone on the ground, as the window draws it below remote builds.
    static func rules(_ snapshot: CroisquesseinSnapshot) -> some View {
        AccountRulesPanel(
            model: AccountRulesModel(snapshot: snapshot), enabled: true,
            onEdit: { _ in }, onOrder: { _ in }, onSources: { _ in })
            .padding(AccountsLayout.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.ground)
    }

    /// Codex's rules editor open.
    static func sheet(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = snapshot
        state.rules.sheet = .codex
        return state
    }

    /// Codex's editor after "120" was typed as its reserve: refused, 85% kept.
    static func refused(_ snapshot: CroisquesseinSnapshot) -> AccountRulesDraft {
        let card = AccountRulesModel(snapshot: snapshot).card(.codex)
            ?? AccountCardModel(provider: .codex, hue: AccountCardModel.hue(.codex), anchor: AccountAnchor(provider: .codex),
                                windows: [], cooling: nil, config: .notRun, workersInUse: 0)
        var draft = AccountRulesDraft(card)
        draft.enterReserve("120")
        return draft
    }

    /// Both accounts on place 1.
    static func tied(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = snapshot
        state.rules.order = AccountOrder(places: [.claudeCode: 1, .codex: 1])
        return state
    }
}

enum Workspace152 {
    /// Claude Code ready, its pacing off and nothing refused; Codex resumed and cooling after a
    /// five-hour limit until 11:30.
    case ready
    /// Claude Code's latest read failed with its last good figures kept; Codex with nothing read
    /// yet and the adapter's note; remote builds stale after a failed read.
    case failed
    /// No ledger could be opened, Codex's setup check failed and no remote build command is set.
    case unavailable

    static let cooledUntil = Date(timeIntervalSince1970: 1797507000) // 2026-12-17T11:30:00Z

    func state(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = snapshot
        let now = snapshot.now ?? Date(timeIntervalSince1970: 0)
        switch self {
        case .ready:
            state.rules.usage[.claudeCode].weeklyPacing = false
            state.accounts.accounts = Provider.allCases.map { Account(provider: $0) }
            for index in state.ledger.accounts.indices {
                switch state.ledger.accounts[index].provider {
                case .claudeCode:
                    state.ledger.accounts[index].eligibility = .eligible
                case .codex:
                    state.ledger.accounts[index].cooldown = Cooldown(
                        window: .fiveHour, since: now.addingTimeInterval(-1800), until: Self.cooledUntil, basis: .stated)
                    state.ledger.accounts[index].eligibility = .cooling(until: Self.cooledUntil)
                    state.ledger.accounts[index].nextReset = Self.cooledUntil
                }
            }
        case .failed:
            for index in state.ledger.accounts.indices {
                switch state.ledger.accounts[index].provider {
                case .claudeCode:
                    state.ledger.accounts[index].failure = UsageFailure(
                        at: now.addingTimeInterval(-60),
                        reason: "~/.claude/croisquessein-status.json is not Claude Code's status JSON: "
                            + "rate_limits.five_hour.used_percentage is not a number")
                case .codex:
                    state.ledger.accounts[index] = AccountUsage(
                        provider: .codex, note: "no session logs under ~/.codex/sessions yet")
                }
            }
            state.remoteCI.read.failure = CommandFailure(
                at: now.addingTimeInterval(-120), problem: .exited(1, stderr: "gh: HTTP 502 from api.github.com"))
        case .unavailable:
            state.ledger = LedgerState(unavailable: "the store could not be read: database disk image is malformed")
            state.config.tools = state.config.tools.map { tool in
                var tool = tool
                if tool.provider == .codex {
                    tool.status = .unconfigured
                    tool.reason = "the canary answered with an unknown model"
                }
                return tool
            }
            state.remoteCI = RemoteCIState()
        }
        return state
    }
}

/// The `workspace-160` captures (S-160): the window on Metrics at a place, or on Activity as a
/// selected figure opened it, with Back to Metrics.
@MainActor
enum Workspace160 {
    /// The commit the fixture's Claude Code began using second, and Codex only.
    nonisolated static let newer = "e4f5a6b"

    static func metrics(_ snapshot: CroisquesseinSnapshot, _ place: MetricsPlace) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.metrics, run: .idle)
            .environment(\.captureMetrics, place)
    }

    static func activity(_ snapshot: CroisquesseinSnapshot) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.activity, run: .idle)
            .environment(\.decisionLogFilter, DecisionLogFilter(account: .claudeCode))
            .environment(\.captureActivityReturn, Navigation.metrics)
    }
}

/// The `workspace-161` captures (S-161): Overview in the window in each designed state, and the
/// list one of its counts opens.
@MainActor
enum Workspace161 {
    /// The project the captures last opened, which Overview keeps marked.
    nonisolated static let last = "example/beta"

    enum State { case attention, stale, missing, idle }

    static func overview(_ snapshot: CroisquesseinSnapshot, _ state: State) -> some View {
        let memory = WorkspaceMemory(view: Navigation.overview, project: last)
        switch state {
        case .attention:
            return AnyView(MainWindow.workspaceCapture(snapshot, selection: Navigation.overview, run: .running, memory: memory))
        case .stale:
            return AnyView(MainWindow.workspaceCapture(
                snapshot, selection: Navigation.overview, run: .running, failed: true, memory: memory))
        case .missing:
            let status = WorkspaceStatus(host: "Studio", lastRefresh: nil, failure: "the background service did not answer")
            return AnyView(MainWindow.CaptureBody(
                snapshot: .empty, selection: Navigation.overview, status: status, runControl: nil, memory: WorkspaceMemory()))
        case .idle:
            return AnyView(MainWindow.workspaceCapture(idle(snapshot), selection: Navigation.overview, run: .idle))
        }
    }

    /// Projects on beta, only its rows waiting on an item: what that count on Overview opens.
    static func blocked(_ snapshot: CroisquesseinSnapshot) -> some View {
        let navigation = Navigation()
        navigation.openList(project: last, state: .waitingOnItem)
        return MainWindow.workspaceCapture(snapshot, selection: Navigation.projects, run: .running, memory: navigation.memory)
    }

    /// The fixture with nothing owed, held, running or scheduled: clean idle.
    nonisolated static func idle(_ snapshot: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
        var state = snapshot
        state.inbox = InboxState()
        state.queue.decisions = []
        state.queue.items = state.queue.items.map { item in
            var item = item
            item.waitsOnItems = []
            item.waitsOnDecisions = []
            return item
        }
        state.sessions = SessionsState(sessions: state.sessions.sessions.filter { $0.status == .finished })
        state.hostedRun = nil
        state.runControl?.pending = nil
        return state
    }
}

/// The `workspace-162` captures (S-162): the menu in each state it keeps, and the window where
/// each Mac notification lands when it is opened with the window closed.
@MainActor
enum Workspace162 {
    /// The menu states the slice keeps, each made from the one fixture.
    enum Menu: String, CaseIterable, Sendable {
        case attention, running, cooling, idle

        /// The fixture as the menu reads it in this state: requests owed; none, with work running;
        /// none, nothing running and every account cooling; none, nothing running, nothing cooling.
        nonisolated func snapshot(_ base: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
            var state = base
            guard self != .attention else { return state }
            state.inbox = InboxState()
            guard self != .running else { return state }
            state.sessions = SessionsState(sessions: state.sessions.sessions.filter { $0.status != .running })
            let cooling = state.ledger.accounts.compactMap(\.cooldown).first
            state.ledger.accounts = state.ledger.accounts.map { usage in
                var usage = usage
                usage.cooldown = self == .cooling ? (usage.cooldown ?? cooling) : nil
                return usage
            }
            if self == .cooling { state.ledger.bestAccount = nil }
            return state
        }

        var expected: MenuBarIconState {
            switch self {
            case .attention: .needsAttention
            case .running: .running
            case .cooling: .allCooling
            case .idle: .idle
            }
        }
    }

    static func menu(_ snapshot: CroisquesseinSnapshot, _ state: Menu) -> some View {
        MenuBarContent.CaptureBody(snapshot: state.snapshot(snapshot))
    }

    enum Landing { case request, result, missing, run, cooling, summary }

    /// The notification each landing is opened from.
    nonisolated static func notification(_ landing: Landing, in snapshot: CroisquesseinSnapshot) -> NotificationMessage.Destination {
        func closed(_ id: String, _ kind: InboxItem.Kind, _ subject: String) -> NotificationMessage.Destination {
            NotificationMessage.inbox(InboxItem(id: id, kind: kind, subject: subject, repository: "example/alpha",
                                                reason: "closed")).destination
        }
        switch landing {
        case .request:
            let entry = snapshot.inbox.entries.first { $0.id == "item:beta/S-18" } ?? snapshot.inbox.entries[0]
            return NotificationMessage.inbox(entry).destination
        case .result: return closed("item:alpha/S-44", .built, "alpha/S-44")
        case .missing: return closed("item:alpha/S-45", .tierFailure, "alpha/S-45")
        case .run: return NotificationMessage.runFinished(id: "run-20261217T140000Z").destination
        case .cooling: return NotificationMessage.allAccountsCooling(since: .distantPast).destination
        // The morning summary's destination, as `NotificationMessage.morningSummary` gives it.
        case .summary: return .init(view: Navigation.overview)
        }
    }

    /// The window as the notification leaves it, opened from the menu bar with the window closed.
    static func landing(_ snapshot: CroisquesseinSnapshot, _ landing: Landing) -> some View {
        let navigation = Navigation()
        navigation.open(notification: notification(landing, in: snapshot), in: snapshot)
        return MainWindow.workspaceCapture(
            snapshot, selection: navigation.view ?? Navigation.overview, run: .running, memory: navigation.memory)
            .environment(\.navigation, navigation)
    }
}

/// The `workspace-163` captures (S-163): the full journey at a narrow width, where each detail
/// replaces the list and Back returns to it, and an opened release paged like the queue.
@MainActor
enum Workspace163 {
    /// The project the journey stays in.
    nonisolated static let project = "example/alpha"
    /// The blocked row, on the project's second page.
    nonisolated static let blocked = "alpha/S-156"

    enum State: CaseIterable { case blocked, traced, saved, result, list, stale }

    static func narrow(_ snapshot: CroisquesseinSnapshot, _ state: State) -> some View {
        let selection: String
        var trace: String?
        var listing = false
        var page: Int?
        var shown = snapshot
        switch state {
        case .blocked: selection = blocked
        // Its prerequisite in another project, which no account can start now.
        case .traced: selection = blocked; trace = "beta/B-26"
        // A row whose prerequisite left the queue with a saved result, and that result followed.
        case .saved: selection = "alpha/S-157"
        case .result: selection = "alpha/S-157"; trace = "alpha/S-149"
        // Back: the list on the row's own page, the row selected.
        case .list: selection = blocked; listing = true; page = 1
        case .stale: selection = "alpha/S-150"; shown = .staleQueue(snapshot)
        }
        return MainWindow.workspaceCapture(shown, selection: Navigation.projects, run: .idle,
                                           memory: .capture132(ProjectPlace(selection: selection), project: project))
            .environment(\.captureTrace, trace)
            .environment(\.captureListing, listing)
            .environment(\.capturePage, page)
    }

    /// Roadmap with alpha's v1.4.0 opened: its open rows a page at a time, the second page shown.
    static func release(_ snapshot: CroisquesseinSnapshot) -> some View {
        MainWindow.workspaceCapture(snapshot, selection: Navigation.projects, run: .idle,
                                    memory: .capture132(ProjectPlace(tab: .roadmap, selection: blocked), project: project))
            .environment(\.captureRelease, ReleaseKey(repository: project, version: "v1.4.0"))
            .environment(\.capturePage, 1)
    }
}

extension Navigation {
    /// The `recovery-196` capture's window (S-196): Back to Inbox from alpha/S-23's saved result, its
    /// request gone from recovery-196.json meanwhile.
    @MainActor static func recovery196() -> Navigation {
        let navigation = Navigation(view: inbox)
        navigation.open(savedResult: "00000000-0000-4000-8000-000000000123", request: "item:alpha/S-23",
                        project: "example/alpha")
        navigation.returnFromResult()
        return navigation
    }
}
