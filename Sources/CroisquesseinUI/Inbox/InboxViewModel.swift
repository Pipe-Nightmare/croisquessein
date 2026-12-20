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
    /// The moment the snapshot describes (S-181): ages are counted from it, never from the clock.
    public let now: Date?

    public init(
        inbox: InboxState, results: ResultHistory? = nil, queue: QueueState = QueueState(),
        improvements: ImprovementState? = nil, now: Date? = nil
    ) {
        entries = inbox.entries
        mostBlocked = entries.map(\.blockedItems).max() ?? 0
        self.results = results
        self.queue = queue
        self.improvements = improvements
        self.now = now
    }

    public init(snapshot: CroisquesseinSnapshot) {
        self.init(inbox: snapshot.inbox, results: snapshot.results, queue: snapshot.queue,
                  improvements: snapshot.improvements, now: snapshot.now)
    }

    // MARK: Recovery (S-181)

    /// Why a stopped request stopped and what recovering it starts from (S-181), or nil for a request
    /// that is not a stop. A stop is any request the queue can retry: a runaway stop, a hand-off limit
    /// or a tier failure. Its comparison is the one the stop saved; nothing is recomputed from the
    /// current limits.
    public func recovery(_ entry: InboxItem) -> StopRecovery? {
        guard StopRecovery.kinds.contains(entry.kind) else { return nil }
        let execution = target(entry).attempt
        let saved: StopRecovery.Saved = switch execution {
        case nil: .none
        case let execution?: results?.result(execution: execution).map(StopRecovery.Saved.result) ?? .missing(execution)
        }
        return StopRecovery(entry: entry, saved: saved)
    }

    /// Whether `entry`'s output or diff is long enough to start collapsed (S-181), so the requests
    /// that block the most work stay in view.
    public func collapsesEvidence(_ entry: InboxItem) -> Bool {
        [entry.lastOutput, showsChanges(entry) ? entry.snapshotDiff : nil].compactMap(\.self).contains(where: Self.isLong)
    }

    /// How many lines the output and diff a collapsed request hides hold together.
    public func evidenceLines(_ entry: InboxItem) -> Int {
        [entry.lastOutput, showsChanges(entry) ? entry.snapshotDiff : nil].compactMap(\.self)
            .map { $0.split(separator: "\n", omittingEmptySubsequences: false).count }
            .reduce(0, +)
    }

    /// The most lines a piece of evidence shows before its request starts collapsed.
    public static let evidenceLineLimit = 3
    /// The most characters it shows before then, for one very long line.
    public static let evidenceCharacterLimit = 240

    static func isLong(_ text: String) -> Bool {
        text.count > evidenceCharacterLimit
            || text.split(separator: "\n", omittingEmptySubsequences: false).count > evidenceLineLimit
    }

    /// How long ago `entry` was raised, from the snapshot's moment; nil without either.
    public func age(_ entry: InboxItem) -> TimeInterval? {
        guard let at = entry.at, let now else { return nil }
        return max(0, now.timeIntervalSince(at))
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

    /// The stored attempt a question came from (S-194), which a question that cannot be answered
    /// offers to review; nil when its source names none or the history no longer keeps it.
    public func questionAttempt(_ entry: InboxItem) -> ItemResult? {
        guard entry.kind == .deferredDecision, let attempt = entry.attempt else { return nil }
        return results?.result(execution: attempt)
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

/// A stopped request as the Inbox explains it (S-181): the rule or limit that stopped it and the
/// detail it recorded, the comparison a burn-rate stop saved, and what the stopped attempt left to
/// recover from. Retrying starts a new attempt; the stopped one stays in Results.
public struct StopRecovery: Equatable, Sendable {
    /// The kinds of request that are stops: each offers Requeue, Change tier and Drop.
    public static let kinds: Set<InboxItem.Kind> = [.runawayStop, .handoffLimit, .tierFailure]

    /// The stopped attempt's saved result: stored, named but no longer stored, or never named.
    public enum Saved: Equatable, Sendable {
        case result(ItemResult)
        case missing(String)
        case none
    }

    /// A burn-rate stop's saved comparison: the session's rate as a multiple of the account's normal
    /// working rate, and the multiple allowed when it stopped.
    public struct Comparison: Equatable, Sendable {
        public let multiple: Double
        public let limit: Double
    }

    /// The rule or limit, as the stop recorded it.
    public let rule: String
    /// What the stop recorded beside the rule, or nil.
    public let detail: String?
    /// The comparison a burn-rate stop saved, or nil.
    public let comparison: Comparison?
    /// Whether the stop is a burn-rate stop whose record holds no comparison: the normal rate it was
    /// judged against is unknown, and nothing is guessed in its place.
    public let comparisonMissing: Bool
    public let saved: Saved
    /// The branch the attempt left, from its result or the request.
    public let branch: String?
    /// Whether the request kept a snapshot diff of the worktree.
    public let keptDiff: Bool
    /// Whether the attempt kept its session evidence.
    public let keptEvidence: Bool

    public init(entry: InboxItem, saved: Saved) {
        let parts = entry.reason.components(separatedBy: " · ")
        let rule = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let detail = parts.dropFirst().joined(separator: " · ").trimmingCharacters(in: .whitespaces)
        self.rule = rule.isEmpty ? entry.reason : rule
        self.detail = detail.isEmpty ? nil : detail
        let burns = entry.kind == .runawayStop && rule == BurnRateRule.name
        comparison = burns ? Self.comparison(in: detail) : nil
        comparisonMissing = burns && comparison == nil
        self.saved = saved
        let result: ItemResult? = if case .result(let result) = saved { result } else { nil }
        branch = result?.branch ?? entry.branch
        keptDiff = entry.snapshotDiff?.isEmpty == false
        keptEvidence = result?.hasEvidence ?? false
    }

    /// The execution the stopped attempt names, stored or not.
    public var execution: String? {
        switch saved {
        case .result(let result): result.execution
        case .missing(let execution): execution
        case .none: nil
        }
    }

    /// The stored result a direct link opens, or nil.
    public var result: ItemResult? {
        if case .result(let result) = saved { return result }
        return nil
    }

    /// The multiple and the limit a burn-rate stop wrote into its detail (BurnRateRule's wording),
    /// read back as recorded; nil when the detail does not carry both.
    static func comparison(in detail: String) -> Comparison? {
        let pattern = /([0-9]+(?:\.[0-9]+)?) times the account's normal working rate [0-9.]+, more than the ([0-9]+(?:\.[0-9]+)?) times allowed/
        guard let match = detail.firstMatch(of: pattern),
              let multiple = Double(match.output.1), let limit = Double(match.output.2) else { return nil }
        return Comparison(multiple: multiple, limit: limit)
    }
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

    /// What the person can do next with the question while its answer is `status` (S-194). No
    /// options means a written ruling only when the source sent a readable record without any, and
    /// the question names a project to send it to.
    public func step(status: InboxActionStatus?) -> QuestionStep {
        if case .uncertain = status { return .unconfirmed }
        guard entry.offers(.answer("")) else { return .blocked(.noProject) }
        if !options.isEmpty { return .choose }
        guard decision != nil else { return .blocked(.noRecord) }
        if warning == .malformedOptions { return .blocked(.unreadableOptions) }
        return .write
    }
}

/// S-194: how each question is resolved, in `Resources/Recovery.xcstrings`.
extension RecoveryStrings {
    public static let questionKeys = [
        "recovery.question.gap.noProject", "recovery.question.gap.noRecord", "recovery.question.gap.unreadableOptions",
        "recovery.question.unconfirmed", "recovery.question.review", "recovery.question.review.spoken",
    ]

    /// Why nothing can answer `question` here: "D-04 names no project, …".
    public static func gap(_ gap: QuestionGap, question: String, bundle: Bundle? = nil) -> String {
        String(format: text("recovery.question.gap.\(gap.rawValue)", bundle: bundle), question)
    }

    /// What follows a ruling whose reply was lost: nothing is sent again until a read settles it.
    public static func unconfirmed(_ question: String, bundle: Bundle? = nil) -> String {
        String(format: text("recovery.question.unconfirmed", bundle: bundle), question)
    }

    /// What VoiceOver reads for Review the attempt: the item the attempt worked on and the question.
    public static func reviewSpoken(_ attempt: ItemResult, question: String, bundle: Bundle? = nil) -> String {
        String(format: text("recovery.question.review.spoken", bundle: bundle), attempt.item, question)
    }
}

/// What a person can do next with one open question (S-194). An option count alone cannot say
/// whether a reply is possible, so a question without options either takes a written ruling or
/// says what is missing.
public enum QuestionStep: Equatable, Sendable {
    /// Choose one of the source's options, or write a ruling instead.
    case choose
    /// The source sent its record without options: the ruling is written in words.
    case write
    /// A ruling went out and its reply was lost. Nothing is sent again; a later read of the
    /// decisions source confirms it once the source stops listing the question.
    case unconfirmed
    /// Nothing can send a ruling from here, for this reason.
    case blocked(QuestionGap)
}

/// Why a question cannot be answered from the Mac (S-194).
public enum QuestionGap: String, CaseIterable, Sendable {
    /// The request names no project, so no decision tool call can name one.
    case noProject
    /// The decisions source no longer lists the record, so the answer it takes is unknown.
    case noRecord
    /// The source sent options that could not be read; a written ruling would replace its format.
    case unreadableOptions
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
    /// here, else none. It never falls back to the top of the list. Since S-183 a chosen question
    /// that is no longer open shows as removed rather than giving way to another one.
    public func selected(item: String?, request: String?) -> QuestionModel? {
        if let item, answer(item) == nil { return question(item) }
        return question(request)
    }

    // MARK: Compact widths (S-183)

    /// The question list's width beside the detail.
    public static let listWidth: CGFloat = 300
    /// The gap between the list and the detail.
    public static let gutter: CGFloat = 16
    /// The narrowest the detail may be beside the list: below it a long recommendation reads in a
    /// column too thin for its sentences, so the detail takes the page alone.
    public static let readingWidth: CGFloat = 440

    /// What the open page draws in `width` points (S-183), following Projects (S-163).
    public enum Layout: Equatable, Sendable {
        /// The list and the detail side by side.
        case split(list: CGFloat, detail: CGFloat)
        /// The list alone.
        case list
        /// The shown question alone, with Back to the list.
        case detail
    }

    /// Side by side where the detail keeps its reading width; otherwise the shown question alone
    /// until Back returns to the list on it (`listedAt`). Choosing a question opens it again.
    public static func layout(width: CGFloat, shown: String?, listedAt: String??) -> Layout {
        if width >= listWidth + gutter + readingWidth {
            return .split(list: listWidth, detail: width - listWidth - gutter)
        }
        guard let shown, listedAt != .some(shown) else { return .list }
        return .detail
    }

    /// The question `item` names when its source no longer lists it (S-183): it is named, with its
    /// confirmed answer where there is one, and nothing can answer it. Nil for an open question, an
    /// answer, or no choice.
    public func removed(item: String?) -> RemovedQuestion? {
        guard let item, question(item) == nil, answer(item) == nil else { return nil }
        return RemovedQuestion(id: item, answer: answered.first { $0.entry.id == item })
    }

    /// The question the page has open: the shown one, else the removed one it names.
    public func shown(item: String?, request: String?) -> String? {
        selected(item: item, request: request)?.id ?? removed(item: item)?.id
    }

    /// The open questions in the order the list draws them: by project, then in the Inbox's rank.
    public var listed: [String] { projects.flatMap { $0.questions.map(\.id) } }

    /// The question beside `id` in the list, `by` rows on, or nil past either end.
    public func neighbour(of id: String?, by step: Int) -> String? {
        let ids = listed
        guard let id, let index = ids.firstIndex(of: id) else { return step > 0 ? ids.first : ids.last }
        let next = index + step
        return ids.indices.contains(next) ? ids[next] : nil
    }

    /// Whether nothing is waiting for a ruling (S-183): Decisions says so once, centred.
    public var isIdle: Bool { questions.isEmpty }

    /// The latest confirmed answers an idle page offers, at most `recentLimit`.
    public var recent: [AnsweredQuestion] { Array(answered.prefix(Self.recentLimit)) }
    public static let recentLimit = 3
}

/// A question the window had open after its source stopped listing it (S-183).
public struct RemovedQuestion: Equatable, Sendable {
    /// The request id, `decision:<project>:<id>`.
    public let id: String
    /// Its confirmed answer, when the source confirmed one.
    public let answer: AnsweredQuestion?

    /// The decision's id, such as `D-70`, read from the request id.
    public var decision: String {
        answer?.decision ?? String(id.split(separator: ":", omittingEmptySubsequences: false).last ?? Substring(id))
    }

    /// The project that asked it, read from the request id.
    public var project: String? {
        if let answer { return answer.project }
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.first == "decision" else { return nil }
        return parts.dropFirst().dropLast().joined(separator: ":")
    }
}

/// A question's unsent words (S-183): an answer being written or chosen, and a discussion turn not
/// yet sent. Decisions keeps them per question while the page is open, so Back, another question
/// and a resize never lose them; nothing is sent until its button is pressed.
public struct QuestionDraft: Equatable, Sendable {
    public var editing = false
    public var ruling = ""
    public var discussion = ""
    public init(editing: Bool = false, ruling: String = "", discussion: String = "") {
        self.editing = editing
        self.ruling = ruling
        self.discussion = discussion
    }
}

/// S-183's strings, in the FOLLOWUP lane's `PolishFollowup` table: Back to the list, the links to a
/// question's answer and discussion, a removed question and the idle page.
public enum DecisionsCompactStrings {
    public static let keys = [
        "followup.decisions.back", "followup.decisions.back.spoken", "followup.decisions.jump.answer",
        "followup.decisions.jump.discussion", "followup.decisions.removed.title",
        "followup.decisions.removed.detail", "followup.decisions.removed.answer", "followup.decisions.idle.recent",
        "followup.decisions.recent", "followup.decisions.answered.all",
    ]
    /// The keys whose text is a plural selector.
    static let counted = ["followup.decisions.recent"]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        PolishFollowupStrings.text(key, bundle: bundle)
    }

    /// "D-70 in example/alpha is no longer open".
    public static func removed(_ question: RemovedQuestion, bundle: Bundle? = nil) -> String {
        String(format: text("followup.decisions.removed.title", bundle: bundle),
               question.decision, question.project ?? "")
    }

    /// "No recent answers", "Latest answer", "Latest 3 answers".
    public static func recent(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("followup.decisions.recent", bundle: bundle), locale: locale, count)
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

/// S-181's strings, in the FOLLOWUP lane's `PolishFollowup` table: a stopped request's reason, its
/// saved comparison and result, what retrying and dropping do, and the collapsed evidence.
public enum InboxRecoveryStrings {
    public static let keys = [
        "followup.inbox.why", "followup.inbox.comparison", "followup.inbox.comparison.spoken",
        "followup.inbox.comparison.missing", "followup.inbox.saved", "followup.inbox.saved.result",
        "followup.inbox.saved.missing", "followup.inbox.saved.none", "followup.inbox.saved.branch",
        "followup.inbox.saved.noBranch", "followup.inbox.saved.diff", "followup.inbox.saved.noDiff",
        "followup.inbox.saved.evidence", "followup.inbox.saved.noEvidence", "followup.inbox.openResult",
        "followup.inbox.openResult.spoken", "followup.inbox.requeue.consequence", "followup.inbox.more",
        "followup.inbox.drop", "followup.inbox.drop.title", "followup.inbox.drop.consequence",
        "followup.inbox.drop.confirm", "followup.inbox.evidence.show", "followup.inbox.evidence.hide",
        "followup.inbox.age",
    ]
    /// The keys whose text is a plural selector.
    static let counted = ["followup.inbox.evidence.show"]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        PolishFollowupStrings.text(key, bundle: bundle)
    }

    private static func format(_ key: String, bundle: Bundle?, locale: Locale, _ arguments: any CVarArg...) -> String {
        String(format: text(key, bundle: bundle), locale: locale, arguments: arguments)
    }

    /// A multiple as recorded, at most one decimal, in the reader's locale: "6.4", "3".
    static func multiple(_ value: Double, locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
    }

    /// "6.4× the normal working rate · limit 3×".
    public static func comparison(_ comparison: StopRecovery.Comparison, bundle: Bundle? = nil,
                                  locale: Locale = .current) -> String {
        format("followup.inbox.comparison", bundle: bundle, locale: locale,
               multiple(comparison.multiple, locale: locale), multiple(comparison.limit, locale: locale))
    }

    /// "6.4 times the normal working rate, over the recorded limit of 3 times".
    public static func comparisonSpoken(_ comparison: StopRecovery.Comparison, bundle: Bundle? = nil,
                                        locale: Locale = .current) -> String {
        format("followup.inbox.comparison.spoken", bundle: bundle, locale: locale,
               multiple(comparison.multiple, locale: locale), multiple(comparison.limit, locale: locale))
    }

    /// "Attempt 1 · Stopped · ended 17 Dec 2026, 09:04".
    public static func savedResult(_ result: ItemResult, bundle: Bundle? = nil, locale: Locale = .current,
                                   timeZone: TimeZone = .current) -> String {
        format("followup.inbox.saved.result", bundle: bundle, locale: locale,
               WorkspaceStrings.attempt(result.attempt, bundle: bundle, locale: locale),
               WorkspaceStrings.resultState(result.state, bundle: bundle),
               ResultTime.local(result.endedAt, locale: locale, timeZone: timeZone))
    }

    /// "Branch slice/23-watchdog".
    public static func branch(_ branch: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("followup.inbox.saved.branch", bundle: bundle, locale: locale, branch)
    }

    /// "Open the saved result of alpha/S-23, attempt 1".
    public static func openResultSpoken(_ result: ItemResult, bundle: Bundle? = nil,
                                        locale: Locale = .current) -> String {
        format("followup.inbox.openResult.spoken", bundle: bundle, locale: locale, result.item,
               WorkspaceStrings.attempt(result.attempt, bundle: bundle, locale: locale))
    }

    /// What Requeue does to `item`.
    public static func requeue(_ item: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("followup.inbox.requeue.consequence", bundle: bundle, locale: locale, item)
    }

    /// "Drop alpha/S-23?"
    public static func dropTitle(_ item: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("followup.inbox.drop.title", bundle: bundle, locale: locale, item)
    }

    /// What Drop does to `item`, said before it is confirmed.
    public static func drop(_ item: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("followup.inbox.drop.consequence", bundle: bundle, locale: locale, item)
    }

    /// "Show output and diff · 14 lines".
    public static func showEvidence(_ lines: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        format("followup.inbox.evidence.show", bundle: bundle, locale: locale, lines)
    }

    /// "17 Dec at 09:05 · 55 min ago": when a request was raised and how long ago, from the
    /// snapshot's moment. Without one, the time alone.
    public static func raised(_ at: Date, age: TimeInterval?, bundle: Bundle? = nil, locale: Locale = .current,
                              timeZone: TimeZone = .current) -> String {
        var calendar = locale.calendar
        calendar.timeZone = timeZone
        let when = at.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone)
            .day().month().hour().minute())
        guard let age else { return when }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .numeric
        let ago = formatter.localizedString(fromTimeInterval: -age)
        return format("followup.inbox.age", bundle: bundle, locale: locale, when, ago)
    }
}
