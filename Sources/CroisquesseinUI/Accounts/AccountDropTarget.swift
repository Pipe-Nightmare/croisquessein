import CroisquesseinKit
import SwiftUI

/// What dropping an item on an account card did.
public enum DropOutcome: Equatable, Sendable {
    /// The item started there; its decision log line, such as `S-14 → Codex, chosen by hand`.
    case started(decision: String)
    /// Nothing started, for every one of these reasons.
    case refused(reasons: [String])
    /// Starting failed part way (git, the brief's file, the launch); nothing is left running.
    case failed(String)
    /// Dispatch found no account that may take the item (S-37); the logged decision's line says why.
    case waiting(decision: String)

    /// The reasons to show, or none when the item started.
    public var reasons: [String] {
        switch self {
        case .started: []
        case .refused(let reasons): reasons
        case .failed(let reason): [reason]
        case .waiting(let decision): [decision]
        }
    }
}

/// What an account card asks of the engine when an item is dropped on it. The window passes it in;
/// a capture and a window with no engine pass none, and no card takes a drop then
/// ([D-35](DECISIONS.md)'s pattern).
public protocol DispatchActions: Sendable {
    /// Starts `item` on `account`, chosen by hand: S-34's `Dispatcher.dispatch(item:account:reason:)`.
    func drop(_ item: QueueItem, on account: Provider) async -> DropOutcome
}

/// The drop on the engine's own dispatcher.
public struct DispatchEngineActions: DispatchActions {
    public let dispatcher: Dispatcher

    public init(dispatcher: Dispatcher) {
        self.dispatcher = dispatcher
    }

    public func drop(_ item: QueueItem, on account: Provider) async -> DropOutcome {
        do {
            switch try await dispatcher.dispatch(item: item, account: account, reason: .byHand) {
            case .started(let started): return .started(decision: started.decision.line)
            case .refused(let refusals): return .refused(reasons: refusals.map(\.description))
            case .waiting(let decision, _): return .waiting(decision: decision.line)
            }
        } catch {
            return .failed(String(describing: error))
        }
    }
}

/// Strings in the `Dispatch` table, `Resources/Dispatch.xcstrings`.
public enum DispatchStrings {
    public static let table = "Dispatch"
    public static let refusedKey = "dispatch.drop.refused"
    public static let hintKey = "dispatch.drop.hint"
    public static let keys = [refusedKey, hintKey]

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "S-14 was not started on Codex".
    public static func refused(_ item: String, on account: Provider, bundle: Bundle? = nil) -> String {
        String(format: string(refusedKey, bundle: bundle), item, account.displayName)
    }

    /// "Drop an item from the board here to start it on Codex".
    public static func hint(_ account: Provider, bundle: Bundle? = nil) -> String {
        String(format: string(hintKey, bundle: bundle), account.displayName)
    }
}

/// A drop that started nothing, as its popover shows it: the item, the account and every reason,
/// verbatim.
struct DropRefusal: Identifiable, Equatable {
    let item: String
    let account: Provider
    let reasons: [String]
    var id: String { item + "→" + account.rawValue }
}

/// Makes an account card take items dragged from the board (S-34): a ring in the account's hue
/// while one hovers, and on the drop the engine's `dispatchActions` start it there. A drop that
/// starts nothing shows its reasons beside the card. Without actions the card takes no drop.
struct AccountDropTarget: ViewModifier {
    let account: Provider
    /// The snapshot's queue, where a dropped id is looked up.
    let items: [QueueItem]
    @Environment(\.dispatchActions) private var actions
    @State private var targeted = false
    @State private var refusal: DropRefusal?

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                        .strokeBorder(AccountCardModel.hue(account), lineWidth: AccountCard.ringWidth)
                }
            }
            .dropDestination(for: String.self) { payloads, _ in
                guard let actions, let item = ItemDrag.item(from: payloads, in: items) else { return false }
                let account = account
                Task { @MainActor in
                    let outcome = await actions.drop(item, on: account)
                    refusal = outcome.reasons.isEmpty
                        ? nil : DropRefusal(item: item.id, account: account, reasons: outcome.reasons)
                }
                return true
            } isTargeted: { inside in
                targeted = inside && actions != nil
            }
            .popover(item: $refusal) { refusal in
                DropRefusalView(refusal: refusal)
            }
            .accessibilityHint(actions == nil ? "" : DispatchStrings.hint(account))
    }
}

/// The reasons a drop started nothing.
private struct DropRefusalView: View {
    let refusal: DropRefusal

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(DispatchStrings.refused(refusal.item, on: refusal.account))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            ForEach(refusal.reasons, id: \.self) { reason in
                Label {
                    Text(verbatim: reason)
                } icon: {
                    Image(systemName: "xmark.circle")
                }
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            }
        }
        .padding(Surfaces.padding)
        .frame(maxWidth: 360, alignment: .leading)
    }
}

extension View {
    /// Lets this account card take items dropped from the board, looked up in `items`.
    func accountDropTarget(_ account: Provider, items: [QueueItem]) -> some View {
        modifier(AccountDropTarget(account: account, items: items))
    }
}

private struct DispatchActionsKey: EnvironmentKey {
    static let defaultValue: (any DispatchActions)? = nil
}

extension EnvironmentValues {
    /// What a drop on an account card calls. Nil (the default) until the window passes the
    /// engine's actions; no card takes a drop then.
    public var dispatchActions: (any DispatchActions)? {
        get { self[DispatchActionsKey.self] }
        set { self[DispatchActionsKey.self] = newValue }
    }
}
