import CroisquesseinKit
import Foundation
import Observation
import SwiftUI

/// Which main view the window shows and which item in it is selected (S-36). One model for the
/// window, so a view that jumps to another (the decision log to the board) sets it here rather
/// than each view keeping a selection of its own. Views read it from `\.navigation`.
///
/// Since S-131 it also remembers the user's place in Projects for the host the window reads: the
/// open project, the pinned ones and, per project, its tab, filters, sort, selected row and scroll
/// anchor. Rows are named by queue key and projects by repository, never by a display number or a
/// position, so a refresh that reorders rows or two projects that both show `B-26` cannot move it.
@MainActor @Observable
public final class Navigation {
    /// The column board's catalog name. Its items now live in Projects (S-130), so a jump to the
    /// board opens Projects with the item selected; the name stays for captures and older links.
    nonisolated public static let board = "board"
    /// Projects' catalog name: the ranked queue, the view a jump to an item lands on (S-130).
    nonisolated public static let projects = "projects"
    /// Sessions' catalog name, which the run indicator opens (S-130).
    nonisolated public static let sessions = "sessions"

    /// The selected main view's catalog name, or nil for none.
    public var view: String? {
        didSet {
            guard view != oldValue else { return }
            remember { $0.view = view }
            // S-185: back on Overview, there is nowhere further back to return to.
            if view == Self.overview { returnsToOverview = false }
            // Leaving Activity any other way forgets where its Back led (S-160).
            if view != Self.activity { activityReturn = nil }
            // B-37: and leaving Projects forgets where a result's Back led.
            if view != Self.projects { resultReturn = nil }
            // S-196: and leaving the Inbox forgets the request a result's Back returned to.
            if view != Self.inbox { inboxReturn = nil }
            // Leaving a setting's destination any other way forgets its caller (S-175).
            if let route = routeReturn, view != route.route.view { routeReturn = nil }
        }
    }
    /// The selected item's id in that view, or nil for none. In Projects it is the open project's
    /// selected row, remembered for that project; a jump's row waits for `reveal` to say whose it is.
    public var item: String? {
        didSet {
            guard view == Self.projects, item != oldValue, !jumping else { return }
            // Choosing a row ends any trace (S-134): Back now has nowhere older to return to.
            endTrace()
            // S-167: and it is no longer a target a link opened.
            opened = nil
            // B-37: nor a result that goes back to where it was opened from.
            resultReturn = nil
            rememberSelection()
        }
    }
    @ObservationIgnored private var jumping = false

    /// The target an explicit link last opened in Projects (S-167): a jump to an item, a reveal or
    /// an exact result. Projects shows it, labelled, even where the open search or filters hide it;
    /// choosing a row, a project, a tab or a filtered list forgets it, so a hidden row never goes on
    /// offering its actions once the user has moved on. Nil when the selection was chosen in place.
    public private(set) var opened: String?

    /// The host whose memory is loaded, or nil before the window attaches one.
    public private(set) var host: String?
    /// The loaded host's workspace memory. Captures and tests that attach nothing start empty.
    public private(set) var memory: WorkspaceMemory
    @ObservationIgnored private var store: (any WorkspaceMemoryStore)?

    public init(view: String? = nil, item: String? = nil, memory: WorkspaceMemory = WorkspaceMemory()) {
        self.view = view
        self.item = item
        self.memory = memory
    }

    /// Loads `host`'s memory from `store` and keeps it there from now on (S-131). A window that
    /// opens on nothing reopens the destination it was last on, at that project's selected row;
    /// one a notification already pointed somewhere stays there. Changing host drops the old
    /// host's place rather than carrying it over.
    public func attach(host: String, store: any WorkspaceMemoryStore) {
        guard host != self.host || store !== self.store else { return }
        endTrace()
        lifted = nil
        opened = nil
        returnsToOverview = false
        resultReturn = nil
        self.store = nil
        self.host = host
        memory = store.load(host: host)
        if view == nil, let last = memory.view {
            view = last
            if last == Self.projects { item = place.selection }
        }
        self.store = store
    }

    // MARK: Launch (S-174)

    /// Opens the window: loads `host`'s memory from `store` when the window reads a service, then
    /// lands on a destination the sidebar lists. A fresh window, a lost selection and one an older
    /// version saved open Overview; the column board's old name opens Projects in place. A window
    /// a notification already pointed at a listed destination stays there.
    public func launch(host: String?, store: (any WorkspaceMemoryStore)?) {
        if let host, let store { attach(host: host, store: store) }
        let landing = Self.landing(for: view)
        if landing != view { show(landing) }
    }

    /// The destination the window opens for `view`: itself when the sidebar lists it, Projects for
    /// the column board, and Overview for none or for a name no sidebar destination has.
    public static func landing(for view: String?) -> String {
        guard let view else { return overview }
        if view == board { return projects }
        return ViewCatalog.mainViews.contains { $0.name == view } ? view : overview
    }

    /// Shows `view` with `item` selected, or none. A jump to the board lands on Projects. Projects
    /// opened with no item returns to the open project's selected row.
    public func show(_ view: String, item: String? = nil) {
        let view = view == Self.board ? Self.projects : view
        // S-169: a trace Projects leaves for another destination waits for Projects to reopen.
        if self.view == Self.projects, view != Self.projects, isTracing {
            heldTrace = HeldTrace(project: memory.project, trail: trail, target: self.item)
        }
        trail.removeAll()
        // S-175: any other way to a destination is not a setting's route, so Back leads nowhere.
        routeReturn = nil
        // B-37: nor a result's way back to the destination that opened it.
        resultReturn = nil
        // S-196: nor the request such a Back returned to.
        inboxReturn = nil
        // S-180: Activity reopened in place after following one of its results keeps its link and Back.
        let held = heldActivity
        heldActivity = nil
        if view == Self.activity, item == nil, let held, self.view != Self.activity {
            self.view = view
            self.item = held.link
            activityReturn = held.origin
            return
        }
        self.view = view
        if let item, view == Self.projects {
            // Not yet any project's row: Projects reveals it in the project that holds it.
            heldTrace = nil
            jumping = true
            self.item = item
            jumping = false
            opened = item
        } else if view == Self.projects, let held = heldTrace {
            // S-169: back in place, Projects shows the followed item again with its whole trail.
            heldTrace = nil
            if held.project == memory.project {
                trail = held.trail
                jumping = true
                self.item = held.target
                jumping = false
            } else {
                self.item = place.selection
            }
        } else {
            self.item = item ?? (view == Self.projects ? place.selection : nil)
        }
    }

    /// The sidebar's selection. One click on a destination opens it with nothing selected, apart
    /// from Projects, which returns in place; clicking the open destination again keeps its row.
    public var destination: String? {
        get { view }
        set {
            guard newValue != view else { return }
            // S-185: a destination chosen in the sidebar is the user's own, not Overview's.
            returnsToOverview = false
            if let newValue { show(newValue) } else { view = nil; item = nil }
        }
    }

    // MARK: Projects (S-131)

    /// The open project's repository, or nil for all projects.
    public var project: String? { memory.project }

    /// The open project's place.
    public var place: ProjectPlace { memory.places[memory.placeKey] ?? ProjectPlace() }

    /// Opens Projects on `project` (nil for all projects) at that project's own place: its row,
    /// tab, filters, sort and scroll, never another project's.
    public func open(project: String?) {
        endTrace()
        lifted = nil
        opened = nil
        remember { $0.project = project }
        view = Self.projects
        item = place.selection
    }

    /// Opens the project that holds `item` with it selected, after a jump: all projects stay on
    /// all projects, and another project's row opens that project. Only that place records it.
    public func reveal(_ item: String, in project: String?) {
        endTrace()
        if memory.project != nil, memory.project != project { remember { $0.project = project } }
        jumping = true
        view = Self.projects
        self.item = item
        jumping = false
        opened = item
        rememberSelection()
    }

    /// Remembers the selection for the open project. S-167: selecting an attempt keeps the queue
    /// row it replaced, and selecting a row keeps the attempt it replaced, so the queue and the
    /// Results filter each return to their own selection and neither stands in for the other.
    private func rememberSelection() {
        remember { memory in
            var place = memory.places[memory.placeKey, default: ProjectPlace()]
            let row = place.queueRow, result = place.resultSelection
            place.selection = item
            if let item {
                let isResult = Self.execution(in: item) != nil
                place.row = isResult ? row : nil
                place.result = isResult ? nil : result
            } else if place.results == true {
                place.row = row
                place.result = nil
            } else {
                place.row = nil
                place.result = result
            }
            memory.places[memory.placeKey] = place
        }
    }

    /// The open project's tab (S-135, S-136). Changing it keeps the remembered row, which the tab
    /// shows only where it holds it (S-167), and forgets any target a link opened.
    public var tab: ProjectTab {
        get { place.tab }
        set {
            opened = nil
            updatePlace { $0.tab = newValue }
        }
    }

    /// Changes the open project's tab, filters, sort or scroll anchor.
    public func updatePlace(_ change: (inout ProjectPlace) -> Void) {
        remember { change(&$0.places[$0.placeKey, default: ProjectPlace()]) }
    }

    public func isPinned(_ project: String) -> Bool { memory.pinned.contains(project) }

    /// Pins `project` below Projects in the sidebar, after those already pinned.
    public func pin(_ project: String) {
        guard !isPinned(project) else { return }
        remember { $0.pinned.append(project) }
    }

    /// Removes `project`'s shortcut. Nothing else moves: the open project, its row and every
    /// other project's place stay where they were, so no unrelated row becomes selected.
    public func unpin(_ project: String) {
        remember { $0.pinned.removeAll { $0 == project } }
    }

    /// Folds the pinned shortcuts away, or shows them again. Destinations never fold.
    public var pinsCollapsed: Bool {
        get { memory.pinsCollapsed }
        set { remember { $0.pinsCollapsed = newValue } }
    }

    /// The sidebar tag of a pinned project's shortcut.
    nonisolated public static func pinTag(_ project: String) -> String { pinPrefix + project }
    nonisolated private static let pinPrefix = "pin:"

    /// The sidebar's selection, pins included: the open pinned project's shortcut while Projects
    /// shows it, otherwise the destination. Choosing a shortcut opens its project in place.
    public var sidebarTag: String? {
        get {
            if view == Self.projects, let project = memory.project, isPinned(project), !memory.pinsCollapsed {
                return Self.pinTag(project)
            }
            return view
        }
        set {
            if let newValue, newValue.hasPrefix(Self.pinPrefix) {
                returnsToOverview = false
                open(project: String(newValue.dropFirst(Self.pinPrefix.count)))
            } else if newValue == Self.projects, view == Self.projects, memory.project != nil {
                // Projects itself from a pinned project's page: all projects, at their own place.
                returnsToOverview = false
                open(project: nil)
            } else {
                destination = newValue
            }
        }
    }

    // MARK: Find and filter (S-132)

    /// The open project's search, filters and sort, which it keeps as part of its place.
    public var query: WorkQuery { WorkQuery(place: place) }

    /// The open project's search text: every word must appear in a row's title, number, queue key
    /// or project. Searching never changes dispatch order.
    public var search: String {
        get { place.search ?? "" }
        set {
            let search = newValue.isEmpty ? nil : newValue
            guard search != place.search else { return }
            // S-167: a new search is the user moving on from a target a link opened.
            opened = nil
            updatePlace { $0.search = search }
        }
    }

    /// Sets one of the open project's filters, nil for any, leaving the others alone. Choosing a
    /// filter is the user's own: it forgets any filters a reveal lifted (S-168).
    public func filter(_ dimension: WorkFilters.Dimension, _ value: String?) {
        opened = nil
        lifted = nil
        updatePlace { place in
            var filters = WorkFilters(names: place.filters)
            filters.set(dimension, to: value)
            place.filters = filters.names
        }
    }

    /// The open project's sort. Display only: ranks and dispatch order stay as the service has them.
    public var sort: WorkSort {
        get { WorkSort(name: place.sort) }
        set { updatePlace { $0.sort = newValue.name } }
    }

    /// Clears the search and every filter in one action, keeping the project, sort and selection.
    public func clearSearchAndFilters() {
        lifted = nil
        updatePlace {
            $0.search = nil
            $0.filters = []
        }
    }

    // MARK: Hidden matches (S-168)
    /// Filters lifted to reach an exact search match they hid (S-168), and what Back restores:
    /// the open project's filters and selection as they were. Not remembered between launches.
    public struct LiftedFilters: Equatable, Sendable {
        /// The project the filters belong to, nil for all projects.
        public let project: String?
        /// The project's filters before the lift, as its place keeps them.
        public let filters: [String]
        /// The selected row before the lift.
        public let selection: String?
    }
    /// The filters lifted by `lift`, while Back can restore them; nil otherwise.
    public private(set) var lifted: LiftedFilters?
    /// The lifted filters of the open project, if any: what the find bar's Back restores.
    public var liftedHere: LiftedFilters? { lifted?.project == memory.project ? lifted : nil }
    /// Lifts the `dimensions` filters that hide an exact search match, keeping the search, the
    /// sort and the other filters, and selects `item` when given. The first lift remembers the
    /// filters and selection as they were, so Back restores them however many lifts follow.
    public func lift(_ dimensions: [WorkFilters.Dimension], select item: String? = nil) {
        guard view == Self.projects, !dimensions.isEmpty else { return }
        let before = liftedHere ?? LiftedFilters(project: memory.project, filters: place.filters, selection: self.item)
        updatePlace { place in
            var filters = WorkFilters(names: place.filters)
            for dimension in dimensions { filters.set(dimension, to: nil) }
            place.filters = filters.names
        }
        if let item, item != self.item { self.item = item }
        opened = nil
        lifted = before
    }
    /// Back from a lift (S-168): the filters and the selected row return as they were, and the
    /// search stays as it is now. Does nothing without lifted filters in the open project.
    public func restoreFilters() {
        guard let before = liftedHere else { return }
        lifted = nil
        updatePlace { $0.filters = before.filters }
        if item != before.selection { item = before.selection }
    }
    /// Bumped by `find()`: Projects puts the cursor in its search field each time it changes.
    public private(set) var findRequests = 0

    /// Command-F: opens Projects in place, if it is not open, and asks for its search field.
    public func find() {
        if view != Self.projects { show(Self.projects) }
        findRequests += 1
    }

    // MARK: Trace (S-134)

    /// Where Back returns, newest last: the selection each followed prerequisite or unlocked item
    /// left. Not remembered between launches; choosing a row, a project or a destination clears it.
    public private(set) var trail: [TraceStep] = []

    /// One selection a trace left: the open project and its selected row. S-169: and the list's
    /// filters, search and scroll anchor then, which Return to queue restores from the first step.
    public struct TraceStep: Equatable, Sendable {
        public let project: String?
        public let item: String?
        public let filters: [String]
        public let search: String?
        public let scrollAnchor: String?
        public init(project: String?, item: String?, filters: [String] = [], search: String? = nil,
                    scrollAnchor: String? = nil) {
            self.project = project
            self.item = item
            self.filters = filters
            self.search = search
            self.scrollAnchor = scrollAnchor
        }
    }

    /// A trace Projects was left with for another destination (S-169): its project, trail and the
    /// followed item, which Projects shows again when it reopens on that project in place. Opening
    /// a project, a row or a link instead forgets it. Not remembered between launches.
    public struct HeldTrace: Equatable, Sendable {
        public let project: String?
        public let trail: [TraceStep]
        /// The followed item's queue key, or a result's selection key.
        public let target: String?
    }
    /// The trace waiting for Projects to reopen, or nil.
    public private(set) var heldTrace: HeldTrace?

    /// Ends any trace, open or held: Back has nowhere older to return to.
    private func endTrace() {
        trail.removeAll()
        heldTrace = nil
    }

    /// Whether the inspector shows a followed item rather than the project's selected row.
    public var isTracing: Bool { !trail.isEmpty }

    /// Opens `item`'s detail from the open one's blockers or the items it unblocks, wherever it
    /// sits: outside the search and filters, or in another project. Nothing else moves: the open
    /// project, its filters, sort, page and remembered row stay as they were, so Back returns to
    /// exactly that row. Following the item already open does nothing.
    public func trace(to item: String) {
        guard view == Self.projects, item != self.item else { return }
        resultReturn = nil
        let place = place
        trail.append(TraceStep(project: memory.project, item: self.item, filters: place.filters, search: place.search,
                               scrollAnchor: place.scrollAnchor))
        jumping = true
        self.item = item
        jumping = false
    }

    /// Returns to the selection the last trace left, in its project, or does nothing without one.
    public func back() {
        guard let step = trail.popLast() else { return }
        if memory.project != step.project { remember { $0.project = step.project } }
        jumping = true
        item = step.item
        jumping = false
    }

    /// Opens one stored attempt from the open item's landing (S-163) as a trace: the inspector shows
    /// it while the list keeps its project, filters, page and row, and Back returns to the item.
    public func trace(result execution: String) {
        trace(to: Self.resultKey(execution))
    }

    /// Back to the list where the detail replaced it (S-163): the row the list was left from,
    /// in its project, however many prerequisites were followed since. The whole trace unwinds,
    /// so the list opens on that row's page with it selected rather than on an item it does not
    /// show. Without a trace the selection already is that row, and nothing moves.
    ///
    /// S-169: Return to queue in either layout. The row, the filters and search, and the scroll
    /// anchor each return to what they were when the first prerequisite was followed.
    public func returnToList() {
        guard let origin = trail.first else { return }
        trail.removeAll()
        if memory.project != origin.project { remember { $0.project = origin.project } }
        if place.filters != origin.filters || place.search != origin.search { lifted = nil }
        updatePlace { place in
            place.filters = origin.filters
            place.search = origin.search
            place.scrollAnchor = origin.scrollAnchor
        }
        jumping = true
        item = origin.item
        jumping = false
    }

    /// Opens `request`, an Inbox entry such as an owed ruling, from Projects. Projects keeps its
    /// row, so returning to it lands there.
    public func open(request: String) {
        show(Self.inbox, item: request)
        self.request = request
    }

    // MARK: Inbox (S-142)

    /// The Inbox's catalog name.
    nonisolated public static let inbox = "inbox"

    /// The Inbox request last opened, by its entry id, which stays the same across refreshes. The
    /// Inbox returns to it when it opens with nothing selected; opening another request replaces it.
    public private(set) var request: String?

    /// Opens the surface that handles an Inbox request, with its project, subject and attempt: a
    /// result opens that attempt in Projects → Results, an item or landing its row in its project,
    /// a run review, stopped attempt or hand-off history Sessions on the run or attempt, and a
    /// failed check Configuration. A question or improvement is handled in the Inbox itself, so
    /// it selects the request there. The request is kept, so the Inbox returns to it.
    public func open(_ target: InboxTarget) {
        switch target.surface {
        case .question, .improvements:
            show(Self.inbox, item: target.request)
        case .result:
            if let attempt = target.attempt {
                open(result: attempt, project: target.project, request: target.request, surface: true)
            } else {
                reveal(target.subject, in: target.project)
            }
        case .item, .landing:
            reveal(target.subject, in: target.project)
        case .runReview:
            show(Self.sessions, item: target.subject)
        case .stoppedAttempt, .handoffHistory:
            show(Self.sessions, item: target.attempt.map(Self.resultKey) ?? target.subject)
        case .toolHealth:
            show(Self.configuration, item: target.subject)
        }
        request = target.request
    }

    /// The Inbox requests whose long output and diff are open (S-181), by entry id. Kept while the
    /// window is open, so returning from a saved result finds each request as it was left.
    public private(set) var inboxExpanded: Set<String> = []

    /// Opens or closes `request`'s long output and diff in the Inbox.
    public func toggleEvidence(_ request: String) {
        if inboxExpanded.remove(request) == nil { inboxExpanded.insert(request) }
    }

    /// Opens a stopped request's saved result directly (S-181): its exact attempt in Projects →
    /// Results, as a result link does. The request is kept, so the Inbox returns to it.
    public func open(savedResult execution: String, request: String, project: String?) {
        open(result: execution, project: project, request: request)
        self.request = request
    }

    // MARK: Decisions (S-143)

    /// The Decisions page's catalog name: the human questions by project. Activity, the decision
    /// log renamed by S-150, keeps the catalog name `decisions` so older links still open it.
    nonisolated public static let questions = "questions"

    /// Opens Decisions on the question `request`, the same record the Inbox shows. The request is
    /// kept, so the Inbox returns to it and Decisions reopens on it.
    public func open(question request: String) {
        show(Self.questions, item: request)
        self.request = request
    }

    /// Configuration's catalog name.
    nonisolated public static let configuration = "config"

    // MARK: Setting routes (S-175)

    /// The route a link followed to one setting and what Back restores, while the route's
    /// destination stays open. Leaving that destination any other way forgets it.
    public struct RouteReturn: Equatable, Sendable {
        public let route: SettingRoute
        public let caller: RouteCaller
    }

    /// The open setting route, or nil. Configuration and Accounts show Back while it is set.
    public private(set) var routeReturn: RouteReturn?

    /// The caller Back last returned to (S-175): the Settings form it names (the window's or the
    /// sidebar's) scrolls to its link and focuses it, then sets this back to nil. Never remembered
    /// between launches.
    public var returnedTo: RouteCaller?

    /// Configuration's search (S-175), kept while the window is open so returning to Configuration
    /// finds it as it was. Hiding a field never discards what was typed into it.
    public var configSearch = ""

    /// Opens the destination, section or field `route` names, remembering the caller: the window's
    /// destination and selection now, the link followed and whether it was in the Settings window.
    /// The search is cleared so the target cannot be hidden by it. Every route goes through here,
    /// so the Settings window and the sidebar's Settings open the same place.
    public func follow(_ route: SettingRoute, link: String? = nil, fromSettingsWindow: Bool = false) {
        let caller = RouteCaller(view: view, item: item, link: link, settingsWindow: fromSettingsWindow)
        if route.view == Self.configuration { configSearch = "" }
        show(route.view, item: route.item)
        routeReturn = RouteReturn(route: route, caller: caller)
    }

    /// Back from a route: the caller's destination with its selection, and its link marked for
    /// Settings to focus again. Returns the caller, so a view can also bring the Settings window
    /// forward; nil, and nothing moves, without a route open here.
    @discardableResult
    public func returnFromRoute() -> RouteCaller? {
        guard let back = routeReturn, view == back.route.view else { return nil }
        let caller = back.caller
        if let origin = caller.view {
            // Projects returns to its own place: the project, page and remembered row.
            show(origin, item: origin == Self.projects ? nil : caller.item)
        } else {
            routeReturn = nil
        }
        returnedTo = caller
        return caller
    }

    // MARK: Results (S-137)

    /// Activity's catalog name: the decision log, which Results links back to. Since S-150 it
    /// groups every event by project, item and attempt and opens each event's result, session or
    /// answer (`ActivityModel.open`).
    nonisolated public static let activity = "decisions"

    /// Whether the open project shows its stored results in place of its queue: a local filter,
    /// kept with the project's place.
    ///
    /// S-167: Results owns an execution selection. Turning the filter on selects the attempt it last
    /// had selected, or nothing, never the queue's row; turning it off returns to the queue's row.
    public var showsResults: Bool {
        get { place.results == true }
        set {
            guard newValue != showsResults else { return }
            opened = nil
            updatePlace { $0.results = newValue ? true : nil }
            guard view == Self.projects else { return }
            let kept = newValue ? place.resultSelection : place.queueRow
            if item != kept { item = kept }
        }
    }

    /// The selection key of one stored attempt, by its execution: never a queue key, so a result
    /// stays selected whatever the queue holds.
    nonisolated public static func resultKey(_ execution: String) -> String { resultPrefix + execution }

    /// The execution a selection key names, or nil for a queue key.
    nonisolated public static func execution(in key: String?) -> String? {
        guard let key, key.hasPrefix(resultPrefix) else { return nil }
        return String(key.dropFirst(resultPrefix.count))
    }

    nonisolated private static let resultPrefix = "result:"

    /// Sessions' selection of one recent attempt on its idle page (S-195), by its execution: what a
    /// result opened there goes back to, apart from a link to a stopped attempt.
    nonisolated public static func recentKey(_ execution: String) -> String { recentPrefix + execution }

    /// The execution a recent row's selection names, or nil for any other key.
    nonisolated public static func recentExecution(in key: String?) -> String? {
        guard let key, key.hasPrefix(recentPrefix) else { return nil }
        return String(key.dropFirst(recentPrefix.count))
    }

    nonisolated private static let recentPrefix = "recent:"

    /// Opens one stored attempt from Activity or a result's attempt list: Projects on `project`,
    /// its Results filter on, with that attempt selected. Every other project's place stays.
    public func open(result execution: String, project: String?) {
        open(result: execution, project: project, request: nil)
    }

    /// Opens a result as `open(result:project:)` does, from the Inbox request `request` names, if any.
    /// S-196: only a request makes the Inbox a result's origin, so a result opened while the Inbox
    /// shows, by anything else, never goes back to whichever request was opened there last.
    private func open(result execution: String, project: String?, request: String?, surface: Bool = false) {
        // S-180: a result followed from evidence Metrics opened waits to return to that evidence.
        if view == Self.activity, let origin = activityReturn, let link = item {
            heldActivity = HeldActivity(link: link, origin: origin)
        }
        // B-37: the result's inspector goes back to the destination that opened it, at its link.
        let origin = view.flatMap { Self.resultOrigins.contains($0) ? $0 : nil }
            .flatMap { $0 == Self.inbox && request == nil ? nil : $0 }
            .map { ResultReturn(view: $0, item: item, result: Self.resultKey(execution), request: request, surface: surface) }
        endTrace()
        remember { memory in
            memory.project = project
            memory.places[memory.placeKey, default: ProjectPlace()].results = true
        }
        jumping = true
        view = Self.projects
        item = Self.resultKey(execution)
        jumping = false
        opened = item
        rememberSelection()
        resultReturn = origin
    }

    // MARK: Back from a result (B-37)

    /// The destinations whose results go back to them: Activity (B-37), the Inbox (B-40),
    /// Sessions, at the recent attempt it opened (S-195), and Decisions, at the question whose
    /// attempt it reviewed (S-194).
    nonisolated static let resultOrigins: Set<String> = [activity, inbox, sessions, questions]

    /// Where a result's Back leads: the destination that opened it and its link then, so it
    /// reopens at the place kept for that link.
    public struct ResultReturn: Equatable, Sendable {
        /// The destination's catalog name.
        public let view: String
        /// Its selection when it opened the result, such as Activity's link.
        public let item: String?
        /// The result's selection key in Projects.
        public let result: String
        /// The Inbox request that opened it (S-196), or nil for any other origin.
        public let request: String?
        /// Whether the request's own Open opened it rather than its Open saved result (S-196).
        public let surface: Bool

        public init(view: String, item: String?, result: String, request: String? = nil, surface: Bool = false) {
            self.view = view
            self.item = item
            self.result = result
            self.request = request
            self.surface = surface
        }
    }

    /// The open result's way back, or nil. Choosing a row, following an item or going to any
    /// destination forgets it. Not remembered between launches.
    public private(set) var resultReturn: ResultReturn?

    /// The way back while its result is still the one open in Projects, or nil.
    public var returnsFromResult: ResultReturn? {
        guard let back = resultReturn, view == Self.projects, item == back.result else { return nil }
        return back
    }

    /// Back from a result to the destination that opened it, at its link. Evidence a Metrics figure
    /// opened in Activity reopens with its own Back to Metrics (S-180), and a result an Inbox request
    /// opened reopens the Inbox on that request, ringed (B-40). Nothing without one.
    public func returnFromResult() {
        guard let back = returnsFromResult else { return }
        if back.view == Self.activity, heldActivity != nil {
            show(Self.activity)
        } else if back.view == Self.inbox {
            // S-196: the request that opened this result, never whichever was opened since.
            let project = memory.project
            show(Self.inbox)
            if let asked = back.request {
                request = asked
                inboxReturn = InboxReturn(request: asked, execution: Self.execution(in: back.result), project: project,
                                          surface: back.surface)
            }
        } else {
            show(back.view, item: back.item)
        }
    }

    /// The Inbox request a result's Back has just returned to (S-196): the Inbox puts keyboard focus
    /// on it or, once it has left the Inbox, says so and offers its result again rather than ringing
    /// a neighbour. Going anywhere else, or dismissing it, forgets it.
    public struct InboxReturn: Equatable, Sendable {
        /// The request's entry id.
        public let request: String
        /// The result it came back from, by execution.
        public let execution: String?
        /// The project the result was opened in.
        public let project: String?
        /// Whether the request's own Open opened the result rather than Open saved result.
        public let surface: Bool
    }

    /// The request Back from a result returned to, while the Inbox shows; nil otherwise.
    public private(set) var inboxReturn: InboxReturn?

    /// Forgets the request Back returned to: the Inbox stops offering its result again (S-196).
    public func dismissInboxReturn() {
        inboxReturn = nil
    }

    /// Activity's link for one item's history: the log filtered to `item`.
    nonisolated public static func historyKey(_ item: String) -> String { historyPrefix + item }

    /// The item a history link names, or nil for anything else, such as a run.
    nonisolated public static func historyItem(in key: String?) -> String? {
        guard let key, key.hasPrefix(historyPrefix) else { return nil }
        return String(key.dropFirst(historyPrefix.count))
    }

    nonisolated private static let historyPrefix = "item:"

    /// Opens Activity on `item`'s history. Projects keeps its place and selected row.
    public func openHistory(item: String) {
        show(Self.activity, item: Self.historyKey(item))
    }

    // MARK: Metrics (S-160)

    /// Metrics' catalog name.
    nonisolated public static let metrics = "metrics"

    /// Where Metrics was left: its period and the figure selected in it. Kept while the window is
    /// open, so returning from a figure's evidence in Activity lands on that same figure.
    public var metricsPlace = MetricsPlace()

    /// The destination Activity's Back returns to after a figure opened its evidence there, or nil.
    /// Leaving Activity any other way forgets it.
    public private(set) var activityReturn: String?

    /// Opens Activity filtered to `filter`, the records behind a figure, with Back to `origin`.
    /// `origin` keeps its own place, so Back returns to exactly what was selected.
    public func openActivity(_ filter: DecisionLogFilter, from origin: String = Navigation.metrics) {
        show(Self.activity, item: Self.activityKey(filter))
        activityReturn = origin
    }

    /// Back from evidence: the destination that opened Activity, at its place. Nothing without one.
    public func returnFromActivity() {
        guard let origin = activityReturn else { return }
        show(origin)
    }

    /// Evidence a figure opened in Activity, left to follow one of its results (S-180): its link and
    /// where its Back leads. Opening Activity again from the sidebar returns to exactly that.
    public struct HeldActivity: Equatable, Sendable {
        public let link: String
        public let origin: String
    }

    /// The evidence waiting for Activity to reopen, or nil. Any other way to a destination forgets it.
    public private(set) var heldActivity: HeldActivity?

    /// Activity's link for a set of filters, which intersect: each filter set, as a query.
    nonisolated public static func activityKey(_ filter: DecisionLogFilter) -> String {
        var components = URLComponents()
        components.queryItems = [
            ("project", filter.project), ("run", filter.run), ("item", filter.item), ("account", filter.account?.rawValue),
            // S-180: the period a figure covers, its length and the moment it ends.
            ("days", filter.period.map { String($0.days) }),
            ("until", filter.period.map { $0.end.formatted(.iso8601) }),
        ].compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        return filterPrefix + (components.percentEncodedQuery ?? "")
    }

    /// The filters an Activity link names: a filter link's, a history link's item, or else a run.
    nonisolated public static func activityFilter(in key: String) -> DecisionLogFilter {
        if let item = historyItem(in: key) { return DecisionLogFilter(item: item) }
        guard key.hasPrefix(filterPrefix) else { return DecisionLogFilter(run: key) }
        let query = URLComponents(string: "?" + key.dropFirst(filterPrefix.count))?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        // A period needs both a positive length and a readable end; either alone is no period.
        let period = value("days").flatMap(Int.init).flatMap { days in
            value("until").flatMap { try? Date($0, strategy: .iso8601) }.flatMap { end in
                days > 0 ? ActivityPeriod(days: days, end: end) : nil
            }
        }
        return DecisionLogFilter(
            project: value("project"), run: value("run"), item: value("item"),
            account: value("account").flatMap(Provider.init(rawValue:)), period: period)
    }

    nonisolated private static let filterPrefix = "filter:"

    // MARK: Overview (S-161)

    /// Overview's catalog name: what needs attention, what runs, and the morning summary.
    nonisolated public static let overview = "overview"

    /// The project Overview returns to: the one last open in Projects, kept per host, so leaving
    /// for another destination and coming back finds it still marked. Nil for all projects.
    public var lastProject: String? { memory.project }

    /// Opens Projects' queue on `project` (nil for all projects) showing exactly the rows a count
    /// named: those in `state`, or every row with none. The search, every other filter and the
    /// Results filter are cleared, so the list holds what was counted and nothing else; the
    /// project's sort and selected row stay. Every other project's place stays as it was.
    public func openList(project: String?, state: BoardStatus? = nil) {
        endTrace()
        lifted = nil
        opened = nil
        remember { memory in
            memory.project = project
            var place = memory.places[memory.placeKey, default: ProjectPlace()]
            place.tab = .queue
            place.search = nil
            place.filters = state.map { ["\(WorkFilters.Dimension.state.rawValue)=\($0.rawValue)"] } ?? []
            place.results = nil
            memory.places[memory.placeKey] = place
        }
        view = Self.projects
        item = place.selection
    }

    // MARK: Back to Overview (S-185)

    /// Whether the window offers Back to Overview: an Overview count or link opened what it shows,
    /// and every move since has been a link followed from there, such as a row's owed ruling. A
    /// destination chosen in the sidebar, Overview itself or another host forgets it. A setting's
    /// route keeps its own Back instead. Not remembered between launches.
    public private(set) var returnsToOverview = false

    /// Marks the destination an Overview link has just opened, so it offers Back to Overview.
    public func openedFromOverview() {
        returnsToOverview = view != nil && view != Self.overview
    }

    /// Back to Overview. Every destination keeps its own place, so the list the count opened is
    /// still filtered to it when Projects is opened again. Nothing moves without a way back.
    public func returnToOverview() {
        guard returnsToOverview else { return }
        show(Self.overview)
    }

    /// Whether Back to Overview answers Command-[ too: only where the open destination shows no
    /// Back of its own, which takes the shortcut first. A followed item, an attempt opened in
    /// Results, a question opened in Decisions, a setting's route and evidence opened in Activity
    /// each have one.
    public var overviewBackTakesShortcut: Bool {
        guard returnsToOverview, routeReturn == nil else { return false }
        switch view {
        case Self.projects: return !isTracing && Self.execution(in: item) == nil
        case Self.questions: return item == nil && request == nil
        case Self.activity: return activityReturn == nil
        default: return true
        }
    }

    // MARK: Notifications (S-162)

    /// Opens what a clicked Mac notification names, read against `snapshot` by key, never by the
    /// notification's title, so it lands the same with the window open or closed:
    ///
    /// - a request still in the Inbox opens that request;
    /// - a request that has left it opens its work's saved result: the attempt it named, else the
    ///   newest attempt at its item, else its answered question; with nothing saved, the surface
    ///   that handled it, which says what is missing and offers history;
    /// - a finished run with one saved attempt opens that result, and otherwise Activity on the
    ///   run, which lists each attempt or says nothing was recorded;
    /// - anything else opens its destination: Accounts for cooling, Overview for the summary.
    public func open(notification destination: NotificationMessage.Destination, in snapshot: CroisquesseinSnapshot) {
        switch destination.view {
        case Self.inbox:
            guard let request = destination.item else { return show(Self.inbox) }
            if snapshot.inbox.entries.contains(where: { $0.id == request }) { return open(request: request) }
            guard let target = destination.target, let surface = InboxTarget.Surface(rawValue: target.surface) else {
                // Posted before S-162: nothing durable beyond the request itself.
                return open(request: request)
            }
            openClosed(InboxTarget(surface: surface, request: request, project: target.project,
                                   subject: target.subject, attempt: target.attempt), in: snapshot)
        case Self.activity:
            guard let run = destination.item else { return show(Self.activity) }
            let attempts = snapshot.results?.results.filter { $0.run == run } ?? []
            if attempts.count == 1, let only = attempts.first {
                openDirect(result: only.execution, project: only.repository)
            } else {
                show(Self.activity, item: run)
            }
        default:
            show(destination.view, item: destination.item)
        }
    }

    /// Opens a result a notification named (S-196): a direct opening, so it carries no way back to
    /// whatever the window showed then, neither a request last opened in the Inbox nor held evidence.
    private func openDirect(result execution: String, project: String?) {
        open(result: execution, project: project)
        resultReturn = nil
        heldActivity = nil
    }

    /// A request no longer in the Inbox: its work closed, so open what it came to.
    private func openClosed(_ target: InboxTarget, in snapshot: CroisquesseinSnapshot) {
        let history = snapshot.results
        if let attempt = target.attempt {
            // Results says so when the store no longer holds the attempt.
            return openDirect(result: attempt, project: history?.result(execution: attempt)?.repository ?? target.project)
        }
        switch target.surface {
        case .result, .item, .landing, .stoppedAttempt, .handoffHistory:
            if let newest = history?.results(item: target.subject, repository: target.project).first {
                return openDirect(result: newest.execution, project: newest.repository ?? target.project)
            }
            // Projects shows the item's saved outcome, or says its evidence is unavailable.
            return reveal(target.subject, in: target.project)
        case .question:
            // Decisions keeps the answered question after the request has gone (S-144).
            return open(question: target.request)
        case .runReview, .toolHealth, .improvements:
            break
        }
        open(target)
    }

    private func remember(_ change: (inout WorkspaceMemory) -> Void) {
        var next = memory
        change(&next)
        guard next != memory else { return }
        memory = next
        if let host, let store { store.save(next, host: host) }
    }
}

/// One place a link opens a setting (S-175): a destination and the section or field in it, by the
/// id Configuration or Accounts scrolls to, and what the link calls it, so a target that has gone
/// can still be named. Built with the constructors below by Settings, Projects and the shell.
public struct SettingRoute: Equatable, Sendable {
    public let view: String
    public let item: String?
    /// What the link called its target ("Slice", "Work source"), or nil.
    public let label: String?

    public init(view: String, item: String?, label: String? = nil) {
        self.view = view
        self.item = item
        self.label = label
    }

    /// Configuration at `item`: a group's anchor, a block of fields, or one field's id.
    public static func configuration(_ item: String?, label: String? = nil) -> SettingRoute {
        SettingRoute(view: Navigation.configuration, item: item, label: label)
    }

    /// The prompt template for one item class, as its own field.
    public static func prompt(_ itemClass: QueueItem.ItemClass, label: String? = nil) -> SettingRoute {
        configuration(ConfigSetupModel.promptPrefix + itemClass.settingName, label: label)
    }

    /// The queue and decisions commands.
    public static let workSource = configuration(ConfigSetupModel.workSourceAnchor)

    /// The work source's queue command, as its own field: where Connect a project opens (S-174).
    public static var queueCommand: SettingRoute {
        configuration(queueCommandField, label: WorkSourceSettingsSection.Strings.string(
            WorkSourceSettingsSection.Strings.queueCommandKey))
    }

    /// The queue command's field id in Configuration's work source block.
    static let queueCommandField = "work.queue"

    /// One project's checkout folder.
    public static func checkout(_ repository: String) -> SettingRoute {
        configuration(ConfigSetupModel.checkoutPrefix + repository, label: repository)
    }

    /// Accounts → Rules: usage sources, limits and selection order, at `AccountRulesPanel.anchor`.
    public static let accountLimits = SettingRoute(view: "accounts", item: "accounts.rules")
}

/// Where a setting route was followed from (S-175): the window's destination and selection, the
/// link, and whether that link was in the Settings window, which Back brings forward again.
public struct RouteCaller: Equatable, Sendable {
    public let view: String?
    public let item: String?
    public let link: String?
    public let settingsWindow: Bool
}

/// Where Metrics was left (S-160): the period shown and the figure selected in it, if any.
public struct MetricsPlace: Equatable, Sendable {
    /// The period, in days: 7 or 30.
    public var days: Int
    public var focus: MetricsFocus?

    public init(days: Int = 30, focus: MetricsFocus? = nil) {
        self.days = days
        self.focus = focus
    }
}

/// A figure selected in Metrics (S-160), always within the place's period.
public enum MetricsFocus: Hashable, Sendable {
    /// One account's bar: the items it completed in the period.
    case account(Provider)
    /// One account's figures under one configuration commit, compared with the commit before it.
    case commit(Provider, String)
}

/// A project's tabs (S-131). Queue is drawn today; Lanes and Roadmap land with their slices, and
/// the place already keeps whichever was open.
public enum ProjectTab: String, Codable, Sendable, CaseIterable {
    case queue, lanes, roadmap
}

/// Where the user was in one project (S-131), by queue key, never by position.
public struct ProjectPlace: Codable, Equatable, Sendable {
    public var tab: ProjectTab
    /// The lane, version, state and work-kind filters that were on, as `dimension=value` names
    /// (S-132's `WorkFilters`).
    public var filters: [String]
    /// The list's sort, by name (`title`, `-title` reversed); nil for dispatch order. Sorting never
    /// changes dispatch order.
    public var sort: String?
    /// The selected row's queue key, or the Results filter's selected attempt.
    public var selection: String?
    /// The queue row the queue returns to (S-167), by queue key, kept only while `selection` is an
    /// attempt; nil otherwise and in memory written before S-167.
    public var row: String?
    /// The attempt the Results filter returns to (S-167), as `Navigation.resultKey`, kept only while
    /// `selection` is not one.
    public var result: String?

    /// The queue's selected row: the selection when it is a row, else the row it replaced.
    public var queueRow: String? {
        guard let selection, Navigation.execution(in: selection) == nil else { return row }
        return selection
    }

    /// The Results filter's selected attempt: the selection when it is one, else the one it replaced.
    public var resultSelection: String? {
        guard let selection, Navigation.execution(in: selection) != nil else { return result }
        return selection
    }
    /// The queue key of the top visible row, kept as a key so a refresh that reorders the queue
    /// returns to the same row rather than the same offset.
    public var scrollAnchor: String?
    /// The search text (S-132); nil for none. Memory written before S-132 reads as none.
    public var search: String?
    /// Whether the Results filter is on (S-137); nil for off. Memory written before reads as off.
    public var results: Bool?

    public init(
        tab: ProjectTab = .queue, filters: [String] = [], sort: String? = nil, selection: String? = nil,
        scrollAnchor: String? = nil, search: String? = nil, results: Bool? = nil, row: String? = nil,
        result: String? = nil
    ) {
        self.tab = tab
        self.filters = filters
        self.sort = sort
        self.selection = selection
        self.scrollAnchor = scrollAnchor
        self.search = search
        self.results = results
        self.row = row
        self.result = result
    }
}

/// One host's workspace memory (S-131): the last destination, the open project, the pinned
/// projects in pin order and each project's place, keyed by repository.
public struct WorkspaceMemory: Codable, Equatable, Sendable {
    public var view: String?
    /// The open project's repository; nil for all projects.
    public var project: String?
    public var pinned: [String]
    public var pinsCollapsed: Bool
    /// Each project's place by repository; all projects' place under `allProjects`.
    public var places: [String: ProjectPlace]

    /// The place key of the all-projects list: no repository is named with an empty string.
    public static let allProjects = ""

    public init(
        view: String? = nil, project: String? = nil, pinned: [String] = [], pinsCollapsed: Bool = false,
        places: [String: ProjectPlace] = [:]
    ) {
        self.view = view
        self.project = project
        self.pinned = pinned
        self.pinsCollapsed = pinsCollapsed
        self.places = places
    }

    var placeKey: String { project ?? Self.allProjects }
}

/// Where workspace memory lasts between launches, by host (S-131).
@MainActor
public protocol WorkspaceMemoryStore: AnyObject {
    func load(host: String) -> WorkspaceMemory
    func save(_ memory: WorkspaceMemory, host: String)
}

/// Workspace memory in user defaults: one JSON value holding every host's memory, so the same
/// Mac reading two hosts keeps two places. Unreadable data reads as nothing remembered.
@MainActor
public final class DefaultsWorkspaceMemoryStore: WorkspaceMemoryStore {
    public static let key = "workspace.memory"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load(host: String) -> WorkspaceMemory {
        all()[host] ?? WorkspaceMemory()
    }

    public func save(_ memory: WorkspaceMemory, host: String) {
        var hosts = all()
        hosts[host] = memory
        if let data = try? JSONEncoder().encode(hosts) { defaults.set(data, forKey: Self.key) }
    }

    private func all() -> [String: WorkspaceMemory] {
        guard let data = defaults.data(forKey: Self.key) else { return [:] }
        return (try? JSONDecoder().decode([String: WorkspaceMemory].self, from: data)) ?? [:]
    }
}

/// Workspace memory in a JSON file, for a window reading an isolated store
/// (`-CroisquesseinStoreFolder`): its place lives beside that store, never in the app's defaults.
@MainActor
public final class FileWorkspaceMemoryStore: WorkspaceMemoryStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load(host: String) -> WorkspaceMemory {
        all()[host] ?? WorkspaceMemory()
    }

    public func save(_ memory: WorkspaceMemory, host: String) {
        var hosts = all()
        hosts[host] = memory
        try? JSONEncoder().encode(hosts).write(to: url, options: .atomic)
    }

    private func all() -> [String: WorkspaceMemory] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: WorkspaceMemory].self, from: data)) ?? [:]
    }

    /// The app window's store: beside an isolated store when the app was given one, otherwise
    /// the app's defaults.
    public static func forApp(defaults: UserDefaults = .standard) -> any WorkspaceMemoryStore {
        guard let folder = defaults.string(forKey: Store.folderOverrideKey), !folder.isEmpty else {
            return DefaultsWorkspaceMemoryStore(defaults: defaults)
        }
        let path = (folder as NSString).expandingTildeInPath
        return FileWorkspaceMemoryStore(url: URL(fileURLWithPath: path).appendingPathComponent("workspace-memory.json"))
    }
}

private struct NavigationKey: EnvironmentKey {
    static let defaultValue: Navigation? = nil
}

private struct CaptureMemoryKey: EnvironmentKey {
    static let defaultValue: WorkspaceMemory? = nil
}

private struct CapturePageKey: EnvironmentKey {
    static let defaultValue: Int? = nil
}

private struct CaptureTraceKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct CaptureMetricsKey: EnvironmentKey {
    static let defaultValue: MetricsPlace? = nil
}

private struct CaptureActivityReturnKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct CaptureResultReturnKey: EnvironmentKey {
    static let defaultValue: String? = nil
}
private struct CaptureInboxKey: EnvironmentKey {
    static let defaultValue = InboxCapture()
}
/// What a capture of the Inbox draws open (S-181), since a capture has no pointer: the requests
/// whose long output and diff are expanded, and the one whose Drop is waiting for confirmation.
public struct InboxCapture: Equatable, Sendable {
    public var expanded: Set<String> = []
    public var dropping: String?
    public init(expanded: Set<String> = [], dropping: String? = nil) {
        self.expanded = expanded
        self.dropping = dropping
    }
}
private struct MorningSummaryMinuteKey: EnvironmentKey {
    static let defaultValue = NotificationSettings.defaultMorningSummaryMinute
}

extension EnvironmentValues {
    /// When the morning summary is due, in minutes past midnight (S-161): Settings → Notifications'
    /// time in the window, the default elsewhere. Overview's summary covers the day before it.
    public var morningSummaryMinute: Int {
        get { self[MorningSummaryMinuteKey.self] }
        set { self[MorningSummaryMinuteKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// The Metrics place a capture draws (S-160): its period and selected figure, with no window.
    public var captureMetrics: MetricsPlace? {
        get { self[CaptureMetricsKey.self] }
        set { self[CaptureMetricsKey.self] = newValue }
    }

    /// The destination a capture of Activity draws Back to (S-160), as evidence opened from it; nil for none.
    public var captureActivityReturn: String? {
        get { self[CaptureActivityReturnKey.self] }
        set { self[CaptureActivityReturnKey.self] = newValue }
    }
    /// The destination a capture's open result draws Back to (B-37), as a result opened from it; nil for none.
    public var captureResultReturn: String? {
        get { self[CaptureResultReturnKey.self] }
        set { self[CaptureResultReturnKey.self] = newValue }
    }
    /// The Inbox's open evidence and pending Drop a capture draws (S-181); nothing open by default.
    public var captureInbox: InboxCapture {
        get { self[CaptureInboxKey.self] }
        set { self[CaptureInboxKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// The window's navigation model. Nil (the default) outside a window, in a capture or a test,
    /// where choosing an entry jumps nowhere.
    public var navigation: Navigation? {
        get { self[NavigationKey.self] }
        set { self[NavigationKey.self] = newValue }
    }

    /// The workspace memory a capture draws (S-131): its open project and pins, with no window.
    public var captureMemory: WorkspaceMemory? {
        get { self[CaptureMemoryKey.self] }
        set { self[CaptureMemoryKey.self] = newValue }
    }

    /// The page of Projects' list a capture draws (S-132), from 0; nil for the first.
    public var capturePage: Int? {
        get { self[CapturePageKey.self] }
        set { self[CapturePageKey.self] = newValue }
    }

    /// The followed item a capture's inspector draws (S-134), with Back to the place's selected
    /// row; nil for none.
    public var captureTrace: String? {
        get { self[CaptureTraceKey.self] }
        set { self[CaptureTraceKey.self] = newValue }
    }
}
