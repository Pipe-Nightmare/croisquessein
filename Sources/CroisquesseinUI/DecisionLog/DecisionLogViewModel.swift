import CroisquesseinKit
import Foundation

/// The decision log's filters (S-36): by run, by item and by account, each off when nil; since
/// S-150 Activity's, by project too. Set filters intersect: an entry is kept only when it matches
/// every one.
public struct DecisionLogFilter: Equatable, Sendable {
    /// The repository, as the log names it (S-150).
    public var project: String?
    public var run: String?
    public var item: String?
    public var account: Provider?
    /// The Metrics period a figure covers (S-180): only what happened in it.
    public var period: ActivityPeriod?

    public init(project: String? = nil, run: String? = nil, item: String? = nil, account: Provider? = nil,
                period: ActivityPeriod? = nil) {
        self.project = project
        self.run = run
        self.item = item
        self.account = account
        self.period = period
    }

    /// No filter set: every entry is kept.
    public static let none = DecisionLogFilter()

    public var isEmpty: Bool { self == .none }

    /// Whether `entry` matches every filter that is set.
    public func keeps(_ entry: DecisionEntryModel) -> Bool {
        keeps(project: entry.repository, run: entry.run, item: entry.item, account: entry.account, at: entry.at)
    }

    /// Whether an event with these fields matches every filter that is set. An event without a
    /// run or an account, such as a recorded answer, matches no run or account filter; one without a
    /// time matches no period.
    public func keeps(project: String, run: String?, item: String, account: Provider?, at: Date? = nil) -> Bool {
        (self.project.map { $0 == project } ?? true)
            && (self.run.map { $0 == run } ?? true)
            && (self.item.map { $0 == item } ?? true)
            && (self.account.map { $0 == account } ?? true)
            && (self.period.map { period in at.map(period.contains) ?? false } ?? true)
    }
}

/// A Metrics period as an Activity filter (S-180): the `days` days up to `end`, the moment the figures
/// describe, bounded as `Metrics` bounds them: after the start, up to and including the end.
public struct ActivityPeriod: Equatable, Sendable {
    public let days: Int
    public let end: Date

    public init(days: Int, end: Date) {
        self.days = days
        self.end = end
    }

    public var start: Date { end - TimeInterval(days) * 86_400 }

    public func contains(_ date: Date) -> Bool { date > start && date <= end }
}

/// One logged decision as the view draws it: its time and item in the monospaced detail style, its
/// account, and its reason exactly as logged.
public struct DecisionEntryModel: Identifiable, Equatable, Sendable {
    /// The entry's place in the log as written, so two decisions alike in every field stay apart.
    public let id: Int
    public let at: Date
    public let run: String
    public let item: String
    /// The repository the item lands in, as logged (S-150).
    public let repository: String
    public let kind: Decision.Kind
    public let account: Provider?
    /// The reason verbatim: the log is the record, and the view never rewrites it.
    public let reason: String

    /// The account's hue, or nil for a decision that sent the item nowhere.
    public var hue: PaletteRole? {
        switch account {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        case nil: nil
        }
    }

    /// The account's name, or "No account" for a decision that sent the item nowhere.
    public func accountText(bundle: Bundle? = nil) -> String {
        account?.displayName ?? DecisionLogStrings.string("decisions.account.none", bundle: bundle)
    }

    /// The kind as a word: "Dispatched", "Waiting", "Tier changed", "Parked", "Unparked", and an
    /// unattended run's "Outcome", "Handed off" and "Stopped".
    public func kindText(bundle: Bundle? = nil) -> String {
        DecisionLogStrings.string(Self.kindKey(kind), bundle: bundle)
    }

    /// `2026-12-11 09:14:05Z`: the time to the second, in UTC, the same in every locale, so a time
    /// reads as the log's own record of it.
    public var timeText: String {
        at.formatted(.iso8601).replacingOccurrences(of: "T", with: " ")
    }

    static func kindKey(_ kind: Decision.Kind) -> String {
        switch kind {
        case .dispatch: "decisions.kind.dispatch"
        case .wait: "decisions.kind.wait"
        case .tierChange: "decisions.kind.tierChange"
        case .park: "decisions.kind.park"
        case .unpark: "decisions.kind.unpark"
        case .outcome: "decisions.kind.outcome"
        case .resume: "decisions.kind.resume"
        case .stop: "decisions.kind.stop"
        }
    }
}

/// What the view shows instead of entries: an empty log, or a filter that keeps none.
public enum DecisionLogEmptyState: Equatable, Sendable {
    case noDecisions
    case noMatch

    public var titleKey: String {
        switch self {
        case .noDecisions: "decisions.empty"
        case .noMatch: "decisions.noMatch"
        }
    }

    public var detailKey: String { titleKey + ".detail" }
}

/// The decision log, composed from `DecisionsState` alone: every entry newest first, each reason
/// verbatim, kept by the filter.
public struct DecisionLogViewModel: Equatable, Sendable {
    /// The entries the filter keeps, newest first; of two logged at the same second, the later
    /// written comes first.
    public let entries: [DecisionEntryModel]
    /// How many decisions the log holds, before filtering.
    public let total: Int
    public let filter: DecisionLogFilter
    /// Every run the log names, newest first: the run filter's choices.
    public let runs: [String]
    /// Every item the log names, in the order of its newest decision: the item filter's choices.
    public let items: [String]
    /// Every account the log names, in `Provider.allCases` order: the account filter's choices.
    public let accounts: [Provider]

    public init(decisions: DecisionsState, filter: DecisionLogFilter = .none) {
        let newestFirst = decisions.decisions.enumerated().sorted { lhs, rhs in
            lhs.element.at != rhs.element.at ? lhs.element.at > rhs.element.at : lhs.offset > rhs.offset
        }
        let all = newestFirst.map { offset, decision in
            DecisionEntryModel(
                id: offset, at: decision.at, run: decision.run, item: decision.item,
                repository: decision.repository, kind: decision.kind,
                account: decision.account, reason: decision.reason)
        }
        total = all.count
        self.filter = filter
        entries = all.filter(filter.keeps)
        runs = Self.unique(all.map(\.run))
        items = Self.unique(all.map(\.item))
        let named = Set(all.compactMap(\.account))
        accounts = Provider.allCases.filter(named.contains)
    }

    /// Nil while there are entries to show; otherwise why there are none.
    public var emptyState: DecisionLogEmptyState? {
        if total == 0 { return .noDecisions }
        return entries.isEmpty ? .noMatch : nil
    }

    /// Jumps to `entry`'s item: the board, with that item selected.
    @MainActor
    public static func choose(_ entry: DecisionEntryModel, in navigation: Navigation) {
        navigation.show(Navigation.board, item: entry.item)
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }
}

/// Strings in the `DecisionLog` table, `Resources/DecisionLog.xcstrings`.
public enum DecisionLogStrings {
    public static let table = "DecisionLog"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "12 decisions", with each locale's plurals.
    public static func count(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("decisions.count", bundle: bundle), locale: locale, count)
    }

    /// "3 of 12 shown", when a filter is set.
    public static func filteredCount(
        _ shown: Int, of total: Int, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        String(format: string("decisions.count.filtered", bundle: bundle), locale: locale, shown, total)
    }
}

// MARK: - Activity (S-150)

/// Activity (S-150; docs/WORKSPACE.md): what happened and why. The decision log's routing, every
/// stored attempt, the outcome steps taken on them and the confirmed answers that let work resume,
/// grouped by project and then item. Within an item the events read oldest first, split by the
/// attempt each belongs to; items with the newest activity come first.
///
/// Every reason, ruling and technical field is shown as recorded. Each event names the exact
/// attempt it belongs to by what it does (`ResultHistory.attempt(for:)`), opens that attempt's
/// durable result, its live session while one is running, or the recorded answer, and says why
/// when none of those can be opened.
public struct ActivityModel: Equatable, Sendable {
    /// What an event records.
    public enum EventKind: Equatable, Sendable {
        /// A logged decision: routing, a hand-off, an outcome step or a run's stop.
        case routing(Decision.Kind)
        /// A stored attempt's session ended.
        case attempt
        /// A confirmed answer to a human decision.
        case answer
    }

    /// Where an event leads.
    public enum Link: Equatable, Sendable {
        /// The stored attempt, in Projects → Results.
        case result(execution: String, project: String?)
        /// The live session at the item, in Sessions, while the store has not recorded its attempt.
        case session(item: String)
        /// The recorded answer, in Decisions.
        case answer(id: String)
    }

    /// Why an event's evidence cannot be opened, or is incomplete.
    public enum Unavailable: Equatable, Sendable {
        /// The store is not open, so no attempt can be read.
        case history
        /// The store could not read its attempts, with why.
        case unreadable(String)
        /// The store holds no attempt for this event.
        case notRecorded
        /// The attempt is stored, but kept no session evidence.
        case noEvidence
    }

    /// One technical field, its value exactly as recorded.
    public struct Detail: Equatable, Sendable {
        /// The field's label, a `workspace.activity.detail.*` key.
        public let key: String
        public let value: String
    }

    /// One thing that happened.
    public struct Event: Identifiable, Equatable, Sendable {
        public let id: String
        public let at: Date
        public let kind: EventKind
        /// The repository, as recorded; empty when none was.
        public let project: String
        public let item: String
        /// The run it happened in; nil for an answer.
        public let run: String?
        /// The account it concerns; nil for an event that sent the item nowhere, and an answer.
        public let account: Provider?
        /// The reason or ruling verbatim; for an attempt, the exit its session ended with.
        public let text: String
        /// The stored attempt it belongs to, by execution, or nil.
        public let execution: String?
        /// That attempt's number for its item.
        public let attempt: Int?
        /// For an ended attempt, what it came to.
        public let state: ResultState?
        /// For an answer, the decision it answered, such as `D-70`.
        public let decision: String?
        public let link: Link?
        public let unavailable: Unavailable?
        /// The technical evidence, shown on request.
        public let details: [Detail]
        /// Ties at one second: routing and answers, then an attempt's end, then its outcome; then
        /// the order recorded.
        let phase: Int
        let sequence: Int

        /// Its place in an item's timeline (S-179).
        public var role: Role {
            switch kind {
            case .routing(.dispatch): .start
            case .routing(.resume): .handoff
            case .routing(.outcome): .outcome
            case .attempt: .end
            case .routing, .answer: .note
            }
        }
    }

    /// What an event is in an item's timeline (S-179): who started an attempt, the hand-off that
    /// moved it to another account, an attempt's end, an outcome step, or anything else. A hand-off
    /// is never an outcome: the item went on after it.
    public enum Role: Equatable, Sendable {
        case start, handoff, end, outcome, note
    }

    /// One stored attempt, as an item's comparison and its section header show it.
    public struct Attempt: Identifiable, Equatable, Sendable {
        public let execution: String
        public let number: Int
        public let run: String
        public let stage: String
        /// The account the dispatch or resume that began it sent it to, if logged.
        public let account: Provider?
        public let state: ResultState
        /// Why Croisquessein took its latest step, verbatim, or nil before any.
        public let reason: String?
        public let startedAt: Date
        public let endedAt: Date
        public let hasEvidence: Bool

        public var id: String { execution }
    }

    /// An item's events for one attempt, or between attempts.
    public struct Section: Identifiable, Equatable, Sendable {
        /// The attempt, or nil for events outside any.
        public let attempt: Attempt?
        /// Oldest first.
        public let events: [Event]

        public var id: String { attempt.map { "attempt:\($0.execution)" } ?? "events:\(events.first?.id ?? "")" }

        /// The section's one result link (S-179): its stored attempt, in its project.
        public func link(project: String) -> Link? {
            attempt.map { .result(execution: $0.execution, project: project.isEmpty ? nil : project) }
        }

        /// Why the attempt's evidence is incomplete, said once for the section (S-179).
        public var unavailable: Unavailable? {
            guard let attempt else { return nil }
            return attempt.hasEvidence ? nil : .noEvidence
        }

        /// Where `event` leads from its row (S-179): nothing that repeats the section's own result
        /// link, so each available result is linked once.
        public func link(of event: Event) -> Link? {
            guard attempt != nil, case .result = event.link else { return event.link }
            return nil
        }

        /// Why `event`'s evidence cannot be opened, unless the section already says it (S-179).
        public func unavailable(of event: Event) -> Unavailable? {
            event.unavailable == unavailable ? nil : event.unavailable
        }

        /// The hand-off that began the section's attempt, if one did (S-179).
        public var handoff: Event? {
            events.first.flatMap { $0.role == .handoff ? $0 : nil }
        }
    }

    /// One item's activity.
    public struct ItemGroup: Identifiable, Equatable, Sendable {
        public let project: String
        public let item: String
        /// The project's own number while the queue lists the item, else its queue key (S-179).
        public let number: String
        /// The item's title while the queue lists it in this project, the same rule as Results
        /// (S-178): another project's item of the same key never lends its title.
        public let title: String?
        /// Every attempt with a shown event, oldest first: the comparison.
        public let attempts: [Attempt]
        /// Oldest first.
        public let sections: [Section]

        public var id: String { project + "\n" + item }
        /// Every shown event, oldest first.
        public var events: [Event] { sections.flatMap(\.events) }
        /// When the newest shown event happened.
        public var latest: Date { events.last?.at ?? .distantPast }

        /// Every shown event's place in the timeline, oldest first (S-179).
        public var roles: [Role] { events.map(\.role) }

        /// One link per available result, in the order the timeline shows them (S-179).
        public var resultLinks: [Link] { sections.compactMap { $0.link(project: project) } }

        /// The item's final result as shown (S-179): its last outcome step, or its last attempt's end
        /// where no outcome is shown, once nothing has started or been handed off after it. Nil while
        /// the item is still going on, or before any result.
        public var final: Event? {
            for event in events.reversed() {
                switch event.role {
                case .outcome, .end: return event
                case .start, .handoff: return nil
                case .note: continue
                }
            }
            return nil
        }

        /// The attempt whose section begins with a hand-off right after `section` (S-179).
        public func continuation(after section: Section) -> Attempt? {
            guard let index = sections.firstIndex(where: { $0.id == section.id }), index + 1 < sections.count else {
                return nil
            }
            let next = sections[index + 1]
            return next.handoff == nil ? nil : next.attempt
        }
    }

    /// One project's items, newest activity first.
    public struct ProjectGroup: Identifiable, Equatable, Sendable {
        /// The repository; empty for events recorded without one.
        public let project: String
        public let items: [ItemGroup]

        public var id: String { project }
    }

    public let projects: [ProjectGroup]
    public let filter: DecisionLogFilter
    /// Every event, before filtering.
    public let total: Int
    /// Every event the filter keeps.
    public let shown: Int
    /// The project filter's choices, by name.
    public let projectChoices: [String]
    /// The run filter's choices, newest activity first.
    public let runs: [String]
    /// The item filter's choices, newest activity first.
    public let items: [String]
    /// The account filter's choices, in `Provider.allCases` order.
    public let accounts: [Provider]

    public init(snapshot: CroisquesseinSnapshot, filter: DecisionLogFilter = .none) {
        let all = Self.events(in: snapshot)
        let attempts = Self.attempts(in: snapshot, events: all)
        let kept = all.filter {
            filter.keeps(project: $0.project, run: $0.run, item: $0.item, account: $0.account, at: $0.at)
        }
        self.filter = filter
        total = all.count
        shown = kept.count
        let groups = Dictionary(grouping: kept) { ItemKey(project: $0.project, item: $0.item) }.map { key, events in
            Self.group(key, events: events.sorted(by: Self.chronological), attempts: attempts, queue: snapshot.queue,
                       history: snapshot.results?.results ?? [])
        }
        projects = Dictionary(grouping: groups, by: \.project)
            .map { project, items in
                ProjectGroup(project: project, items: items.sorted { lhs, rhs in
                    lhs.latest != rhs.latest ? lhs.latest > rhs.latest : lhs.item < rhs.item
                })
            }
            // Named projects by name; events recorded without one last.
            .sorted { lhs, rhs in lhs.project.isEmpty != rhs.project.isEmpty ? !lhs.project.isEmpty : lhs.project < rhs.project }
        let newestFirst = all.sorted { Self.chronological($1, $0) }
        projectChoices = Array(Set(all.map(\.project).filter { !$0.isEmpty })).sorted()
        runs = Self.unique(newestFirst.compactMap(\.run))
        items = Self.unique(newestFirst.map(\.item))
        let named = Set(all.compactMap(\.account))
        accounts = Provider.allCases.filter(named.contains)
    }

    /// Nil while there are events to show; otherwise why there are none.
    public var emptyState: DecisionLogEmptyState? {
        if total == 0 { return .noDecisions }
        return shown == 0 ? .noMatch : nil
    }

    /// Every shown event, by project, item and time.
    public var events: [Event] { projects.flatMap { $0.items.flatMap(\.events) } }

    /// The shown events of the attempt `execution`.
    public func events(of execution: String?) -> [Event] {
        guard let execution else { return [] }
        return events.filter { $0.execution == execution }
    }

    /// The attempt `execution` names, if one is shown.
    public func attempt(_ execution: String?) -> Attempt? {
        projects.lazy.flatMap { $0.items.flatMap(\.attempts) }.first { $0.execution == execution }
    }

    /// Opens what `link` leads to in the window.
    @MainActor
    public static func open(_ link: Link, in navigation: Navigation) {
        switch link {
        case .result(let execution, let project): navigation.open(result: execution, project: project)
        case .session(let item): navigation.show(Navigation.sessions, item: item)
        case .answer(let id): navigation.show(Navigation.questions, item: id)
        }
    }

    /// Shows `item` in Projects: its row, or its saved result once it has left the queue.
    @MainActor
    public static func show(item: String, in navigation: Navigation) {
        navigation.show(Navigation.board, item: item)
    }

    // MARK: Building

    private struct ItemKey: Hashable {
        let project: String
        let item: String
    }

    static func chronological(_ lhs: Event, _ rhs: Event) -> Bool {
        if lhs.at != rhs.at { return lhs.at < rhs.at }
        if lhs.phase != rhs.phase { return lhs.phase < rhs.phase }
        return lhs.sequence < rhs.sequence
    }

    private static func events(in snapshot: CroisquesseinSnapshot) -> [Event] {
        let history = snapshot.results
        let missing: Unavailable = history == nil ? .history : history?.failure.map(Unavailable.unreadable) ?? .notRecorded
        var events: [Event] = []
        var starters: [String: LoggedDecision] = [:]

        for (index, decision) in snapshot.decisions.decisions.enumerated() {
            let attempt = history?.attempt(for: decision)
            if let attempt, decision.kind.startsAttempt, starters[attempt.execution] == nil {
                starters[attempt.execution] = decision
            }
            var link: Link?
            var unavailable: Unavailable?
            if let attempt {
                link = .result(execution: attempt.execution, project: attempt.repository ?? decision.repository.nonEmpty)
                unavailable = attempt.hasEvidence ? nil : .noEvidence
            } else if decision.kind.startsAttempt, live(decision, in: snapshot.sessions) {
                link = .session(item: decision.item)
            } else if decision.kind.startsAttempt || decision.kind == .outcome {
                unavailable = missing
            }
            var details = [
                Detail(key: "run", value: decision.run), Detail(key: "kind", value: decision.kind.rawValue),
            ]
            if let account = decision.account { details.append(Detail(key: "account", value: account.rawValue)) }
            if let attempt { details += [Detail(key: "execution", value: attempt.execution)] }
            events.append(Event(
                id: "decision:\(index)", at: decision.at, kind: .routing(decision.kind), project: decision.repository,
                item: decision.item, run: decision.run, account: decision.account, text: decision.reason,
                execution: attempt?.execution, attempt: attempt?.attempt, state: nil, decision: nil, link: link,
                unavailable: unavailable, details: details, phase: decision.kind == .outcome ? 2 : 0, sequence: index))
        }

        for (index, result) in (history?.results ?? []).enumerated() {
            let starter = starters[result.execution]
            let project = result.repository ?? starter?.repository ?? ""
            events.append(Event(
                id: "attempt:\(result.execution)", at: result.endedAt, kind: .attempt, project: project,
                item: result.item, run: result.run, account: starter?.account, text: result.exit,
                execution: result.execution, attempt: result.attempt, state: result.state, decision: nil,
                link: .result(execution: result.execution, project: project.nonEmpty),
                unavailable: result.hasEvidence ? nil : .noEvidence, details: details(of: result),
                phase: 1, sequence: index))
        }

        for (index, answer) in snapshot.inbox.answered.enumerated() {
            let items = answer.resumes.isEmpty ? [answer.decision] : answer.resumes
            var details = [
                Detail(key: "decision", value: answer.decision),
                Detail(key: "confirmed", value: ResultTime.text(answer.confirmedAt)),
            ]
            if let chosen = answer.chosen { details.append(Detail(key: "choice", value: chosen.id)) }
            for item in items {
                events.append(Event(
                    id: "answer:\(answer.id):\(item)", at: answer.answeredAt, kind: .answer, project: answer.project,
                    item: item, run: nil, account: nil, text: answer.ruling, execution: nil, attempt: nil, state: nil,
                    decision: answer.decision, link: .answer(id: answer.id), unavailable: nil, details: details,
                    phase: 0, sequence: index))
            }
        }
        return events
    }

    /// Every stored attempt, by execution, with the account its first dispatch or resume chose.
    private static func attempts(in snapshot: CroisquesseinSnapshot, events: [Event]) -> [String: Attempt] {
        var accounts: [String: Provider] = [:]
        for event in events where event.kind == .attempt {
            if let execution = event.execution, let account = event.account { accounts[execution] = account }
        }
        var attempts: [String: Attempt] = [:]
        for result in snapshot.results?.results ?? [] {
            attempts[result.execution] = Attempt(
                execution: result.execution, number: result.attempt, run: result.run, stage: result.stage,
                account: accounts[result.execution], state: result.state, reason: result.reason,
                startedAt: result.startedAt, endedAt: result.endedAt, hasEvidence: result.hasEvidence)
        }
        return attempts
    }

    private static func group(
        _ key: ItemKey, events: [Event], attempts: [String: Attempt], queue: QueueState, history: [ItemResult]
    ) -> ItemGroup {
        var sections: [(attempt: Attempt?, events: [Event])] = []
        for event in events {
            let attempt = event.execution.flatMap { attempts[$0] }
            if let last = sections.last, last.attempt?.execution == attempt?.execution {
                sections[sections.count - 1].events.append(event)
            } else {
                sections.append((attempt, [event]))
            }
        }
        var seen: Set<String> = []
        let compared = sections.compactMap(\.attempt).filter { seen.insert($0.execution).inserted }
            .sorted { $0.startedAt != $1.startedAt ? $0.startedAt < $1.startedAt : $0.number < $1.number }
        // S-178's rule: the same key in the same repository; without one, only a key no two
        // repositories share.
        let row = ProjectResultsModel.queueRow(
            item: key.item, repository: key.project.nonEmpty, in: queue.items, history: history)
        return ItemGroup(
            project: key.project, item: key.item, number: row?.shownID ?? key.item, title: row?.title,
            attempts: compared,
            sections: sections.map { Section(attempt: $0.attempt, events: $0.events) })
    }

    /// Whether a session at the decision's item, in its run, began when the decision was made or
    /// after: the attempt it started, before the store records it.
    private static func live(_ decision: LoggedDecision, in sessions: SessionsState) -> Bool {
        sessions.sessions.contains { session in
            session.item == decision.item && (session.run == nil || session.run == decision.run)
                && (session.repository == nil || decision.repository.isEmpty || session.repository == decision.repository)
                && (session.startedAt.map { $0 >= decision.at.addingTimeInterval(-1) } ?? true)
        }
    }

    private static func details(of result: ItemResult) -> [Detail] {
        var details = [
            Detail(key: "execution", value: result.execution), Detail(key: "run", value: result.run),
            Detail(key: "stage", value: result.stage), Detail(key: "started", value: ResultTime.text(result.startedAt)),
            Detail(key: "ended", value: ResultTime.text(result.endedAt)), Detail(key: "exit", value: result.exit),
        ]
        if let reported = result.reported { details.append(Detail(key: "reported", value: reported.rawValue)) }
        if let step = result.step { details.append(Detail(key: "step", value: step.rawValue)) }
        if let reason = result.reason { details.append(Detail(key: "reason", value: reason)) }
        if let branch = result.branch { details.append(Detail(key: "branch", value: branch)) }
        if let number = result.pullRequest { details.append(Detail(key: "pullRequest", value: "#\(number)")) }
        if let evidence = result.evidence { details.append(Detail(key: "evidence", value: evidence)) }
        if !result.missing.isEmpty {
            details.append(Detail(key: "missing", value: result.missing.joined(separator: ", ")))
        }
        return details
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }
}

/// Where the user is in Activity (S-150): the filters, the selected attempt and the events whose
/// technical evidence is open. Resetting the filters leaves the selection and open evidence alone,
/// so the attempt being read is still selected when it shows again. Since S-151 also the replay
/// open over it, which leaves all of that alone and returns to the event it was opened from.
public struct ActivityPlace: Equatable, Sendable {
    public var filter: DecisionLogFilter
    /// The selected attempt, by execution.
    public var selection: String?
    /// The events whose evidence is open, by id.
    public var expanded: Set<String>
    /// The replay shown instead of the events, or nil (S-151).
    public var replay: ActivityReplay?
    /// The event to bring into view: the one a replay was opened from, once it closes (S-151).
    public var focus: String?
    /// The items whose timeline the person opened, by group id, overriding the default (S-179).
    public var opened: Set<String> = []
    /// The items whose timeline the person closed, by group id, overriding the default (S-179).
    public var closed: Set<String> = []
    /// The link last followed out of Activity (S-196), by its anchor: coming back scrolls it into
    /// view and puts keyboard focus on it, its timeline open.
    public var followed: String?

    public init(
        filter: DecisionLogFilter = .none, selection: String? = nil, expanded: Set<String> = [],
        replay: ActivityReplay? = nil
    ) {
        self.filter = filter
        self.selection = selection
        self.expanded = expanded
        self.replay = replay
    }

    /// Opens a replay of `event`'s run, or does nothing for an event that made no account choice.
    /// The filters, selection and open evidence stay as they are underneath.
    @discardableResult
    public mutating func openReplay(_ event: ActivityModel.Event) -> ActivityReplay? {
        guard let replay = ActivityReplay(opening: event) else { return nil }
        self.replay = replay
        focus = nil
        return replay
    }

    /// Closes the replay and returns to the event it was opened from, its evidence open.
    public mutating func closeReplay() {
        guard let origin = replay?.origin else { return }
        replay = nil
        expanded.insert(origin)
        focus = origin
    }

    /// Clears every filter; the selection and open evidence stay.
    public mutating func reset() {
        filter = .none
    }

    /// Selects the attempt `execution` and opens the evidence of its end, which holds every field
    /// the store kept for it, or, when it is already selected, deselects it and closes that.
    public mutating func select(_ execution: String, in model: ActivityModel) {
        let ids = Set(model.events(of: execution).filter { $0.kind == .attempt }.map(\.id))
        if selection == execution {
            selection = nil
            expanded.subtract(ids)
        } else {
            selection = execution
            expanded.formUnion(ids)
        }
    }

    /// Opens or closes one event's evidence.
    public mutating func toggle(_ event: String) {
        if expanded.remove(event) == nil { expanded.insert(event) }
    }

    // MARK: Timelines (S-179)

    /// Whether `group` shows its timeline. The person's own choice wins. Otherwise it is open when
    /// a filter narrows Activity to what was asked for, when it is the only item shown, or when it
    /// holds the selected attempt or the event a replay returned to; unfiltered, every item reads
    /// as one line, its attempts summed up, so the whole log stays short.
    public func isOpen(_ group: ActivityModel.ItemGroup, in model: ActivityModel) -> Bool {
        if closed.contains(group.id) { return false }
        if opened.contains(group.id) { return true }
        if !model.filter.isEmpty || model.projects.flatMap(\.items).count == 1 { return true }
        if let selection, group.attempts.contains(where: { $0.execution == selection }) { return true }
        if let focus, group.events.contains(where: { $0.id == focus }) { return true }
        if let followed, Self.holds(group, anchor: followed) { return true }
        return false
    }

    // MARK: Following a link (S-196)

    /// The anchor of an event's link: the id its row is scrolled to.
    public static func anchor(event: String) -> String { "activity.\(event)" }

    /// The anchor of an attempt header's View result.
    public static func anchor(attempt execution: String) -> String { "activity.header.\(execution)" }

    /// Whether `anchor` names one of `group`'s events or attempts.
    static func holds(_ group: ActivityModel.ItemGroup, anchor: String) -> Bool {
        group.events.contains { Self.anchor(event: $0.id) == anchor }
            || group.attempts.contains { Self.anchor(attempt: $0.execution) == anchor }
    }

    /// Records the link at `anchor` as followed, so returning finds it in view and focused.
    public mutating func follow(link anchor: String) {
        followed = anchor
    }

    /// Opens `group`'s timeline, or closes it when open. The selection and open evidence stay.
    public mutating func toggle(item group: ActivityModel.ItemGroup, in model: ActivityModel) {
        if isOpen(group, in: model) {
            opened.remove(group.id)
            closed.insert(group.id)
        } else {
            closed.remove(group.id)
            opened.insert(group.id)
        }
    }

    /// Selects `execution` from an item's summary: its timeline opens on that attempt.
    public mutating func follow(_ execution: String, in model: ActivityModel) {
        if let group = model.projects.lazy.flatMap(\.items).first(where: {
            $0.attempts.contains { $0.execution == execution }
        }) {
            closed.remove(group.id)
            opened.insert(group.id)
        }
        if selection != execution { select(execution, in: model) }
    }

    /// The place as it is kept while the person is elsewhere (S-179): a replay is closed onto the
    /// event it was opened from, since its answer would arrive for a view no longer shown.
    public var kept: ActivityPlace {
        var place = self
        place.closeReplay()
        return place
    }
}

/// Where each host's Activity was left (S-179), so following an event's result to Projects and
/// coming back, by the sidebar or the keyboard, finds the same filters, open timelines, selected
/// attempt and open evidence. A link into Activity (a run, an item's history, a Metrics figure)
/// starts from its own filters unless it is the link the kept place came from. Kept in memory for
/// the window's life, per host, so another host never inherits it.
@MainActor public final class ActivityMemory {
    /// The window's memory.
    public static let shared = ActivityMemory()

    private var places: [String: (link: String?, place: ActivityPlace)] = [:]

    public init() {}

    /// Keeps `place` for `host`, reached by `link`.
    public func keep(_ place: ActivityPlace, host: String?, link: String?) {
        places[host ?? ""] = (link, place.kept)
    }

    /// The place kept for `host` when Activity opens with `link`: kept when it opens with no link
    /// or the same one; nil for another link, which starts from its own filters.
    public func place(host: String?, link: String?) -> ActivityPlace? {
        guard let kept = places[host ?? ""], link == nil || link == kept.link else { return nil }
        return kept.place
    }

    /// Forgets every host's place.
    public func forget() {
        places.removeAll()
    }
}

extension String {
    /// Nil for an empty string.
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

/// Activity's words (S-150), in the `Workspace` table. Routing kinds and the run, item and account
/// filters keep the decision log's (`DecisionLogStrings`).
public enum ActivityStrings {
    /// Every key Activity adds, counted ones included.
    public static let keys = [
        "workspace.activity.title", "workspace.activity.count", "workspace.activity.count.filtered",
        "workspace.activity.filter.project", "workspace.activity.reset", "workspace.activity.project.none",
        "workspace.activity.kind.attempt", "workspace.activity.kind.answer", "workspace.activity.exit",
        "workspace.activity.open.session", "workspace.activity.open.answer", "workspace.activity.attempt.select",
        "workspace.activity.details.show", "workspace.activity.details.hide", "workspace.activity.spoken",
        "workspace.activity.unavailable.history", "workspace.activity.unavailable.unreadable",
        "workspace.activity.unavailable.notRecorded", "workspace.activity.unavailable.noEvidence",
        "workspace.activity.empty", "workspace.activity.empty.detail", "workspace.activity.noMatch",
        "workspace.activity.noMatch.detail",
    ] + detailKeys.map { "workspace.activity.detail.\($0)" }

    /// The keys whose text is a plural selector, the same in every table.
    public static let counted = ["workspace.activity.count"]

    /// Every technical field an event can show.
    public static let detailKeys = [
        "run", "kind", "account", "execution", "stage", "started", "ended", "exit", "reported", "step", "reason",
        "branch", "pullRequest", "evidence", "missing", "decision", "confirmed", "choice",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    /// "No events", "1 event", "12 events".
    public static func count(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.activity.count", bundle: bundle), locale: locale, count)
    }

    /// "3 of 12 events shown", when a filter is set.
    public static func filteredCount(
        _ shown: Int, of total: Int, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        String(format: text("workspace.activity.count.filtered", bundle: bundle), locale: locale, shown, total)
    }

    /// The repository as recorded, or "No project".
    public static func project(_ project: String, bundle: Bundle? = nil) -> String {
        project.isEmpty ? text("workspace.activity.project.none", bundle: bundle) : project
    }

    /// What an event records: a routing kind ("Dispatched", "Handed off", "Outcome"), "Attempt 2
    /// ended", or "Answered D-70".
    public static func kind(_ event: ActivityModel.Event, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        switch event.kind {
        case .routing(let kind):
            DecisionLogStrings.string(DecisionEntryModel.kindKey(kind), bundle: bundle)
        case .attempt:
            String(format: text("workspace.activity.kind.attempt", bundle: bundle), locale: locale, event.attempt ?? 0)
        case .answer:
            String(format: text("workspace.activity.kind.answer", bundle: bundle), event.decision ?? "")
        }
    }

    /// "Session exit: completed", the exit as recorded.
    public static func exit(_ exit: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.activity.exit", bundle: bundle), exit)
    }

    /// Why an event's evidence cannot be opened.
    public static func unavailable(_ reason: ActivityModel.Unavailable, bundle: Bundle? = nil) -> String {
        switch reason {
        case .history: text("workspace.activity.unavailable.history", bundle: bundle)
        case .unreadable(let why): String(format: text("workspace.activity.unavailable.unreadable", bundle: bundle), why)
        case .notRecorded: text("workspace.activity.unavailable.notRecorded", bundle: bundle)
        case .noEvidence: text("workspace.activity.unavailable.noEvidence", bundle: bundle)
        }
    }

    /// A link's words: View result, View session, Open in Decisions.
    public static func link(_ link: ActivityModel.Link, bundle: Bundle? = nil) -> String {
        switch link {
        case .result: text("workspace.result.view", bundle: bundle)
        case .session: text("workspace.activity.open.session", bundle: bundle)
        case .answer: text("workspace.activity.open.answer", bundle: bundle)
        }
    }

    static func symbol(_ link: ActivityModel.Link) -> String {
        switch link {
        case .result: "doc.text.magnifyingglass"
        case .session: "waveform.path.ecg"
        case .answer: "checkmark.bubble"
        }
    }

    /// A technical field's label: "Run", "Execution", "Not recorded".
    public static func detail(_ key: String, bundle: Bundle? = nil) -> String {
        text("workspace.activity.detail.\(key)", bundle: bundle)
    }

    /// An event as spoken: "2026-12-17 07:00:00Z, Dispatched, Codex: eligible again".
    public static func spoken(_ event: ActivityModel.Event, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        var what = kind(event, bundle: bundle, locale: locale)
        if let account = event.account { what += ", " + account.displayName }
        let said = event.state.map { WorkspaceStrings.resultState($0, bundle: bundle) + ", " + exit(event.text, bundle: bundle) }
            ?? event.text
        return String(format: text("workspace.activity.spoken", bundle: bundle), ResultTime.text(event.at), what, said)
    }

    /// The empty state's key: nothing recorded, or nothing the filters keep.
    static func emptyKey(_ state: DecisionLogEmptyState) -> String {
        switch state {
        case .noDecisions: "workspace.activity.empty"
        case .noMatch: "workspace.activity.noMatch"
        }
    }
}

/// An item's timeline words (S-179), in the FOLLOWUP lane's `PolishFollowup` table.
public enum ActivityTimelineStrings {
    public static let keys = [
        "followup.activity.open", "followup.activity.close", "followup.activity.final",
        "followup.activity.final.summary", "followup.activity.going", "followup.activity.handoff",
        "followup.activity.continued", "followup.activity.detail.recorded",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        PolishFollowupStrings.text(key, bundle: bundle)
    }

    /// The item's name as Results gives it (S-178): its number and title while the queue lists it,
    /// else its queue key.
    public static func name(_ group: ActivityModel.ItemGroup) -> String {
        group.title.map { "\(group.number) \($0)" } ?? group.item
    }

    /// "Final result: Landed", or "No final result yet" while the item goes on.
    public static func final(_ group: ActivityModel.ItemGroup, bundle: Bundle? = nil) -> String {
        guard let final = group.final else { return text("followup.activity.going", bundle: bundle) }
        // An outcome step names the state its attempt came to; one the store holds no attempt for
        // keeps its words as logged.
        let state = final.state ?? group.attempts.first { $0.execution == final.execution }?.state
        // The logged step without its reason, which the timeline gives in full: "built → held".
        let step = final.text.range(of: " (").map { String(final.text[..<$0.lowerBound]) } ?? final.text
        let outcome = state.map { WorkspaceStrings.resultState($0, bundle: bundle) } ?? step
        return String(format: text("followup.activity.final.summary", bundle: bundle), outcome)
    }

    /// "Continued in attempt 2", beside an attempt that was handed off.
    public static func continued(_ attempt: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("followup.activity.continued", bundle: bundle), locale: locale, attempt)
    }

    /// Show timeline or Hide timeline.
    public static func disclosure(open: Bool, bundle: Bundle? = nil) -> String {
        text(open ? "followup.activity.close" : "followup.activity.open", bundle: bundle)
    }

    /// An item's spoken summary: its name and project, how many attempts and events, and its final
    /// result or that it has none yet.
    public static func spoken(_ group: ActivityModel.ItemGroup, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        [
            name(group), ActivityStrings.project(group.project, bundle: bundle),
            WorkspaceStrings.attempts(group.attempts.count, bundle: bundle, locale: locale),
            ActivityStrings.count(group.events.count, bundle: bundle, locale: locale), final(group, bundle: bundle),
        ].joined(separator: ", ")
    }

    /// When an event happened in the reader's locale and zone, as Results shows an attempt's end.
    public static func time(_ event: ActivityModel.Event, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        ResultTime.local(event.at, locale: locale, timeZone: timeZone)
    }
}

// MARK: - Replay (S-151)

/// How Activity asks for a replay (S-151): the background service judges a run's logged decisions
/// again with the developer command's engine (`croisquessein-dev replay`). It reads only.
public protocol ReplayActions: Sendable {
    func replay(run: String, settings: ReplaySettings) async throws -> ReplayReport
}

extension ServiceClient: ReplayActions {}

/// A replay opened from one Activity event (S-151; docs/WORKSPACE.md, Metrics → Replay): the run's
/// decisions judged first with the settings each recorded, then with one account's reserve changed.
/// Nothing is applied: the change lives here, and Back returns to the event.
public struct ActivityReplay: Equatable, Sendable {
    /// One alternative: `account`'s reserve at `reserve` percent, every other setting as recorded.
    public struct Change: Equatable, Sendable {
        public var account: Provider
        public var reserve: Int

        public init(account: Provider, reserve: Int) {
            self.account = account
            self.reserve = reserve
        }

        /// The settings sent; an out-of-range reserve is refused here, before anything is asked.
        public func settings() throws -> ReplaySettings {
            try ReplaySettings.reserve(reserve, for: account)
        }
    }

    public enum Phase: Equatable, Sendable {
        /// Waiting for the answer to this change, or to the recorded settings when nil.
        case loading(Change?)
        /// The answer to the change compared, or to the recorded settings when nil.
        case shown(ReplayReport, Change?)
        /// Why the comparison could not run; nothing is shown in its place.
        case failed(String, Change?)
    }

    /// How far one press of the reserve's step moves it.
    public static let step = 5

    /// The event it was opened from, which Back returns to.
    public let origin: String
    public let run: String
    public let item: String
    public let at: Date
    /// The account whose reserve is changed.
    public private(set) var account: Provider
    /// The reserve to compare, or nil until the run's recorded settings are read.
    public private(set) var reserve: Int?
    /// Each account's reserve as the origin decision recorded it, from the first answer.
    public private(set) var recordedReserve: [Provider: Int] = [:]
    public private(set) var phase: Phase

    /// A replay of `event`'s run, opened from a dispatch or wait it logged; nil for any other event,
    /// which chose no account.
    public init?(opening event: ActivityModel.Event) {
        guard case .routing(let kind) = event.kind, kind == .dispatch || kind == .wait, let run = event.run else {
            return nil
        }
        origin = event.id
        self.run = run
        item = event.item
        at = event.at
        account = event.account ?? Provider.allCases[0]
        phase = .loading(nil)
    }

    /// The change the controls hold, or nil before the recorded reserve is known.
    public var change: Change? { reserve.map { Change(account: account, reserve: $0) } }

    /// The change last asked for or shown; nil for the recorded settings.
    public var compared: Change? {
        switch phase {
        case .loading(let change), .shown(_, let change), .failed(_, let change): change
        }
    }

    public var isLoading: Bool {
        if case .loading = phase { return true }
        return false
    }

    /// The answer shown, if any.
    public var report: ReplayReport? {
        if case .shown(let report, _) = phase { return report }
        return nil
    }

    /// Whether the controls hold the recorded reserve, so comparing would reproduce the record.
    public var holdsRecorded: Bool { reserve != nil && reserve == recordedReserve[account] }

    /// Changes the account: its reserve starts from what the origin decision recorded.
    public mutating func choose(_ account: Provider) {
        self.account = account
        reserve = recordedReserve[account] ?? reserve
    }

    /// Moves the reserve by `steps` steps, within 0 to 100.
    public mutating func adjust(by steps: Int) {
        guard let reserve else { return }
        self.reserve = min(100, max(0, reserve + steps * Self.step))
    }

    /// Asks for `change`, or the recorded settings when nil; answers to anything earlier are ignored.
    public mutating func request(_ change: Change?) {
        phase = .loading(change)
    }

    /// The answer to `change`. The first answer gives the recorded reserves, and the account the
    /// origin decision refused for its reserve, if any, is chosen.
    public mutating func receive(_ report: ReplayReport, for change: Change?) {
        guard phase == .loading(change) else { return }
        phase = .shown(report, change)
        guard recordedReserve.isEmpty else { return }
        let origin = report.decisions.first { $0.recorded.item == item && $0.recorded.at == at }
            ?? report.decisions.first { $0.recorded.inputs?.settings != nil }
        guard let inputs = origin?.recorded.inputs, let settings = inputs.settings else { return }
        for provider in Provider.allCases {
            recordedReserve[provider] = settings.accountRules[provider].reservePercent
        }
        if let refused = inputs.accounts.first(where: { $0.refusals.contains(where: Self.isReserve) }) {
            account = refused.provider
        }
        reserve = recordedReserve[account]
    }

    /// Why the comparison for `change` could not run.
    public mutating func fail(_ reason: String, for change: Change?) {
        guard phase == .loading(change) else { return }
        phase = .failed(reason, change)
    }

    private static func isReserve(_ refusal: WorkRefusal) -> Bool {
        if case .reserve = refusal { return true }
        return false
    }
}

/// A replay's answer as Activity draws it (S-151): each decision of the run, its recorded choice
/// and reason exactly as logged, and beside it the alternative choice and its reason when the
/// change moves it, or why the decision cannot be judged again. Nothing is filled in for a
/// decision whose inputs were not recorded.
public struct ReplayModel: Equatable, Sendable {
    /// One account choice: where the item went, or that it waited, and why.
    public struct Choice: Equatable, Sendable {
        public let kind: Decision.Kind
        public let account: Provider?
        public let reason: String
    }

    public struct Row: Identifiable, Equatable, Sendable {
        /// The decision's place in the run.
        public let id: Int
        public let at: Date
        public let item: String
        public let status: ReplayEntry.Status
        public let recorded: Choice
        /// The choice with the change, only when it differs.
        public let alternative: Choice?
        /// Why the decision cannot be judged again, as the engine gave it.
        public let detail: String?
        /// Whether this is the decision the replay was opened from.
        public let isOrigin: Bool
    }

    public let rows: [Row]
    public let changed: Int
    public let unchanged: Int
    public let notReplayable: Int
    /// The engine's note on what a replay judges; the same as the developer command prints.
    public let header: String

    public init(report: ReplayReport, origin: (item: String, at: Date)? = nil) {
        rows = report.decisions.enumerated().map { index, entry in
            let recorded = entry.recorded
            return Row(
                id: index, at: recorded.at, item: recorded.item, status: entry.status,
                recorded: Choice(kind: recorded.kind, account: recorded.account, reason: recorded.reason),
                alternative: entry.status == .changed
                    ? entry.replayed.map { Choice(kind: $0.kind, account: $0.account, reason: $0.reason) } : nil,
                detail: entry.status == .notReplayable ? entry.detail : nil,
                isOrigin: origin.map { recorded.item == $0.item && recorded.at == $0.at } ?? false)
        }
        changed = rows.filter { $0.status == .changed }.count
        unchanged = rows.filter { $0.status == .unchanged }.count
        notReplayable = rows.filter { $0.status == .notReplayable }.count
        header = report.header
    }

    public init(_ replay: ActivityReplay) {
        self.init(report: replay.report ?? ReplayReport(header: "", decisions: []), origin: (replay.item, replay.at))
    }
}

/// The replay's words (S-151), in the `Workspace` table.
public enum ReplayStrings {
    public static let keys = [
        "workspace.replay.open", "workspace.replay.title", "workspace.replay.note", "workspace.replay.back",
        "workspace.replay.account", "workspace.replay.reserve", "workspace.replay.reserve.value",
        "workspace.replay.reserve.less", "workspace.replay.reserve.more", "workspace.replay.compare",
        "workspace.replay.recordedSettings", "workspace.replay.changedSettings", "workspace.replay.recorded",
        "workspace.replay.alternative", "workspace.replay.status.unchanged", "workspace.replay.status.changed",
        "workspace.replay.status.notReplayable", "workspace.replay.loading", "workspace.replay.failed",
        "workspace.replay.empty", "workspace.replay.origin", "workspace.replay.count.decisions",
        "workspace.replay.count.changed", "workspace.replay.count.notReplayable",
    ]

    /// The keys whose text is a plural selector.
    public static let counted = [
        "workspace.replay.count.decisions", "workspace.replay.count.changed", "workspace.replay.count.notReplayable",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    /// "70%", as each locale writes a percentage.
    public static func reserve(_ percent: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.replay.reserve.value", bundle: bundle), locale: locale, percent)
    }

    /// The settings a replay compares: "Recorded settings", or "Claude Code reserve at 80%".
    public static func settings(_ change: ActivityReplay.Change?, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let change else { return text("workspace.replay.recordedSettings", bundle: bundle) }
        return String(
            format: text("workspace.replay.changedSettings", bundle: bundle), locale: locale, change.account.displayName,
            reserve(change.reserve, bundle: bundle, locale: locale))
    }

    /// "Same choice", "Different choice", "Not replayable".
    public static func status(_ status: ReplayEntry.Status, bundle: Bundle? = nil) -> String {
        switch status {
        case .unchanged: text("workspace.replay.status.unchanged", bundle: bundle)
        case .changed: text("workspace.replay.status.changed", bundle: bundle)
        case .notReplayable: text("workspace.replay.status.notReplayable", bundle: bundle)
        }
    }

    static func symbol(_ status: ReplayEntry.Status) -> String {
        switch status {
        case .unchanged: "equal.circle"
        case .changed: "arrow.triangle.swap"
        case .notReplayable: "questionmark.circle"
        }
    }

    /// "Replay could not run: <why>".
    public static func failed(_ reason: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.replay.failed", bundle: bundle), reason)
    }

    /// "No decisions", "1 decision", "4 decisions".
    public static func decisions(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.replay.count.decisions", bundle: bundle), locale: locale, count)
    }

    /// "No choice changes", "1 choice changes", "2 choices change".
    public static func changed(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.replay.count.changed", bundle: bundle), locale: locale, count)
    }

    /// "All replayable", "1 not replayable", "2 not replayable".
    public static func notReplayable(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.replay.count.notReplayable", bundle: bundle), locale: locale, count)
    }
}
