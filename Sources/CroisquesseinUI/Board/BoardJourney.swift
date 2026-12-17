import CroisquesseinKit
import Foundation
import SwiftUI

/// The item's queue status and detail, using the same snapshot time for every card.
struct BoardJourney: Equatable, Sendable {
    let state: JourneyState
    let gateMinutes: Int?

    init(_ state: JourneyState, now: Date?) {
        self.state = state
        if case let .followed(journey, startedAt, _) = state, journey.state == .gating {
            let elapsed: TimeInterval?
            if let startedAt, let now {
                elapsed = now.timeIntervalSince1970 - startedAt
            } else {
                elapsed = journey.elapsedSeconds
            }
            gateMinutes = elapsed.flatMap { Int(exactly: (max(0, $0) / 60).rounded(.down)) }
        } else {
            gateMinutes = nil
        }
    }

    var status: BoardStatus {
        guard case let .followed(journey, _, _) = state else { return .queued }
        switch journey.state {
        case .submitted, .queued, .batched, .unknown: return .queued
        case .held: return .held
        case .gating: return .gating
        case .landing: return .landing
        case .landed: return .landed
        case .rejected, .conflict: return .rejected
        case .withdrawn, .needsIntervention: return .parked
        }
    }

    var failingTests: [String] {
        guard case let .followed(_, _, tests) = state, status == .rejected else { return [] }
        return tests
    }

    func line(bundle: Bundle? = nil, locale: Locale = .current) -> String? {
        func text(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: BoardStrings.string("board.journey.\(key)", bundle: bundle), locale: locale, arguments: arguments)
        }

        switch state {
        case .notFollowed:
            return text("notFollowed")
        case .unavailable(let reason):
            return reason
        case let .followed(journey, _, _):
            switch journey.state {
            case .submitted:
                return text("submitted")
            case .queued:
                return journey.position.map { text("queued.position", $0) }
            case .held:
                return journey.behind.map { text("held.behind", $0) }
            case .batched:
                return journey.batch.map { text("batch", $0) }
            case .gating:
                let details = [
                    journey.batch.map { text("batch", $0) },
                    journey.stage.map { text("gating.stage", $0) },
                    gateMinutes.map { text("gating.minutes", $0) },
                ].compactMap { $0 }
                return details.isEmpty ? nil : details.joined(separator: " · ")
            case .landing, .landed:
                return nil
            case .rejected:
                return failingTests.isEmpty ? nil : text("rejected.tests", failingTests.count)
            case .conflict:
                return failingTests.isEmpty ? text("conflict") : text("rejected.tests", failingTests.count)
            case .needsIntervention:
                return text("needsIntervention")
            case .withdrawn:
                return text("withdrawn")
            case .unknown:
                return text("unknown")
            }
        }
    }
}

// MARK: - Landing (S-138)

/// One thing the landing page says, in the order it says them. Values are the evidence's own;
/// each case names one string.
public enum LandingFact: Equatable, Sendable {
    /// The merge queue's word for the branch now.
    case queueState(QueueJourney.State)
    case place(Int)
    case behind(String)
    case batch(String)
    case stage(String)
    /// Minutes the batch has been gating.
    case elapsed(Int)
    /// Commits on the branch that `origin/master` lacks; 0 once they are all there.
    case ahead(Int)
    case failing(Int)
    case log(String)
    /// The repository is not on Lockkeeper: only the remote's check can confirm it.
    case notFollowed
    /// The queue's status could not be read or vouch for the branch, with why.
    case unavailable(String)
    case pullRequest(Int)
    case check(name: String, state: PullRequestStatus.Check.State)
    case updates(Int)
    case updateLimit(Int)
    /// Merged on the forge; its merge commit is not on `origin/master` yet.
    case mergedNotOnRemote
    case autoMerge
    /// Open without auto-merge: a person must merge it.
    case needsMerge
    case combined(String)
    case awaitingCombined
    case repair(String)
    case repairs(attempt: Int)
}

/// An item's landing page (S-138): the way its worker's report takes to master and what the
/// evidence says of it. Only a matched check reads as confirmed; a report, a failed fetch or an
/// unrelated merge stays pending, and a refusal is shown apart from a failed verification. A
/// rejection links to the attempt repairing it, and a held change to its combined landing.
public struct LandingDetailModel: Equatable, Sendable {
    public let follow: LandingFollow
    /// The project's own number while the queue holds the item, else its queue key.
    public let number: String
    /// The merge queue's journey, read at the snapshot's time.
    let journey: BoardJourney?
    /// The attempt that took up this rejection's repair, once one started.
    public let repairAttempt: ItemResult?
    /// The rejected attempt this one repairs.
    public let repairs: ItemResult?
    /// The milestone a held change waits for: the item's release while the queue holds it.
    public let milestone: String?
    /// The combined landing's own attempt, once one ran.
    public let combinedAttempt: ItemResult?

    /// The landing of `item` in `repository`, or nil when nothing follows it to master.
    public init?(snapshot: CroisquesseinSnapshot, item: String, repository: String? = nil) {
        guard let follow = snapshot.landing?.follow(item: item, repository: repository) else { return nil }
        self.follow = follow
        let row = snapshot.queue.items.first { $0.id == item && (repository == nil || $0.repository == repository) }
        number = row?.shownID ?? item
        milestone = row.map(\.version).flatMap { $0.isEmpty ? nil : $0 }
        journey = follow.journey.map { BoardJourney($0, now: snapshot.now) }
        let history = snapshot.results
        let attempts = history?.results(item: item, repository: follow.repository) ?? []
        if follow.repair != nil, let repairedAt = follow.repairedAt {
            repairAttempt = attempts.last { $0.startedAt >= repairedAt && $0.execution != follow.execution }
        } else {
            repairAttempt = nil
        }
        let own = follow.execution.flatMap { execution in attempts.first { $0.execution == execution } }
        repairs = own.flatMap { own in
            attempts.first { $0.execution != own.execution && $0.step == .repair && $0.startedAt < own.startedAt }
        }
        combinedAttempt = follow.combined.flatMap { history?.results(item: $0).first }
    }

    public var evidence: LandingFollow.Evidence { follow.evidence }

    /// Whether a person owes the next step: a pull request only they can merge.
    public var needsMaintainer: Bool { follow.pullRequest?.needsMerge == true && evidence == .awaiting }

    /// Everything the page says below its evidence, in order.
    public var facts: [LandingFact] {
        var facts: [LandingFact] = []
        if let repairs { facts.append(.repairs(attempt: repairs.attempt)) }
        switch follow.journey {
        case .notFollowed?:
            facts.append(.notFollowed)
        case .unavailable(let reason)?:
            facts.append(.unavailable(reason))
        case let .followed(observed, _, _)?:
            facts.append(.queueState(observed.state))
            if let position = observed.position { facts.append(.place(position)) }
            if let behind = observed.behind { facts.append(.behind(behind)) }
            if let batch = observed.batch { facts.append(.batch(batch)) }
            if let stage = observed.stage { facts.append(.stage(stage)) }
            if let minutes = journey?.gateMinutes { facts.append(.elapsed(minutes)) }
        case nil:
            break
        }
        if let ahead = follow.ahead { facts.append(.ahead(ahead)) }
        if let pullRequest = follow.pullRequest {
            facts.append(.pullRequest(pullRequest.number))
            facts += pullRequest.checks.map { .check(name: $0.name, state: $0.state) }
            facts.append(.updates(pullRequest.updates))
            if let limit = pullRequest.updateLimit { facts.append(.updateLimit(limit)) }
            if pullRequest.state == .merged, evidence != .confirmed {
                facts.append(.mergedNotOnRemote)
            } else if pullRequest.needsMerge, evidence == .awaiting {
                facts.append(.needsMerge)
            } else if pullRequest.autoMerge == true, evidence == .awaiting {
                facts.append(.autoMerge)
            }
        }
        let failing = failingTests
        if !failing.isEmpty { facts.append(.failing(failing.count)) }
        if let repair = follow.repair { facts.append(.repair(repair)) }
        if let log = follow.log { facts.append(.log(log)) }
        if follow.route == .held {
            facts.append(follow.combined.map(LandingFact.combined) ?? .awaitingCombined)
        }
        return facts
    }

    /// The failing tests the rejection named, or the pull request's failed checks.
    public var failingTests: [String] {
        if case let .followed(_, _, tests)? = follow.journey, !tests.isEmpty { return tests }
        return (follow.pullRequest?.checks ?? []).filter { $0.state == .failed }.map(\.name)
    }
}

/// The landing page's role and symbol for each verdict: never colour alone.
enum LandingStyle {
    static func status(_ evidence: LandingFollow.Evidence) -> StatusRole {
        switch evidence {
        case .awaiting: .waiting
        case .unconfirmed, .refused: .attention
        case .failed: .failed
        case .confirmed: .landed
        }
    }

    static func symbol(_ evidence: LandingFollow.Evidence) -> String {
        switch evidence {
        case .awaiting: "hourglass"
        case .unconfirmed: "questionmark.circle.fill"
        case .refused: "hand.raised.fill"
        case .failed: StatusRole.failed.symbol
        case .confirmed: StatusRole.landed.symbol
        }
    }
}

/// What the landing page's buttons do in the window. Nil in a capture, where nothing is pressed.
struct LandingHandlers {
    /// Opens a stored attempt: the repair, the rejected attempt or the combined landing.
    var openResult: ((String) -> Void)?
    var openInbox: (() -> Void)?
    var showResults: (() -> Void)?
}

/// The item's landing page inside its inspector (S-138): the verdict first, then the worker's
/// report apart from it, the route and everything the evidence supplied.
struct LandingCallout: View {
    let model: LandingDetailModel
    var handlers = LandingHandlers()
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        let evidence = model.evidence
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(WorkspaceStrings.text("workspace.landing"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(WorkspaceStrings.landingRoute(model.follow.route))
                    .foregroundStyle(Palette.textSecondary)
            }
            .typeStyle(.body)
            Label {
                Text(WorkspaceStrings.landingEvidence(evidence))
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: LandingStyle.symbol(evidence))
                    .foregroundStyle(LandingStyle.status(evidence).role)
            }
            .typeStyle(.body)
            Text(WorkspaceStrings.landingEvidenceDetail(evidence))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let reported = model.follow.reported {
                Text(WorkspaceStrings.landingReported(reported))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textPrimary)
            }
            ForEach(Array(model.facts.enumerated()), id: \.offset) { _, fact in
                factLine(fact)
            }
            if !model.follow.reason.isEmpty {
                Text(verbatim: model.follow.reason)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(WorkspaceStrings.landingChecked(model.follow.checkedAt))
                .typeStyle(.detail)
                .monospacedDigit()
                .foregroundStyle(Palette.textSecondary)
            actions
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WorkspaceStrings.landingLabel(model.number, evidence: evidence))
    }

    @ViewBuilder private func factLine(_ fact: LandingFact) -> some View {
        switch fact {
        case .log(let log):
            VStack(alignment: .leading, spacing: 1) {
                Text(WorkspaceStrings.text("workspace.landing.log"))
                    .foregroundStyle(Palette.textSecondary)
                Text(verbatim: log)
                    .monospaced()
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .typeStyle(.detail)
            .accessibilityElement(children: .combine)
        case .failing:
            // The count, then each failing test it counts.
            VStack(alignment: .leading, spacing: 2) {
                Text(WorkspaceStrings.landingFact(fact))
                ForEach(model.failingTests, id: \.self) { test in
                    Text(verbatim: test)
                        .monospaced()
                        .padding(.leading, 12)
                }
            }
            .typeStyle(.detail)
            .foregroundStyle(Palette.textPrimary)
            .accessibilityElement(children: .combine)
        case .check(_, let state):
            Label {
                Text(WorkspaceStrings.landingFact(fact))
                    .foregroundStyle(Palette.textPrimary)
            } icon: {
                Image(systemName: Self.symbol(state))
                    .foregroundStyle(Self.role(state).role)
            }
            .typeStyle(.detail)
        default:
            Text(WorkspaceStrings.landingFact(fact))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The buttons the evidence calls for: the repair attempt, the attempt this one repairs, the
    /// combined landing or the project's held results, and Inbox when a person must merge.
    @ViewBuilder private var actions: some View {
        let buttons = Self.actions(for: model)
        if !buttons.isEmpty {
            HStack(spacing: 8) {
                ForEach(buttons, id: \.self) { action in
                    TraceActionButton(WorkspaceStrings.landingAction(action), symbol: Self.symbol(action)) {
                        perform(action)
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    enum Action: String, Hashable, CaseIterable {
        case repair, rejected, combined, heldResults, inbox
    }

    static func actions(for model: LandingDetailModel) -> [Action] {
        var actions: [Action] = []
        if model.repairAttempt != nil { actions.append(.repair) }
        if model.repairs != nil { actions.append(.rejected) }
        if model.follow.route == .held {
            actions.append(model.combinedAttempt != nil ? .combined : .heldResults)
        }
        if model.needsMaintainer { actions.append(.inbox) }
        return actions
    }

    private func perform(_ action: Action) {
        switch action {
        case .repair: model.repairAttempt.map { handlers.openResult?($0.execution) }
        case .rejected: model.repairs.map { handlers.openResult?($0.execution) }
        case .combined: model.combinedAttempt.map { handlers.openResult?($0.execution) }
        case .heldResults: handlers.showResults?()
        case .inbox: handlers.openInbox?()
        }
    }

    static func symbol(_ action: Action) -> String {
        switch action {
        case .repair: "wrench.and.screwdriver"
        case .rejected: "arrow.uturn.backward.circle"
        case .combined: "square.stack.3d.up"
        case .heldResults: "list.bullet.rectangle"
        case .inbox: "tray"
        }
    }

    static func role(_ state: PullRequestStatus.Check.State) -> StatusRole {
        switch state {
        case .passed: .landed
        case .failed: .failed
        case .queued, .running: .waiting
        case .cancelled, .skipped, .unknown: .attention
        }
    }

    static func symbol(_ state: PullRequestStatus.Check.State) -> String {
        switch state {
        case .passed: StatusRole.landed.symbol
        case .failed: StatusRole.failed.symbol
        case .queued: "clock"
        case .running: "play.circle.fill"
        case .cancelled: "xmark.circle"
        case .skipped: "forward.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

// MARK: Held results by project and milestone (S-138)

/// Held tracker changes awaiting a combined landing, grouped by project and milestone, each
/// group naming the combined landing that carries it, once there is one (S-138).
public struct HeldLandingGroups: Equatable, Sendable {
    public struct Member: Identifiable, Equatable, Sendable {
        public let id: String
        public let number: String
        public let title: String?
    }

    public struct Group: Identifiable, Equatable, Sendable {
        public let repository: String?
        /// The release the members wait for, or nil when the queue no longer says.
        public let milestone: String?
        public let members: [Member]
        /// The combined landing carrying them, when one has been made.
        public let combined: String?
        /// The combined landing's own attempt, once one ran.
        public let combinedAttempt: ItemResult?

        public var id: String { "\(repository ?? "")|\(milestone ?? "")|\(combined ?? "")" }
    }

    public let groups: [Group]

    public init(snapshot: CroisquesseinSnapshot, project: String? = nil) {
        let held = (snapshot.landing?.follows ?? []).filter {
            $0.route == .held && $0.evidence != .confirmed && (project == nil || $0.repository == project)
        }
        var order: [String] = []
        var grouped: [String: [LandingFollow]] = [:]
        var milestones: [String: String?] = [:]
        for follow in held {
            let row = snapshot.queue.items.first { $0.id == follow.item }
            let milestone = row.map(\.version).flatMap { $0.isEmpty ? nil : $0 }
            let key = "\(follow.repository ?? "")|\(milestone ?? "")|\(follow.combined ?? "")"
            if grouped[key] == nil { order.append(key); milestones[key] = milestone }
            grouped[key, default: []].append(follow)
        }
        groups = order.map { key in
            let follows = grouped[key] ?? []
            let combined = follows.first?.combined
            return Group(
                repository: follows.first?.repository, milestone: milestones[key] ?? nil,
                members: follows.map { follow in
                    let row = snapshot.queue.items.first { $0.id == follow.item }
                    return Member(id: follow.item, number: row?.shownID ?? follow.item, title: row?.title)
                },
                combined: combined,
                combinedAttempt: combined.flatMap { snapshot.results?.results(item: $0).first })
        }
    }
}

/// Above the Results filter's list: each group of held changes, by project and milestone, with
/// the combined landing that carries it.
struct HeldGroupsCallout: View {
    let model: HeldLandingGroups
    let projects: [String]
    var openResult: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(WorkspaceStrings.text("workspace.held.title"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
            } icon: {
                Image(systemName: ResultStyle.symbol(.outcome(.held)))
                    .foregroundStyle(StatusRole.waiting.role)
            }
            .typeStyle(.body)
            .accessibilityAddTraits(.isHeader)
            ForEach(model.groups) { group in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: [group.repository.map { ProjectName.short($0, among: projects) },
                                    group.milestone ?? WorkspaceStrings.text("workspace.held.milestone.none")]
                        .compactMap { $0 }.joined(separator: " · "))
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                    Text(WorkspaceStrings.heldCount(group.members.count))
                        .foregroundStyle(Palette.textSecondary)
                    Text(verbatim: group.members.map { member in
                        member.title.map { "\(member.number) \($0)" } ?? member.number
                    }.joined(separator: ", "))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
                    Text(WorkspaceStrings.landingFact(group.combined.map(LandingFact.combined) ?? .awaitingCombined))
                        .foregroundStyle(Palette.textSecondary)
                    if let attempt = group.combinedAttempt {
                        TraceActionButton(WorkspaceStrings.landingAction(.combined),
                                          symbol: LandingCallout.symbol(.combined)) {
                            openResult?(attempt.execution)
                        }
                    }
                }
                .typeStyle(.detail)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WorkspaceStrings.text("workspace.held.title"))
    }
}

// MARK: Strings

extension WorkspaceStrings {
    /// Every key the landing page and the held groups read, for the locale checks.
    public static let landingKeys: [String] = [
        "workspace.landing", "workspace.landing.label", "workspace.landing.checked", "workspace.landing.log",
        "workspace.landing.place", "workspace.landing.behind", "workspace.landing.batch", "workspace.landing.stage",
        "workspace.landing.elapsed", "workspace.landing.ahead", "workspace.landing.failing",
        "workspace.landing.notFollowed", "workspace.landing.unavailable", "workspace.landing.pullRequest",
        "workspace.landing.check", "workspace.landing.updates", "workspace.landing.updateLimit",
        "workspace.landing.mergedNotOnRemote", "workspace.landing.autoMerge", "workspace.landing.needsMerge",
        "workspace.landing.combined", "workspace.landing.awaitingCombined", "workspace.landing.repair",
        "workspace.landing.repairs", "workspace.landing.queue",
        "workspace.held.title", "workspace.held.count", "workspace.held.milestone.none",
    ] + LandingFollow.Route.allCases.map { "workspace.landing.route.\($0.rawValue)" }
        + LandingFollow.Evidence.allCases.flatMap {
            ["workspace.landing.evidence.\($0.rawValue)", "workspace.landing.evidence.\($0.rawValue).detail"]
        }
        + LandingCallout.Action.allCases.map { "workspace.landing.action.\($0.rawValue)" }
        + LandingFact.checkStates.map { "workspace.landing.check.\($0.rawValue)" }
        + LandingFact.queueStates.map { "workspace.landing.queue.\($0.rawValue)" }

    /// The keys whose counts take zero, singular and plural forms.
    public static let landingCountKeys: Set<String> = [
        "workspace.landing.elapsed", "workspace.landing.ahead", "workspace.landing.failing",
        "workspace.landing.updates", "workspace.held.count",
    ]

    public static func landingRoute(_ route: LandingFollow.Route, bundle: Bundle? = nil) -> String {
        text("workspace.landing.route.\(route.rawValue)", bundle: bundle)
    }

    /// "Awaiting landing evidence", "Landing confirmed".
    public static func landingEvidence(_ evidence: LandingFollow.Evidence, bundle: Bundle? = nil) -> String {
        text("workspace.landing.evidence.\(evidence.rawValue)", bundle: bundle)
    }

    public static func landingEvidenceDetail(_ evidence: LandingFollow.Evidence, bundle: Bundle? = nil) -> String {
        text("workspace.landing.evidence.\(evidence.rawValue).detail", bundle: bundle)
    }

    /// "Worker reported: Queued" — the report, never the verdict.
    static func landingReported(_ outcome: Outcome, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.result.reported", bundle: bundle), locale: locale,
               resultState(.outcome(outcome), bundle: bundle))
    }

    /// "Last checked 2026-12-17 09:20:00Z".
    public static func landingChecked(_ date: Date, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.landing.checked", bundle: bundle), locale: locale, ResultTime.text(date))
    }

    /// The page's spoken name: "Landing for S-140: Awaiting landing evidence".
    public static func landingLabel(
        _ number: String, evidence: LandingFollow.Evidence, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        String(format: text("workspace.landing.label", bundle: bundle), locale: locale, number,
               landingEvidence(evidence, bundle: bundle))
    }

    static func landingAction(_ action: LandingCallout.Action, bundle: Bundle? = nil) -> String {
        text("workspace.landing.action.\(action.rawValue)", bundle: bundle)
    }

    /// "No held changes", "1 held change", "3 held changes".
    public static func heldCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.held.count", bundle: bundle), locale: locale, count)
    }

    /// One fact's sentence, its values filled.
    public static func landingFact(_ fact: LandingFact, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        func format(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: text("workspace.landing.\(key)", bundle: bundle), locale: locale, arguments: arguments)
        }
        switch fact {
        case .queueState(let state):
            return format("queue", text("workspace.landing.queue.\(state.rawValue)", bundle: bundle))
        case .place(let place): return format("place", place)
        case .behind(let branch): return format("behind", branch)
        case .batch(let batch): return format("batch", batch)
        case .stage(let stage): return format("stage", stage)
        case .elapsed(let minutes): return format("elapsed", minutes)
        case .ahead(let ahead): return format("ahead", ahead)
        case .failing(let count): return format("failing", count)
        case .log(let log): return "\(text("workspace.landing.log", bundle: bundle)) \(log)"
        case .notFollowed: return format("notFollowed")
        case .unavailable(let reason): return format("unavailable", reason)
        case .pullRequest(let number): return format("pullRequest", number)
        case let .check(name, state):
            return format("check", name, text("workspace.landing.check.\(state.rawValue)", bundle: bundle))
        case .updates(let count): return format("updates", count)
        case .updateLimit(let limit): return format("updateLimit", limit)
        case .mergedNotOnRemote: return format("mergedNotOnRemote")
        case .autoMerge: return format("autoMerge")
        case .needsMerge: return format("needsMerge")
        case .combined(let id): return format("combined", id)
        case .awaitingCombined: return format("awaitingCombined")
        case .repair(let id): return format("repair", id)
        case .repairs(let attempt): return format("repairs", attempt)
        }
    }
}

extension LandingFact {
    /// Every check state a page may name.
    static let checkStates: [PullRequestStatus.Check.State] = [
        .queued, .running, .passed, .failed, .cancelled, .skipped, .unknown,
    ]
    /// Every merge queue state a page may name.
    static let queueStates: [QueueJourney.State] = [
        .submitted, .queued, .held, .batched, .gating, .landing, .landed, .rejected, .conflict, .withdrawn, .unknown,
        .needsIntervention,
    ]
}
