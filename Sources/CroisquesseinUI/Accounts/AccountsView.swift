import CroisquesseinKit
import SwiftUI

/// The Accounts view: one card per account, side by side, built from the snapshot's ledger and
/// config state, and the remote CI card beside them from its remote CI state (S-71). Each card publishes its anchor's centre through `AccountAnchorKey`, so a view
/// above this one can drop items on a card (S-34), and a hand-off's token travels between two
/// (S-38, `HandoffTravel`). Each card's Pause, Set rules and Run canary call the `accountActions`
/// the window passes in (S-57); without them they are drawn but cannot be pressed, as D-35's
/// Config buttons are. A capture of a state that names `rules.sheet` draws that account's rules
/// sheet open over the cards.
///
/// S-153: Accounts → Rules sits below remote builds with the usage sources, limits and selection
/// order Settings used to hold. Its Edit rules and a card's Set rules open the same one editor.
public struct AccountsView: View {
    public let snapshot: CroisquesseinSnapshot
    public let sessions: [AccountSession]
    /// A capture's sheet with an edit already in it (S-153), drawn in place of the state's own.
    var captureDraft: AccountRulesDraft?
    @Environment(\.accountActions) private var actions
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.navigation) private var navigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing: AccountRulesEditor?

    public init(snapshot: CroisquesseinSnapshot, sessions: [AccountSession]? = nil) {
        self.snapshot = snapshot
        self.sessions = sessions ?? snapshot.sessions.running.map {
            AccountSession(provider: $0.provider, isRunning: true)
        }
    }

    init(snapshot: CroisquesseinSnapshot, captureDraft: AccountRulesDraft) {
        self.init(snapshot: snapshot)
        self.captureDraft = captureDraft
    }

    public var body: some View {
        let model = AccountsViewModel(snapshot: snapshot, sessions: sessions)
        let rules = AccountRulesModel(accounts: model, rules: snapshot.rules)
        let enabled = actions != nil || drawsForCapture
        let content = VStack(alignment: .leading, spacing: AccountsLayout.sectionGap) {
            // S-175: Back to Settings when its Account limits link opened Accounts; nothing otherwise.
            SettingsReturnLink()
            Text(AccountsStrings.string("accounts.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            // S-152: the two account cards share the width equally; remote builds are their own
            // section below, so nothing beside them is taken for a third account.
            HStack(alignment: .top, spacing: Surfaces.gap) {
                ForEach(model.cards) { card in
                    AccountCard(
                        card: card, now: model.now, actionsEnabled: enabled,
                        onPause: { act { await $0.setPaused(!card.paused, for: card.provider) } },
                        onSetRules: { edit(card.provider, from: .card) },
                        onRunCanary: { act { await $0.runCanary(card.provider) } },
                        onOpenSetup: { AccountLink.setup(card.provider).open(in: navigation) })
                        .frame(maxWidth: .infinity, alignment: .top)
                        .overlay {
                            // A blocker followed from Projects lands on its card, ringed in the accent.
                            if navigation?.item == card.anchor.name {
                                RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                                    .strokeBorder(Color.accentColor, lineWidth: 3)
                            }
                        }
                        .accountDropTarget(card.provider, items: snapshot.queue.items, unless: drawsForCapture) // S-34
                        .anchorPreference(key: AccountAnchorKey.self, value: .center) { [card.anchor: $0] }
                        .anchorPreference(key: HandoffAnchorKey.self, value: .bottom) { [card.anchor: $0] } // S-38
                }
            }
            // S-38: a hand-off's token travels between the cards, above them.
            .overlayPreferenceValue(HandoffAnchorKey.self) { anchors in
                HandoffTravelOverlay(travels: HandoffTravel.travels(in: snapshot), anchors: anchors, now: snapshot.now)
            }
            // Publishing no anchor: nothing is dropped on remote builds.
            RemoteCICard(card: model.remoteCI, now: model.now, enabled: navigation != nil || drawsForCapture,
                         onSetUp: { navigation?.show(Navigation.configuration, item: "integrations") })
            // S-153: below remote builds, so the cards and remote builds keep their place.
            AccountRulesPanel(
                model: rules, enabled: enabled,
                onEdit: { edit($0, from: .rules) },
                onOrder: { order in act { await $0.setAccountOrder(order) } },
                onSources: { sources in act { await $0.setUsageSources(sources) } })
                .id(AccountRulesPanel.anchor)
        }
        .padding(AccountsLayout.margin)
        Group {
            if drawsForCapture {
                // Taller than the capture: keep the top (titles and hue bands) and let the foot go.
                // An overlay takes no size of its own, so the capture's frame stays the frame.
                Color.clear.overlay(alignment: .topLeading) {
                    content.fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ScrollViewReader { reader in
                    ScrollView { content }
                        // The Settings shortcut opens Accounts at Rules (S-153).
                        .onAppear { reveal(in: reader) }
                        .onChange(of: navigation?.item) { _, _ in reveal(in: reader) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
        .overlay {
            // A capture cannot present a sheet, so it draws the one the state names over the cards.
            if drawsForCapture, let provider = captureDraft?.provider ?? model.sheet, let card = model.card(provider) {
                ZStack {
                    Rectangle().fill(Palette.ground.opacity(0.72))
                    AccountRulesSheet(card: card, draft: captureDraft, onCancel: {}, onSave: { _ in })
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

    /// Opens `provider`'s one rules editor from `entry`, keeping one already open.
    private func edit(_ provider: Provider, from entry: AccountRulesEntry) {
        editing = AccountRulesEditor.open(provider, from: entry, over: editing)
    }

    private func reveal(in reader: ScrollViewProxy) {
        guard navigation?.item == AccountRulesPanel.anchor else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            reader.scrollTo(AccountRulesPanel.anchor, anchor: .top)
        }
    }

    /// Calls `body` with the window's actions, if it has them.
    private func act(_ body: @escaping @Sendable (any AccountActions) async -> Void) {
        guard let actions else { return }
        Task { await body(actions) }
    }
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
    static let margin = PageLayout.margin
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
