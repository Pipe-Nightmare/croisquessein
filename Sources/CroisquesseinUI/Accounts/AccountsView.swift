import CroisquesseinKit
import SwiftUI

/// The Accounts view: one card per account, side by side, built from the snapshot's ledger and
/// config state, and the remote CI card beside them from its remote CI state (S-71). Each card publishes its anchor's centre through `AccountAnchorKey`, so a view
/// above this one can drop items on a card (S-34) or travel between two (S-38).
public struct AccountsView: View {
    public let snapshot: CroisquesseinSnapshot
    public let sessions: [AccountSession]

    public init(snapshot: CroisquesseinSnapshot, sessions: [AccountSession] = []) {
        self.snapshot = snapshot
        self.sessions = sessions
    }

    public var body: some View {
        let model = AccountsViewModel(snapshot: snapshot, sessions: sessions)
        VStack(alignment: .leading, spacing: AccountsLayout.sectionGap) {
            Text(AccountsStrings.string("accounts.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            HStack(alignment: .top, spacing: Surfaces.gap) {
                ForEach(model.cards) { card in
                    AccountCard(card: card, now: model.now)
                        .accountDropTarget(card.provider, items: snapshot.queue.items) // S-34
                        .anchorPreference(key: AccountAnchorKey.self, value: .center) { [card.anchor: $0] }
                }
                // Beside the accounts, and publishing no anchor: nothing is dropped on it.
                RemoteCICard(card: model.remoteCI, now: model.now)
            }
        }
        .padding(AccountsLayout.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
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
