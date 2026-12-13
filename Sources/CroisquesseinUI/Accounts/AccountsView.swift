import CroisquesseinKit
import SwiftUI

/// The Accounts view: one card per account, side by side, built from the snapshot's ledger and
/// config state, and the remote CI card beside them from its remote CI state (S-71). Each card publishes its anchor's centre through `AccountAnchorKey`, so a view
/// above this one can drop items on a card (S-34), and a hand-off's token travels between two
/// (S-38, `HandoffTravel`). Each card's Pause, Set rules and Run canary call the `accountActions`
/// the window passes in (S-57); without them they are drawn but cannot be pressed, as D-35's
/// Config buttons are. A capture of a state that names `rules.sheet` draws that account's rules
/// sheet open over the cards.
public struct AccountsView: View {
    public let snapshot: CroisquesseinSnapshot
    public let sessions: [AccountSession]
    @Environment(\.accountActions) private var actions
    @Environment(\.drawsForCapture) private var drawsForCapture
    @State private var editing: RulesSheetTarget?

    public init(snapshot: CroisquesseinSnapshot, sessions: [AccountSession]? = nil) {
        self.snapshot = snapshot
        self.sessions = sessions ?? snapshot.sessions.running.map {
            AccountSession(provider: $0.provider, isRunning: true)
        }
    }

    public var body: some View {
        let model = AccountsViewModel(snapshot: snapshot, sessions: sessions)
        VStack(alignment: .leading, spacing: AccountsLayout.sectionGap) {
            Text(AccountsStrings.string("accounts.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            HStack(alignment: .top, spacing: Surfaces.gap) {
                ForEach(model.cards) { card in
                    AccountCard(
                        card: card, now: model.now, actionsEnabled: actions != nil || drawsForCapture,
                        onPause: { act { await $0.setPaused(!card.paused, for: card.provider) } },
                        onSetRules: { editing = RulesSheetTarget(provider: card.provider) },
                        onRunCanary: { act { await $0.runCanary(card.provider) } })
                        .accountDropTarget(card.provider, items: snapshot.queue.items, unless: drawsForCapture) // S-34
                        .anchorPreference(key: AccountAnchorKey.self, value: .center) { [card.anchor: $0] }
                        .anchorPreference(key: HandoffAnchorKey.self, value: .bottom) { [card.anchor: $0] } // S-38
                }
                // Beside the accounts, and publishing no anchor: nothing is dropped on it.
                RemoteCICard(card: model.remoteCI, now: model.now)
            }
            // S-38: a hand-off's token travels between the cards, above them.
            .overlayPreferenceValue(HandoffAnchorKey.self) { anchors in
                HandoffTravelOverlay(travels: HandoffTravel.travels(in: snapshot), anchors: anchors, now: snapshot.now)
            }
        }
        .padding(AccountsLayout.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
        .overlay {
            // A capture cannot present a sheet, so it draws the one the state names over the cards.
            if drawsForCapture, let provider = model.sheet, let card = model.card(provider) {
                ZStack {
                    Rectangle().fill(Palette.ground.opacity(0.72))
                    AccountRulesSheet(card: card, onCancel: {}, onSave: { _ in })
                }
            }
        }
        .sheet(item: $editing) { target in
            if let card = model.card(target.provider) {
                AccountRulesSheet(card: card, onCancel: { editing = nil }) { draft in
                    editing = nil
                    act { await draft.save(with: $0) }
                }
            }
        }
    }

    /// Calls `body` with the window's actions, if it has them.
    private func act(_ body: @escaping @Sendable (any AccountActions) async -> Void) {
        guard let actions else { return }
        Task { await body(actions) }
    }
}

/// The account whose rules sheet the window shows.
private struct RulesSheetTarget: Identifiable {
    let provider: Provider
    var id: String { provider.rawValue }
}

private struct AccountActionsKey: EnvironmentKey {
    static let defaultValue: (any AccountActions)? = nil
}

extension EnvironmentValues {
    /// What the account cards ask of the engine (S-57). Nil in a capture and in a window with no
    /// background service, where the cards' buttons cannot be pressed.
    public var accountActions: (any AccountActions)? {
        get { self[AccountActionsKey.self] }
        set { self[AccountActionsKey.self] = newValue }
    }
}

/// Each account card's anchor point, its centre, by the account's anchor.
public struct AccountAnchorKey: PreferenceKey {
    public static let defaultValue: [AccountAnchor: Anchor<CGPoint>] = [:]

    public static func reduce(value: inout [AccountAnchor: Anchor<CGPoint>], nextValue: () -> [AccountAnchor: Anchor<CGPoint>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The Accounts view's spacing, in points.
enum AccountsLayout {
    static let margin: CGFloat = 28
    static let sectionGap: CGFloat = 18
}

private extension View {
    /// S-34's drop target, left off in a capture: `ImageRenderer` cannot draw the AppKit view a drop
    /// destination adds and fills its frame yellow behind the card's rounded corners, and a capture
    /// takes no drop.
    @ViewBuilder
    func accountDropTarget(_ provider: Provider, items: [QueueItem], unless capture: Bool) -> some View {
        if capture { self } else { accountDropTarget(provider, items: items) }
    }
}
