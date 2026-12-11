import CroisquesseinKit
import SwiftUI

/// One hand-off in flight (S-38): the item's token, in its tier's hue, leaving the source account's
/// card and arriving on the destination's along S-05's travel curve.
///
/// A travel exists only while S-22's hand-off is `travelling`: an arrived hand-off has nothing left
/// to cross, and a failed one does not travel, it parks.
public struct HandoffTravel: Identifiable, Equatable, Sendable {
    /// The item's ID, which the token carries.
    public let item: String
    public let from: Provider
    public let to: Provider
    /// The token's colour: the item's tier hue, or the untiered role when the queue gives none.
    public let tierRole: PaletteRole
    /// When the hand-off was recorded: the travel's start. Nil when not recorded.
    public let startedAt: Date?

    public var id: String { item }
    public var source: AccountAnchor { AccountAnchor(provider: from) }
    public var destination: AccountAnchor { AccountAnchor(provider: to) }

    /// Every travelling hand-off in the snapshot's sessions, in their order. A hand-off to the
    /// account the session already runs on crosses nothing and gives none.
    public static func travels(in snapshot: CroisquesseinSnapshot) -> [HandoffTravel] {
        snapshot.sessions.sessions.compactMap { session in
            guard let handoff = session.handoff, handoff.state == .travelling, handoff.to != session.provider
            else { return nil }
            let tier = snapshot.queue.items.first { $0.id == session.item }?.tier
            return HandoffTravel(
                item: session.item, from: session.provider, to: handoff.to, tierRole: tierRole(tier),
                startedAt: handoff.startedAt)
        }
    }

    /// A tier's hue, as the board draws it; untiered, or an item the queue does not list, in the
    /// untiered role.
    static func tierRole(_ tier: QueueItem.Tier?) -> PaletteRole {
        if case .tier(let number) = tier, let role = Palette.tier(number) { return role }
        return Palette.textSecondary
    }

    /// The curve from the source card's hand-off anchor to the destination's, or nil while either
    /// card has not published its anchor. The anchors are each card's bottom edge
    /// (`HandoffAnchorKey`, [D-49](DECISIONS.md)), so a token at rest never covers a card's figures.
    public func path(anchors: [AccountAnchor: CGPoint]) -> Motion.TravelPath? {
        guard let start = anchors[source], let end = anchors[destination] else { return nil }
        return Motion.TravelPath(from: start, to: end)
    }

    /// The travel's phase. A capture draws the phase its frame pins (`motionPhase`), so a strip is
    /// reproducible; the window takes it from the snapshot, the time from the hand-off's start to
    /// the snapshot's `now`, and never from the wall clock. With either missing, the token is at
    /// rest on the destination.
    public func phase(motionPhase: Double, drawsForCapture: Bool, now: Date?) -> Double {
        if drawsForCapture { return Motion.clamp(motionPhase) }
        guard let now, let startedAt else { return 1 }
        return Motion.oncePhase(elapsed: now.timeIntervalSince(startedAt), duration: Motion.travelDuration)
    }

    /// "S-44 handing off from Claude Code to Codex", for VoiceOver.
    public func accessibilityText(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: AccountsStrings.string("accounts.handoff.token", bundle: bundle), locale: locale,
               item, from.displayName, to.displayName)
    }
}

/// Where each account card's hand-off token leaves and arrives: the middle of its bottom edge, by
/// the account's anchor ([D-49](DECISIONS.md)). `AccountAnchorKey` keeps S-33's centre for drops.
public struct HandoffAnchorKey: PreferenceKey {
    public static let defaultValue: [AccountAnchor: Anchor<CGPoint>] = [:]

    public static func reduce(value: inout [AccountAnchor: Anchor<CGPoint>], nextValue: () -> [AccountAnchor: Anchor<CGPoint>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Every travelling hand-off over the account cards: its track, dashed and quiet, and its token at
/// the travel's phase. Drawn above the cards from their published anchors.
struct HandoffTravelOverlay: View {
    let travels: [HandoffTravel]
    let anchors: [AccountAnchor: Anchor<CGPoint>]
    let now: Date?
    @Environment(\.motionPhase) private var motionPhase
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        GeometryReader { proxy in
            let points = anchors.mapValues { proxy[$0] }
            ZStack {
                ForEach(travels) { travel in
                    if let path = travel.path(anchors: points) {
                        let phase = travel.phase(motionPhase: motionPhase, drawsForCapture: drawsForCapture, now: now)
                        path.path
                            .stroke(Palette.textSecondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [4, 6]))
                        HandoffToken(travel: travel)
                            .position(path.position(at: phase))
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The item's token: its ID on its tier's hue, with a ring of the surface so it reads over a card.
struct HandoffToken: View {
    let travel: HandoffTravel

    var body: some View {
        Text(verbatim: travel.item)
            .typeStyle(.body)
            .fontWeight(.bold)
            .foregroundStyle(Palette.surface)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(travel.tierRole, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.surface, lineWidth: 2))
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(travel.accessibilityText())
            .accessibilityIdentifier("handoff.\(travel.item)")
    }
}
