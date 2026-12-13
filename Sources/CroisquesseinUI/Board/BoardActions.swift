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

    public func setTier(_ id: String, to tier: Int) async -> String {
        guard let item = await item(id) else { return Self.notInQueue(id) }
        do { return try await dispatcher.setTier(item, to: tier).line } catch { return String(describing: error) }
    }

    public func setParked(_ id: String, _ parked: Bool) async -> String {
        guard let item = await item(id) else { return Self.notInQueue(id) }
        do { return try await dispatcher.setParked(item, parked).line } catch { return String(describing: error) }
    }

    private func item(_ id: String) async -> QueueItem? {
        await dispatcher.workSource?.state.items.first { $0.id == id }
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
    @Environment(\.boardActions) private var actions
    @State private var result: ActionResult?

    func body(content: Content) -> some View {
        if let actions {
            content
                .contextMenu {
                    Button(BoardActionStrings.string(BoardActionStrings.dispatchKey)) {
                        run { [id] in await actions.dispatch(id).lines }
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
    func boardActions(_ id: String) -> some View {
        modifier(BoardActionsMenu(id: id))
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
