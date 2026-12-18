import CroisquesseinKit
import Foundation

/// The Inbox (S-142): every request once, ranked by the work it blocks and then by age, each with
/// its reason, its evidence where the host has it, the actions it offers and the surface it opens.
public struct InboxViewModel: Sendable {
    public let entries: [InboxItem]
    private let mostBlocked: Int
    private let results: ResultHistory?
    private let queue: QueueState
    private let improvements: ImprovementState?

    public init(
        inbox: InboxState, results: ResultHistory? = nil, queue: QueueState = QueueState(),
        improvements: ImprovementState? = nil
    ) {
        entries = inbox.entries
        mostBlocked = entries.map(\.blockedItems).max() ?? 0
        self.results = results
        self.queue = queue
        self.improvements = improvements
    }

    public init(snapshot: CroisquesseinSnapshot) {
        self.init(inbox: snapshot.inbox, results: snapshot.results, queue: snapshot.queue,
                  improvements: snapshot.improvements)
    }

    /// A built or merge-bound result's review (S-146), or nil for any other request.
    public func review(_ entry: InboxItem) -> ResultReviewModel? {
        guard entry.kind == .built || entry.kind == .awaitingMerge else { return nil }
        return ResultReviewModel(entry: entry)
    }

    /// The tiers a retier can move `entry`'s item to (S-146): every allowed tier but the one it has.
    public func retierChoices(_ entry: InboxItem) -> [Int] {
        let row = queue.items.first { $0.id == entry.subject && $0.repository == entry.repository }
        return QueueItem.Tier.allowed.filter { tier in row.map { $0.tier != .tier(tier) } ?? true }
    }

    /// The improvements filed from the Inbox (S-146), the most recently filed first, at most
    /// `filedLimit`, each with the queue row it opens in Projects.
    public var filed: [FiledWork] {
        (improvements?.checks ?? [])
            .sorted { $0.acceptedAt != $1.acceptedAt ? $0.acceptedAt > $1.acceptedAt : $0.rowID < $1.rowID }
            .prefix(Self.filedLimit)
            .map { check in
                let row = queue.items.first { row in
                    (row.id == check.rowID || row.displayID == check.rowID)
                        && (check.repository == nil || row.repository == check.repository)
                }
                return FiledWork(row: check.rowID, item: row?.id ?? check.rowID,
                                 project: row?.repository ?? check.repository, title: row?.title,
                                 filedAt: check.acceptedAt)
            }
    }

    /// How many filed improvements the Inbox lists.
    public static let filedLimit = 3

    /// The question `entry` asks (S-143), or nil for a request that is not a human decision. The
    /// Inbox row and the Decisions page draw the same one.
    public func question(_ entry: InboxItem) -> QuestionModel? {
        guard entry.kind == .deferredDecision else { return nil }
        return QuestionModel(entry: entry, decision: queue.owedDecision(for: entry.id))
    }

    /// The distinct requests owed: the header, the sidebar badge and the menu agree on it.
    public var count: Int { entries.count }

    public func needsAttention(_ entry: InboxItem) -> Bool {
        mostBlocked > 0 && entry.blockedItems == mostBlocked
    }

    /// Where `entry` is handled, with its attempt. A source that names no execution leaves it to
    /// the stored history: the newest attempt at the item that ended by the time of the request.
    public func target(_ entry: InboxItem) -> InboxTarget {
        let target = entry.target
        guard target.attempt == nil, entry.id == "item:\(entry.subject)", let results else { return target }
        let attempts = results.results(item: entry.subject, repository: entry.repository)
        let attempt = attempts.first { result in entry.at.map { result.endedAt <= $0 } ?? true }
        return InboxTarget(surface: target.surface, request: target.request, project: target.project,
                           subject: target.subject, attempt: attempt?.execution)
    }

    /// The inline actions `entry` offers, in the order drawn. Anything else is absent.
    public func actions(_ entry: InboxItem) -> [InboxActionChoice] {
        InboxActionChoice.allCases.filter { entry.offers($0.probe) }
    }

    /// Whether `entry` can carry a change summary. A failed check and an improvement candidate
    /// have no worktree, so they show their output alone.
    public func showsChanges(_ entry: InboxItem) -> Bool {
        entry.kind != .failedCanary && entry.kind != .improvementCandidate
    }
}

/// A built or merge-bound result as the Inbox reviews it (S-146): its branch and evidence, the built
/// items that keep it from landing, and only the dispositions its project's policy allows. With no
/// policy the result stays with the repository owner and nothing is offered.
public struct ResultReviewModel: Sendable {
    public let entry: InboxItem

    public var branch: String? { entry.branch }
    /// The built items, not yet landed, it waits on.
    public var dependencies: [String] { entry.builtDependencies }
    /// The dispositions its project allows, in the source's order. Empty for a merge-bound result.
    public var allowed: [QueueItem.Disposition] { entry.kind == .built ? entry.acceptance : [] }
    /// Whether no disposition is the Mac's to take: the repository owner reviews the result.
    public var keptWithOwner: Bool { entry.kind == .built && allowed.isEmpty }
    /// Whether the policy allows acceptance but a built dependency holds it back.
    public var acceptanceBlocked: Bool { allowed.contains(.accept) && !dependencies.isEmpty }
    /// The pull request a merge-bound result waits on; the forge, not a tap, confirms it.
    public var pullRequest: Int? { entry.kind == .awaitingMerge ? entry.pullRequest : nil }
    public var waitsForMerge: Bool { entry.kind == .awaitingMerge }
}

/// An improvement filed from the Inbox (S-146): the row its filing command named, which opens in
/// Projects.
public struct FiledWork: Identifiable, Equatable, Sendable {
    /// The row id the filing command returned.
    public let row: String
    /// The queue key it opens, the row id where the queue does not list it.
    public let item: String
    public let project: String?
    /// The row's title while the queue lists it.
    public let title: String?
    public let filedAt: Date
    public var id: String { "\(project ?? "")|\(row)" }
}

/// One owed question (S-143), as both the Inbox and Decisions show it: the request, and the
/// decision record its source lists, with the question's context, the recommended option and its
/// rationale, the alternatives in the source's order and the items it blocks. A question whose
/// source sends no options is answered in free text, as before S-143.
public struct QuestionModel: Identifiable, Sendable {
    public let entry: InboxItem
    /// The source's record, or nil once the source no longer lists the decision.
    public let decision: OwedDecision?

    public var id: String { entry.id }
    /// The project that asks it.
    public var project: String { entry.repository ?? decision?.repository ?? "" }
    public var context: String? { decision?.context }
    /// Every option, in the source's order.
    public var options: [OwedDecision.Option] { decision?.options ?? [] }
    public var recommendation: OwedDecision.Option? { decision?.recommendation }
    public var rationale: String? { decision?.rationale }
    /// The options other than the recommendation, in the source's order.
    public var alternatives: [OwedDecision.Option] { decision?.alternatives ?? [] }
    public var warning: OwedDecision.QuestionWarning? { decision?.questionWarning }
    /// Whether only a written ruling answers it: the source offers no options.
    public var isFreeText: Bool { options.isEmpty }

    /// The items waiting on the ruling, each once, in the source's order.
    public var blockedItems: [String] {
        var seen: Set<String> = []
        return (decision?.citedBy ?? []).filter { seen.insert($0).inserted }
    }

    /// How many items the ruling blocks: the listed ones, or the Inbox's count without a record.
    public var blockedCount: Int { decision == nil ? entry.blockedItems : blockedItems.count }

    /// Whether `ruling` can be sent: anything but blank.
    public static func accepts(_ ruling: String) -> Bool {
        !ruling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The options in the order they are offered as answers (S-144): the recommendation first, then
    /// the alternatives in the source's order.
    public var choices: [OwedDecision.Option] {
        (recommendation.map { [$0] } ?? []) + alternatives
    }

    /// The ruling that choosing `option` sends (S-144): its title, which the decision tool records
    /// and the store matches back to the option once the source confirms it.
    public static func ruling(choosing option: OwedDecision.Option) -> String { option.title }
}

/// The Decisions page (S-143): the human questions the Inbox holds, and nothing else, grouped by
/// the project that asks them. Automatic routing choices stay in Activity. Since S-144 it also
/// lists the answers their sources confirmed, which stay after the request has gone.
public struct DecisionsViewModel: Sendable {
    /// Every open question, in the Inbox's rank.
    public let questions: [QuestionModel]
    /// Every confirmed answer, the most recently confirmed first (S-144).
    public let answered: [AnsweredQuestion]

    public init(snapshot: CroisquesseinSnapshot) {
        let inbox = InboxViewModel(snapshot: snapshot)
        questions = inbox.entries.compactMap(inbox.question)
        answered = snapshot.inbox.answered
    }

    /// Each project with confirmed answers, by name, the most recently confirmed first (S-144).
    public var answeredProjects: [(project: String, answers: [AnsweredQuestion])] {
        Dictionary(grouping: answered, by: \.project)
            .map { (project: $0.key, answers: $0.value) }
            .sorted { $0.project < $1.project }
    }

    /// The confirmed answer `id` names, if there is one (S-144).
    public func answer(_ id: String?) -> AnsweredQuestion? {
        answered.first { $0.id == id }
    }

    /// Whether Decisions opens on its answered list (S-144): when `item` names a confirmed answer.
    public func showsAnswered(item: String?) -> Bool { answer(item) != nil }

    /// The open questions, counted once each.
    public var count: Int { questions.count }

    /// Each project with questions, by name, and its questions in the Inbox's rank.
    public var projects: [(project: String, questions: [QuestionModel])] {
        Dictionary(grouping: questions, by: \.project)
            .map { (project: $0.key, questions: $0.value) }
            .sorted { $0.project < $1.project }
    }

    /// The question `id` names, if it is open.
    public func question(_ id: String?) -> QuestionModel? {
        questions.first { $0.id == id }
    }

    /// The question Decisions shows: the one chosen, else the one last opened from the Inbox or
    /// here, else none. It never falls back to the top of the list.
    public func selected(item: String?, request: String?) -> QuestionModel? {
        question(item) ?? question(request)
    }
}

/// An action a row can draw (S-142), without the text a person types into it.
public enum InboxActionChoice: String, CaseIterable, Sendable {
    case answer, accept, dropCandidate, requeue, retier, drop
    /// A built result's dispositions (S-146), where its project's policy allows them.
    case acceptResult, returnResult

    /// A sample of the action, to ask a request whether it offers it.
    var probe: InboxAction {
        switch self {
        case .answer: .answer("")
        case .accept: .acceptCandidate
        case .dropCandidate: .dropCandidate("")
        case .requeue: .requeue
        case .retier: .retier(1)
        case .drop: .drop
        case .acceptResult: .acceptResult
        case .returnResult: .returnResult("")
        }
    }
}

extension InboxTarget.Surface {
    /// The words on a row's button that opens the surface; nil for a request handled in the Inbox.
    func openLabel(bundle: Bundle? = nil) -> String? {
        isInbox ? nil : WorkspaceStrings.text("workspace.inbox.open.\(rawValue)", bundle: bundle)
    }

    var symbol: String {
        switch self {
        case .question: "questionmark.bubble"
        case .runReview: "list.clipboard"
        case .result: "checkmark.seal"
        case .stoppedAttempt: "stop.circle"
        case .handoffHistory: "clock.arrow.circlepath"
        case .item: "arrow.right.circle"
        case .toolHealth: "wrench.and.screwdriver"
        case .improvements: "lightbulb"
        case .landing: "arrow.triangle.merge"
        }
    }
}

extension InboxItem.Kind {
    var symbol: String {
        switch self {
        case .deferredDecision: "questionmark.bubble"
        case .gateDigest: "list.clipboard"
        case .built: StatusRole.built.symbol
        case .runawayStop: "stop.circle.fill"
        case .handoffLimit: "arrow.left.arrow.right"
        case .tierFailure: "exclamationmark.octagon"
        case .failedCanary: "exclamationmark.shield"
        case .improvementCandidate: "lightbulb"
        case .awaitingMerge: "arrow.triangle.branch"
        }
    }

    var role: PaletteRole {
        switch self {
        case .deferredDecision, .handoffLimit, .awaitingMerge: StatusRole.waiting.role
        case .gateDigest, .improvementCandidate: StatusRole.running.role
        case .built: StatusRole.built.role
        case .runawayStop, .tierFailure, .failedCanary: StatusRole.failed.role
        }
    }

    func word(bundle: Bundle? = nil) -> String {
        InboxStrings.string("inbox.kind.\(rawValue)", bundle: bundle)
    }
}

public enum InboxStrings {
    public static let table = "Inbox"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    public static func count(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("inbox.count", bundle: bundle), locale: locale, count)
    }

    static func sightings(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("inbox.candidate.sightings", bundle: bundle), locale: locale, count)
    }

    static func blocked(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("inbox.blocked", bundle: bundle), locale: locale, count)
    }

    /// "Nothing owed", "1 request", "5 requests" (S-142): the header and the badge's spoken value.
    public static func requests(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: WorkspaceStrings.text("workspace.inbox.requests", bundle: bundle), locale: locale, count)
    }

    /// The empty Inbox's explanation that nothing is owed (S-142).
    public static func empty(bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text("workspace.inbox.empty", bundle: bundle)
    }
}

/// The words of Decisions and of a question's panel (S-143), in the Workspace table.
public enum QuestionStrings {
    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    /// "No open questions", "1 open question", "3 open questions": Decisions' own count.
    public static func open(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.decisions.count", bundle: bundle), locale: locale, count)
    }

    /// "Blocks no work", "Blocks 1 item", "Blocks 3 items".
    public static func blocked(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.question.blocked", bundle: bundle), locale: locale, count)
    }

    /// "No options", "1 option", "3 options".
    public static func options(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.question.optionCount", bundle: bundle), locale: locale, count)
    }

    /// "Why: …", the rationale under the recommended option.
    public static func rationale(_ rationale: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.question.rationale", bundle: bundle), rationale)
    }

    /// "Recommended: Keep 30 days", then its rationale: the recommendation's spoken label.
    public static func recommendedSpoken(
        _ option: OwedDecision.Option, rationale: String?, bundle: Bundle? = nil
    ) -> String {
        let label = String(format: text("workspace.question.recommended.spoken", bundle: bundle), option.title)
        return [label, rationale.map { self.rationale($0, bundle: bundle) }].compactMap(\.self).joined(separator: ". ")
    }

    /// Why part of a question is missing, in words.
    public static func warning(_ warning: OwedDecision.QuestionWarning, bundle: Bundle? = nil) -> String {
        text("workspace.question.warning.\(warning.rawValue)", bundle: bundle)
    }

    /// "No answered questions", "1 answered question", "3 answered questions" (S-144).
    public static func answeredCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.decisions.answered.count", bundle: bundle), locale: locale, count)
    }

    /// "Resumes no work", "Resumes 1 item", "Resumes 3 items": what a confirmed ruling unblocks (S-144).
    public static func resumes(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.answered.resumes", bundle: bundle), locale: locale, count)
    }

    /// "Choose Keep 30 days": an option's button (S-144).
    public static func choose(_ option: OwedDecision.Option, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.answer.choose", bundle: bundle), option.title)
    }

    /// "Chose Keep 30 days", or "Chose Keep 30 days, as recommended" (S-144).
    public static func chose(_ option: OwedDecision.Option, recommended: Bool, bundle: Bundle? = nil) -> String {
        String(format: text(recommended ? "workspace.answered.choseRecommended" : "workspace.answered.chose",
                            bundle: bundle), option.title)
    }

    /// "Confirmed by example/alpha at 17 Dec, 09:40" (S-144).
    public static func confirmed(_ answer: AnsweredQuestion, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        let when = answer.confirmedAt.formatted(Date.FormatStyle(locale: locale).day().month().hour().minute())
        return String(format: text("workspace.answered.confirmed", bundle: bundle), answer.project, when)
    }

    /// "D-70 answered: Keep 30 days": an answer's spoken label in the list (S-144).
    public static func answeredSpoken(_ answer: AnsweredQuestion, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.answered.spoken", bundle: bundle), answer.decision, answer.ruling)
    }

    /// "Open alpha/S-141": a blocked item's spoken link.
    public static func openItem(_ item: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.question.openItem", bundle: bundle), item)
    }
}
