import CroisquesseinKit
import Foundation

/// Overview (S-161): which projects need attention, what is running or scheduled, the service's
/// health, the accounts available, the last refresh and the morning summary, all projected once
/// from one snapshot. Exceptions come first. Every count names the list it opens, and that list
/// holds exactly what was counted: the same snapshot, the same filters, the same period.
public struct OverviewModel: Sendable {
    /// How current the window's reading of the service is. A service never reached, a reading that
    /// has gone stale and a current one are three states, never one.
    public enum Health: Equatable, Sendable {
        /// The service has not answered this window yet.
        case missing
        /// The last refresh failed; what shows is from `since`, and changes are off.
        case stale(since: Date)
        /// The service answered at `at`.
        case current(at: Date)
    }

    /// Where a count or an exception leads.
    public enum Link: Hashable, Sendable {
        /// Every open request, each once.
        case inbox
        /// The open human decisions.
        case decisions
        /// Running and scheduled work.
        case sessions
        /// Every account's availability.
        case accounts
        /// Projects on `project` (nil for all), showing only rows in `state`, or every row.
        case list(project: String?, state: BoardStatus?)
        /// Projects on `project` at its own place: its filters, sort and row as it was left.
        case project(String)
        /// One stored attempt, in its project's Results.
        case result(execution: String, project: String?)
        /// An item's history in Activity, when no attempt of it is stored.
        case history(item: String)
        /// S-171: one queue row, opened in the project that holds it.
        case item(String)
        /// S-171: a setting route's destination and target (an account's card, its setup check),
        /// followed with Back to Overview.
        case route(view: String, item: String?)

        /// S-171: the link that follows `route`.
        public static func follow(_ route: SettingRoute) -> Link { .route(view: route.view, item: route.item) }
    }

    /// S-171: what the eligible rows can do now, apart from whether the queue counts them eligible.
    /// Only a current review verifies one start; this never counts a row startable on less.
    public enum Capacity: Equatable, Sendable {
        /// The service's chooser names an account whose usage was read and that takes new work,
        /// and the setup was read: `startable` eligible rows have no missing prompt or checkout.
        case verified(startable: Int, account: Provider)
        /// Every account refuses new work: each one's leading reason and remedy, in account order.
        case blocked([StartCheck.Blocker])
        /// Not known: no setup read, no usage read, or no account named by the chooser.
        case unknown

        public var isBlocked: Bool {
            if case .blocked = self { true } else { false }
        }
    }

    /// One line of the morning summary and the record it opens, if any. A count heads the lines
    /// that follow it, which are exactly what it counted, each opening its own record.
    public struct SummaryLine: Equatable, Sendable {
        public let line: MorningSummaryText.Line
        public let link: Link?
    }

    /// One project with what holds it, in Overview's order.
    public struct Project: Identifiable, Equatable, Sendable {
        public let repository: String
        /// Its open requests, each counted once.
        public let requests: Int
        /// Each state that holds rows back, with how many, worst first: parked, rejected, waiting on
        /// a decision, waiting on an item. States with no rows are left out.
        public let held: [Held]
        public let ready: Int
        public let total: Int
        /// The project last open in Projects, which Overview keeps marked on return.
        public let isLast: Bool
        /// S-185: each other state its rows are in (running, built, in a landing and so on), with how
        /// many, in the board's status order, so held, ready and these add up to `total`.
        public let residual: [Held]

        public var id: String { repository }
        /// Whether anything in it waits on a person or holds work back.
        public var needsAttention: Bool { requests > 0 || !held.isEmpty }
        /// How much it holds back: its requests and its held rows.
        public var weight: Int { requests + held.map(\.count).reduce(0, +) }
    }

    /// Rows held in one state.
    public struct Held: Equatable, Sendable, Identifiable {
        public let state: BoardStatus
        public let count: Int
        public var id: BoardStatus { state }
    }

    /// The states that hold work back, in the order Overview names them.
    public static let heldStates: [BoardStatus] = [.parked, .rejected, .waitingOnDecision, .waitingOnItem]

    /// S-185: one row waiting on a decision, and which of its decisions the user can answer: those
    /// Decisions lists as open questions. A row may wait on decisions none of which is one.
    public struct Blocked: Identifiable, Equatable, Sendable {
        /// The row's queue key.
        public let id: String
        public let repository: String
        /// The decisions it waits on, as the queue names them.
        public let decisions: [String]
        /// The open questions among them, by their Decisions id.
        public let questions: [String]
        /// Whether the user can answer anything that frees it.
        public var answerable: Bool { !questions.isEmpty }
    }

    public let health: Health
    /// S-185: whether the health line names the refresh time itself. In the window the header
    /// above every destination already names it, so Overview shows it once, there.
    public let namesRefreshTime: Bool
    /// Every open request, each once: the Inbox badge's count.
    public let requests: Int
    /// The open human decisions among them, each once whether the decisions read, the Inbox or both list it.
    public let decisions: Int
    /// S-185: the open questions Decisions lists, each once: what Questions for you counts and opens.
    public let questions: Int
    /// S-185: every row waiting on a decision, across every project, in queue order: what the
    /// blocked count counts and the list filtered to that state shows.
    public let blocked: [Blocked]
    /// Sessions whose process is live.
    public let running: Int
    /// When a scheduled run starts, or nil for none.
    public let scheduled: Date?
    /// Rows nothing holds back, across every project: the queue's eligible rows.
    public let ready: Int
    /// S-171: whether those rows can start now, kept apart from their eligibility.
    public let capacity: Capacity
    /// S-171: the row the service dispatches next, or the first eligible one, with its number.
    public let next: ProjectsListModel.Row?
    /// Accounts that may take work now.
    public let available: Int
    /// Every account the service knows.
    public let accounts: Int
    /// Accounts with no usage reading: unknown, never counted as available or as zero.
    public let unread: Int
    /// S-188: who can take new work, as Accounts and a review read it.
    public let takers: AccountTakers
    /// S-188: where the accounts count leads: with none available, straight to the failed setup
    /// check or the first account that cannot take work; otherwise Accounts.
    public var accountsLink: Link { takers.route.map(Link.follow) ?? .accounts }
    /// Projects needing attention first, heaviest first; then the rest in queue order.
    public let projects: [Project]
    /// The project last open in Projects, or nil for all projects.
    public let lastProject: String?
    /// The morning summary these records give, or nil when the history cannot be read.
    public let summary: MorningSummary?
    /// The stored attempts up to the summary's cutoff, oldest first, which its items open.
    private let attempts: [ItemResult]

    public init(
        snapshot: CroisquesseinSnapshot, status: WorkspaceStatus?, lastProject: String? = nil,
        morningMinute: Int = NotificationSettings.defaultMorningSummaryMinute, calendar: Calendar = .autoupdatingCurrent
    ) {
        health = Self.health(status, at: snapshot.now)
        let inbox = InboxViewModel(snapshot: snapshot).entries
        requests = inbox.count
        // A decision listed by both the decisions read and the Inbox is one request.
        let decisionIDs = Set(inbox.filter { $0.kind == .deferredDecision }.map(\.id))
            .union(snapshot.queue.decisions.map(\.inboxID))
        decisions = decisionIDs.count
        namesRefreshTime = status == nil
        let open = DecisionsViewModel(snapshot: snapshot).questions.map(\.id)
        questions = open.count
        running = snapshot.sessions.running.count
        scheduled = (snapshot.hostedRun?.pending ?? snapshot.runControl?.pending)?.reset.at

        let list = ProjectsListModel(snapshot: snapshot)
        ready = list.ready
        let items = Dictionary(snapshot.queue.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let asked = Set(open)
        blocked = list.rows.filter { $0.status == .waitingOnDecision }.map { row in
            let decisions = items[row.id]?.waitsOnDecisions ?? []
            // The Inbox names a decision by its project and id, as `OwedDecision.inboxID` does.
            let linked = decisions.map { "decision:\(row.repository):\($0)" }.filter(asked.contains)
            return Blocked(id: row.id, repository: row.repository, decisions: decisions, questions: linked)
        }
        let usage = Dictionary(snapshot.ledger.accounts.map { ($0.provider, $0) }, uniquingKeysWith: { first, _ in first })
        accounts = snapshot.accounts.accounts.count
        // B-41: the Accounts card's availability (S-177), so a pause, a failed setup check or the
        // ledger each keep an account out; one with no usage reading stays unread, not available.
        // S-188: read once, as Accounts and a review read it.
        let takers = AccountTakers(snapshot: snapshot)
        self.takers = takers
        available = takers.available
        unread = snapshot.accounts.accounts.filter { usage[$0.provider] == nil }.count
        next = list.next ?? list.rows.first { $0.status == .eligible }
        capacity = Self.capacity(snapshot, eligible: list.rows.filter { $0.status == .eligible }.map(\.id))

        self.lastProject = lastProject
        var seen: Set<String> = []
        let repositories = (list.projects + inbox.compactMap(\.repository)).filter { seen.insert($0).inserted }
        let rows = repositories.map { repository in
            let rows = list.rows.filter { $0.repository == repository }
            let held = Self.heldStates.compactMap { state -> Held? in
                let count = rows.filter { $0.status == state }.count
                return count > 0 ? Held(state: state, count: count) : nil
            }
            // S-185: and every other state its rows are in, so the counts add up to its total.
            let residual = BoardStatus.allCases.compactMap { state -> Held? in
                guard state != .eligible, !Self.heldStates.contains(state) else { return nil }
                let count = rows.filter { $0.status == state }.count
                return count > 0 ? Held(state: state, count: count) : nil
            }
            return Project(
                repository: repository, requests: inbox.filter { $0.repository == repository }.count, held: held,
                ready: rows.filter { $0.status == .eligible }.count, total: rows.count, isLast: repository == lastProject,
                residual: residual)
        }
        let attention = rows.enumerated().filter { $0.element.needsAttention }.sorted { left, right in
            left.element.weight != right.element.weight ? left.element.weight > right.element.weight : left.offset < right.offset
        }.map(\.element)
        projects = attention + rows.filter { !$0.needsAttention }
        let summary = snapshot.morningSummary(minute: morningMinute, calendar: calendar)
        self.summary = summary
        attempts = summary.map { summary in (snapshot.results?.results ?? []).filter { $0.endedAt <= summary.cutoff } } ?? []
    }

    /// S-171: the eligible rows' capacity from the snapshot's accounts, setup and the chooser's best
    /// account. Every account refusing is blocked whatever else is known; otherwise anything the
    /// snapshot does not say leaves it unknown.
    static func capacity(_ snapshot: CroisquesseinSnapshot, eligible: [String]) -> Capacity {
        let cards = AccountsViewModel(snapshot: snapshot).cards
        if !cards.isEmpty, cards.allSatisfy({ $0.availability.verdict == .blocked }) {
            return .blocked(cards.map { .account($0.provider, $0.availability) })
        }
        guard let setup = snapshot.config.setup, let best = snapshot.ledger.bestAccount,
              cards.first(where: { $0.provider == best })?.availability.verdict == .available else { return .unknown }
        let items = Dictionary(snapshot.queue.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let startable = eligible.compactMap { items[$0] }.filter {
            StartBlocker.setup(for: $0, in: setup)?.isEmpty == true
        }.count
        return .verified(startable: startable, account: best)
    }

    /// Nothing running, scheduled, owed or held, on a current reading: clean idle, which is not
    /// the same as a service that never answered or a reading gone stale.
    public var isCleanIdle: Bool {
        guard case .current = health else { return false }
        return requests == 0 && running == 0 && scheduled == nil && !projects.contains(where: \.needsAttention)
    }

    /// S-185: the rows waiting on a decision that no open question can free: what the line under
    /// the blocked count explains before the list opens.
    public var unanswerable: Int { blocked.filter { !$0.answerable }.count }

    /// S-185: the open questions that some blocked row waits on, each once.
    public var linkedQuestions: Int { Set(blocked.flatMap(\.questions)).count }

    /// S-185: where the blocked count leads: every project's rows waiting on a decision.
    public static let blockedLink = Link.list(project: nil, state: .waitingOnDecision)

    /// The projects needing attention, in Overview's order.
    public var exceptions: [Project] { projects.filter(\.needsAttention) }
    /// The projects nothing holds, in queue order.
    public var quiet: [Project] { projects.filter { !$0.needsAttention } }

    /// The morning summary's lines, each with what it opens: a landed or parked item its stored
    /// attempt (else its history), the Inbox count the Inbox, a cooling account Accounts.
    public var summaryLines: [SummaryLine] {
        guard let summary else { return [] }
        return MorningSummaryText.lines(summary).map { line in
            switch line {
            case .landedItem(let item): SummaryLine(line: line, link: Self.record(item, step: .closed, in: attempts))
            case .parkedItem(let parked): SummaryLine(line: line, link: Self.record(parked.item, step: .parked, in: attempts))
            case .inbox: SummaryLine(line: line, link: .inbox)
            case .reset: SummaryLine(line: line, link: .accounts)
            case .quiet, .landed, .parked, .tokens: SummaryLine(line: line, link: nil)
            }
        }
    }

    /// The newest attempt at `item` that ended in `step` before the summary's cutoff, else its history.
    static func record(_ item: MorningSummary.Item, step: OutcomeAction.Step, in attempts: [ItemResult]) -> Link {
        let match = attempts.last { attempt in
            attempt.item == item.id && attempt.step == step && (item.repository == nil || attempt.repository == item.repository)
        }
        guard let match else { return .history(item: item.id) }
        return .result(execution: match.execution, project: match.repository)
    }

    static func health(_ status: WorkspaceStatus?, at now: Date?) -> Health {
        guard let status else { return now.map { .current(at: $0) } ?? .missing }
        guard let last = status.lastRefresh else { return .missing }
        return status.failure == nil ? .current(at: last) : .stale(since: last)
    }

    /// Opens what `link` names in the window. Nothing without one, as in a capture.
    @MainActor public static func open(_ link: Link, in navigation: Navigation?) {
        guard let navigation else { return }
        switch link {
        case .inbox: navigation.show(Navigation.inbox)
        case .decisions: navigation.show(Navigation.questions)
        case .sessions: navigation.show(Navigation.sessions)
        case .accounts: navigation.show(OverviewModel.accountsView)
        case let .list(project, state): navigation.openList(project: project, state: state)
        case .project(let project): navigation.open(project: project)
        case let .result(execution, project): navigation.open(result: execution, project: project)
        case .history(let item): navigation.openHistory(item: item)
        case .item(let item): navigation.show(Navigation.projects, item: item)
        case let .route(view, item):
            // A setting's route keeps its own Back to Overview (S-171).
            return navigation.follow(SettingRoute(view: view, item: item), link: "overview.capacity")
        }
        // S-185: whatever a count opened offers Back to Overview.
        navigation.openedFromOverview()
    }

    /// Accounts' catalog name.
    static let accountsView = "accounts"
}

/// Overview's words, in the `Workspace` table (S-161).
public enum OverviewStrings {
    public static let keys = [
        "workspace.overview.title", "workspace.overview.health.missing", "workspace.overview.health.stale",
        "workspace.overview.health.current", "workspace.overview.health.idle", "workspace.overview.requests",
        "workspace.overview.decisions", "workspace.overview.running", "workspace.overview.scheduled",
        "workspace.overview.scheduled.none", "workspace.overview.accounts", "workspace.overview.accounts.unread",
        "workspace.overview.projects", "workspace.overview.projects.quiet", "workspace.overview.projects.none",
        "workspace.overview.project.last", "workspace.overview.project.open", "workspace.overview.project.held",
        "workspace.overview.project.requests", "workspace.overview.continue", "workspace.overview.summary",
        "workspace.overview.summary.period", "workspace.overview.summary.unavailable", "workspace.overview.work",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    static func count(_ key: String, _ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text(key, bundle: bundle), locale: locale, count)
    }

    /// "Nothing needs you", "1 request needs you", "3 requests need you".
    public static func requests(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        Self.count("workspace.overview.requests", count, bundle: bundle, locale: locale)
    }

    /// "No open decisions", "1 open decision", "2 open decisions".
    public static func decisions(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        Self.count("workspace.overview.decisions", count, bundle: bundle, locale: locale)
    }

    /// "Nothing running", "1 session running", "2 sessions running".
    public static func running(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        Self.count("workspace.overview.running", count, bundle: bundle, locale: locale)
    }

    /// "Run scheduled for 18 Dec, 14:00", or "No run scheduled".
    public static func scheduled(
        _ date: Date?, bundle: Bundle? = nil, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        guard let date else { return text("workspace.overview.scheduled.none", bundle: bundle) }
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.abbreviated).hour().minute()
        return String(format: text("workspace.overview.scheduled", bundle: bundle), locale: locale, date.formatted(style))
    }

    /// "Accounts available: 1 of 2".
    public static func accounts(_ available: Int, of total: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.overview.accounts", bundle: bundle), locale: locale, available, total)
    }

    /// "1 account has no usage reading", or nothing for none.
    public static func unread(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        Self.count("workspace.overview.accounts.unread", count, bundle: bundle, locale: locale)
    }

    /// "Waiting on an item: 2", one held state's count. `boardBundle` holds the state words.
    public static func held(
        _ held: OverviewModel.Held, bundle: Bundle? = nil, boardBundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        let word = boardBundle.map { held.state.word(bundle: $0) } ?? held.state.word
        return String(format: text("workspace.overview.project.held", bundle: bundle), locale: locale, held.count, word)
    }

    /// "No requests", "1 request", "2 requests".
    public static func projectRequests(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        Self.count("workspace.overview.project.requests", count, bundle: bundle, locale: locale)
    }

    /// A project row's spoken name: "Open alpha".
    public static func openProject(_ name: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.overview.project.open", bundle: bundle), name)
    }

    /// The way back to the last project: "Continue in alpha".
    public static func continueIn(_ name: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.overview.continue", bundle: bundle), name)
    }

    /// The service's state in words: "Service not reached yet", "Last refresh failed; showing 09:27",
    /// "Up to date at 09:30".
    public static func health(
        _ health: OverviewModel.Health, bundle: Bundle? = nil, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        func time(_ date: Date) -> String {
            date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
        }
        switch health {
        case .missing: return text("workspace.overview.health.missing", bundle: bundle)
        case .stale(let since):
            return String(format: text("workspace.overview.health.stale", bundle: bundle), locale: locale, time(since))
        case .current(let at):
            return String(format: text("workspace.overview.health.current", bundle: bundle), locale: locale, time(at))
        }
    }

    /// The summary's period: "17 Dec, 08:00 to 18 Dec, 08:00".
    public static func period(
        _ summary: MorningSummary, bundle: Bundle? = nil, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.abbreviated).hour().minute()
        return String(format: text("workspace.overview.summary.period", bundle: bundle), locale: locale,
                      summary.since.formatted(style), summary.cutoff.formatted(style))
    }
}

extension PolishProjectsStrings {
    /// S-185's keys: what Overview's question and blocked counts say, and its health line in the
    /// window, where the header names the refresh time.
    public static let overviewKeys = [
        "projects.overview.questions", "projects.overview.blocked", "projects.overview.unanswerable",
        "projects.overview.health.current", "projects.overview.health.stale",
    ]

    private static func overviewCount(_ key: String, _ count: Int, bundle: Bundle?, locale: Locale) -> String {
        String(format: text(key, bundle: bundle), locale: locale, count)
    }

    /// "No questions for you", "1 question for you", "2 questions for you": the open questions
    /// Decisions lists.
    public static func questions(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        overviewCount("projects.overview.questions", count, bundle: bundle, locale: locale)
    }

    /// "Nothing waits on a decision", "1 item waits on a decision", "2 items wait on decisions".
    public static func blocked(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        overviewCount("projects.overview.blocked", count, bundle: bundle, locale: locale)
    }

    /// Under the blocked count: "1 of them has no question for you to answer".
    public static func unanswerable(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        overviewCount("projects.overview.unanswerable", count, bundle: bundle, locale: locale)
    }

    /// Overview's health line. With `timed` (no header above it) it names the time, as S-161 did;
    /// in the window "Up to date", or that the counts are from the last good refresh.
    public static func health(
        _ health: OverviewModel.Health, timed: Bool, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        switch health {
        case .current where !timed: text("projects.overview.health.current", bundle: bundle)
        case .stale where !timed: text("projects.overview.health.stale", bundle: bundle)
        default: OverviewStrings.health(health, bundle: bundle, locale: locale, timeZone: timeZone)
        }
    }

    /// "Back to Overview", in Settings' words for every Back to a destination.
    public static func backToOverview(bundle: Bundle? = nil) -> String {
        PolishSetupStrings.back(to: OverviewStrings.text("workspace.overview.title", bundle: bundle), bundle: bundle)
    }
}
