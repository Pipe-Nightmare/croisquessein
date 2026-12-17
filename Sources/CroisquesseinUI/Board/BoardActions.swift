import CroisquesseinKit
import SwiftUI

/// What a board card's menu asks of the engine (S-37): Dispatch, letting Croisquessein choose the
/// account; change the item's tier by hand; park or unpark it. Each names the item by its id. The
/// window passes them in; a capture and a window with no engine pass none, and the card has no menu
/// then ([D-35](DECISIONS.md)'s pattern).
public protocol BoardActions: Sendable {
    func dispatch(_ id: String) async -> DropOutcome
    /// The logged decision's line, or why nothing was changed.
    func setTier(_ id: String, to tier: Int) async -> String
    func setParked(_ id: String, _ parked: Bool) async -> String
    /// What Work this item would do for the row `id` in `repository`, starting nothing (S-139);
    /// `account` names one by hand, as a drop on it does.
    func review(_ id: String, repository: String, account: Provider?) async -> ReviewOutcome
    /// Starts what `review` showed, unless the row or its policy changed since.
    func confirm(_ review: DispatchPreview, overridingRemoteCI: Bool) async -> DropOutcome
}

extension BoardActions {
    public func review(_ id: String, repository: String, account: Provider?) async -> ReviewOutcome {
        .failed(BoardActionStrings.noReview)
    }

    public func confirm(_ review: DispatchPreview, overridingRemoteCI: Bool) async -> DropOutcome {
        .failed(BoardActionStrings.noReview)
    }
}

/// What asking for a review answered (S-139).
public enum ReviewOutcome: Equatable, Sendable {
    case reviewed(DispatchPreview)
    /// No review could be read, for every one of these reasons: the row left the queue, say.
    case refused([String])
    case failed(String)
}

/// The board's actions on the engine's dispatcher, finding each item in its work source's queue.
public struct BoardEngineActions: BoardActions {
    public let dispatcher: Dispatcher

    public init(dispatcher: Dispatcher) {
        self.dispatcher = dispatcher
    }

    public func dispatch(_ id: String) async -> DropOutcome {
        guard let item = await item(id) else { return .refused(reasons: [Self.notInQueue(id)]) }
        do {
            switch try await dispatcher.dispatch(item: item) {
            case .started(let started): return .started(decision: started.decision.line)
            case .refused(let refusals): return .refused(reasons: refusals.map(\.description))
            case .waiting(let decision, _): return .waiting(decision: decision.line)
            }
        } catch {
            return .failed(String(describing: error))
        }
    }

    public func review(_ id: String, repository: String, account: Provider?) async -> ReviewOutcome {
        guard let item = await item(id, repository: repository) else { return .refused([Self.notInQueue(id)]) }
        do {
            let tiers = account == nil ? nil : try await dispatcher.store.accountTiers()
            return .reviewed(try await dispatcher.preview(item: Tiers.judged(item), account: account, tiers: tiers))
        } catch {
            return .failed(String(describing: error))
        }
    }

    public func confirm(_ review: DispatchPreview, overridingRemoteCI: Bool) async -> DropOutcome {
        let target = review.target
        guard let item = await item(target.item, repository: target.repository) else {
            return .refused(reasons: [Self.notInQueue(target.item)])
        }
        do {
            let account = review.choice.account
            let tiers = account == nil ? nil : try await dispatcher.store.accountTiers()
            return DropOutcome(try await dispatcher.confirm(
                item: Tiers.judged(item), account: account, review: review.review, tiers: tiers,
                overridingRemoteCI: overridingRemoteCI))
        } catch {
            return .failed(String(describing: error))
        }
    }

    public func setTier(_ id: String, to tier: Int) async -> String {
        guard let item = await item(id) else { return Self.notInQueue(id) }
        do { return try await dispatcher.setTier(item, to: tier).line } catch { return String(describing: error) }
    }

    public func setParked(_ id: String, _ parked: Bool) async -> String {
        guard let item = await item(id) else { return Self.notInQueue(id) }
        do { return try await dispatcher.setParked(item, parked).line } catch { return String(describing: error) }
    }

    private func item(_ id: String, repository: String? = nil) async -> QueueItem? {
        await dispatcher.workSource?.state.items.first { $0.id == id && (repository == nil || $0.repository == repository) }
    }

    private static func notInQueue(_ id: String) -> String { "\(id) is not in the queue" }
}

/// Strings in the `BoardActions` table, `Resources/BoardActions.xcstrings`.
public enum BoardActionStrings {
    public static let table = "BoardActions"
    public static let dispatchKey = "boardActions.dispatch"
    public static let tierKey = "boardActions.tier"
    public static let tierItemKey = "boardActions.tier.item"
    public static let parkKey = "boardActions.park"
    public static let unparkKey = "boardActions.unpark"
    public static let keys = [dispatchKey, tierKey, tierItemKey, parkKey, unparkKey]
    /// What a window with no engine behind it answers a review: in the dispatcher's own language.
    static let noReview = "nothing can be reviewed without the background service"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "Tier 2", in the change-tier menu.
    public static func tier(_ tier: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string(tierItemKey, bundle: bundle), locale: locale, tier)
    }
}

/// A board card's menu (S-37): Dispatch, Change tier, Park and Unpark, calling the window's
/// `boardActions`. What came back, the decision's line or every reason nothing started, shows
/// beside the card.
struct BoardActionsMenu: ViewModifier {
    let id: String
    /// The card's repository, which a review names along with the id.
    let repository: String?
    @Environment(\.boardActions) private var actions
    @State private var result: ActionResult?
    @State private var review: DispatchReviewRequest?

    func body(content: Content) -> some View {
        if let actions {
            content
                .contextMenu {
                    Button(BoardActionStrings.string(BoardActionStrings.dispatchKey)) {
                        // S-139: Dispatch leads to review; nothing starts from the menu itself.
                        if let repository { review = DispatchReviewRequest(item: id, repository: repository) }
                    }
                    Menu(BoardActionStrings.string(BoardActionStrings.tierKey)) {
                        ForEach(Array(QueueItem.Tier.allowed), id: \.self) { tier in
                            Button(BoardActionStrings.tier(tier)) {
                                run { [id] in [await actions.setTier(id, to: tier)] }
                            }
                        }
                    }
                    Button(BoardActionStrings.string(BoardActionStrings.parkKey)) {
                        run { [id] in [await actions.setParked(id, true)] }
                    }
                    Button(BoardActionStrings.string(BoardActionStrings.unparkKey)) {
                        run { [id] in [await actions.setParked(id, false)] }
                    }
                }
                .popover(item: $result) { result in
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(result.lines, id: \.self) { Text(verbatim: $0) }
                    }
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(Surfaces.padding)
                    .frame(maxWidth: 360, alignment: .leading)
                }
                .dispatchReview($review)
        } else {
            content
        }
    }

    private func run(_ action: @escaping @Sendable () async -> [String]) {
        Task { @MainActor in
            result = ActionResult(lines: await action())
        }
    }
}

/// What an action gave back, shown beside the card.
private struct ActionResult: Identifiable {
    let id = UUID()
    let lines: [String]
}

extension DropOutcome {
    /// A dispatch result as a card or review shows it.
    init(_ result: DispatchResult) {
        switch result {
        case .started(let started): self = .started(decision: started.decision.line)
        case .refused(let refusals):
            if refusals.count == 1, case .remoteCISaturated(let reason, _) = refusals[0] {
                self = .remoteCIOverrideRequired(reason)
            } else {
                self = .refused(reasons: refusals.map(\.description))
            }
        case .waiting(let decision, _): self = .waiting(decision: decision.line)
        }
    }

    /// What to show for it: the decision's line once started or waiting, or every reason.
    var lines: [String] {
        switch self {
        case .started(let decision), .waiting(let decision): [decision]
        case .refused(let reasons): reasons
        case .failed(let reason), .remoteCIOverrideRequired(let reason): [reason]
        }
    }
}

extension View {
    /// Gives this board card its Dispatch, Change tier and Park menu.
    func boardActions(_ id: String, repository: String?) -> some View {
        modifier(BoardActionsMenu(id: id, repository: repository))
    }
}

private struct BoardActionsKey: EnvironmentKey {
    static let defaultValue: (any BoardActions)? = nil
}

extension EnvironmentValues {
    /// What a board card's menu calls. Nil (the default) until the window passes the engine's
    /// actions; the cards have no menu then.
    public var boardActions: (any BoardActions)? {
        get { self[BoardActionsKey.self] }
        set { self[BoardActionsKey.self] = newValue }
    }
}
