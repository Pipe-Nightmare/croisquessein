import SwiftUI

package protocol CardContent {
    var id: String { get }
    var title: String { get }
    var status: BoardStatus { get }
    var waitsOn: [String] { get }
    var tierRole: PaletteRole { get }
    var isUntiered: Bool { get }
    var tierLabel: String { get }
    var placementLabel: String? { get }
    var goesFirst: Bool { get }
    var journeyLine: String? { get }
    var failures: [String] { get }
}

/// One item on the board: its tier's colour down the leading edge, id and tier, title, and its
/// status as symbol, colour and word. The focused card rises to `raised` with a ring in its
/// tier's colour; the cards at the other ends of its lines carry a thinner ring.
package struct ItemCard: View {
    let card: any CardContent
    let emphasis: CardEmphasis
    /// S-166: the whole title and everything it waits on, as a remote client's narrow column and
    /// large type need; the local Board keeps its three and two lines.
    let complete: Bool

    package init(card: any CardContent, emphasis: CardEmphasis, complete: Bool = false) {
        self.card = card
        self.emphasis = emphasis
        self.complete = complete
    }

    static let stripeWidth: CGFloat = 6
    static let padding: CGFloat = 12

    package var body: some View {
        // The stripe is a background, so the card takes its content's height and the stripe
        // follows it, whatever height the column offers.
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: card.id)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 4)
                TierTag(card: card)
            }
            Text(verbatim: card.title)
                .typeStyle(.body)
                .fontWeight(.medium)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(complete ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            StatusLine(status: card.status)
            if let line = card.journeyLine {
                Text(verbatim: line)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !card.failures.isEmpty {
                Text(verbatim: card.failures.joined(separator: "\n"))
                    .typeStyle(.detail)
                    .monospaced()
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !card.waitsOn.isEmpty {
                Text(BoardStrings.waitsOn(card.waitsOn))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(complete ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let placement = card.placementLabel {
                Label {
                    Text(placement)
                } icon: {
                    Image(systemName: card.goesFirst ? "arrow.up.to.line" : "arrow.down.to.line")
                }
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .labelStyle(.titleAndIcon)
            }
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, Self.stripeWidth)
        .background(alignment: .leading) { TierStripe(card: card) }
        .background(level.role)
        .clipShape(shape)
        .overlay {
            if ringWidth > 0 {
                shape.strokeBorder(card.tierRole, lineWidth: ringWidth)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var level: SurfaceLevel { emphasis == .focused ? .raised : .surface }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous)
    }

    private var ringWidth: CGFloat {
        switch emphasis {
        case .none: 0
        case .related: 1.5
        case .focused: 2.5
        }
    }
}

/// The tier's colour down the card's leading edge; dashed for an untiered card.
package struct TierStripe: View {
    let card: any CardContent

    package var body: some View {
        if card.isUntiered {
            GeometryReader { proxy in
                Path { path in
                    let x = ItemCard.stripeWidth / 2
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                }
                .stroke(card.tierRole, style: StrokeStyle(lineWidth: ItemCard.stripeWidth, dash: [6, 5]))
            }
            .frame(width: ItemCard.stripeWidth)
        } else {
            Rectangle()
                .fill(card.tierRole)
                .frame(width: ItemCard.stripeWidth)
        }
    }
}

/// "Tier 2" beside a dot of its colour, or "Untiered" beside a dashed circle.
package struct TierTag: View {
    let card: any CardContent

    package var body: some View {
        HStack(spacing: 5) {
            if card.isUntiered {
                Image(systemName: "circle.dashed")
                    .font(.system(size: TypeScale.detail, weight: .bold))
                    .foregroundStyle(card.tierRole)
            } else {
                Circle()
                    .fill(card.tierRole)
                    .frame(width: 9, height: 9)
            }
            Text(card.tierLabel)
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
        }
    }
}

/// A status as its symbol in its colour, then its word. A running item's symbol breathes.
package struct StatusLine: View {
    package init(status: BoardStatus) { self.status = status }

    let status: BoardStatus
    @Environment(\.motionPhase) private var phase

    package var body: some View {
        HStack(spacing: 6) {
            let breath = Motion.breathe(phase, live: status == .running)
            ZStack {
                Circle()
                    .fill(status.role)
                    .opacity(breath.haloOpacity)
                    .scaleEffect(breath.haloScale)
                Image(systemName: status.symbol)
                    .font(.system(size: TypeScale.body + 2, weight: .semibold))
                    .foregroundStyle(status.role)
                    .scaleEffect(breath.scale)
            }
            .frame(width: 17, height: 17)
            Text(status.word)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
        }
    }
}

/// What a view tree has actually drawn (S-163): the rows a list draws at once, by id, and the
/// frames of named parts, so a test can bound how many rows a long queue draws and check that
/// labels and actions never overlap. Nothing records in the apps, where no probe is set.
@MainActor package final class LayoutProbe {
    /// The rows drawn now.
    package private(set) var drawn: Set<String> = []
    /// Every row ever drawn, in order of first drawing.
    package private(set) var seen: [String] = []
    /// Each named part's last frame, in window coordinates.
    package private(set) var frames: [String: CGRect] = [:]
    /// How many copies of each row are drawn now (S-165): two lists of one Board would draw two.
    package private(set) var copies: [String: Int] = [:]
    /// The named parts drawn now (S-165).
    package private(set) var shown: Set<String> = []

    package init() {}

    func appeared(_ id: String) {
        drawn.insert(id)
        copies[id, default: 0] += 1
        if !seen.contains(id) { seen.append(id) }
    }

    func disappeared(_ id: String) {
        copies[id, default: 1] -= 1
        if copies[id] == 0 { drawn.remove(id) }
    }

    func framed(_ name: String, _ frame: CGRect) {
        frames[name] = frame
        shown.insert(name)
    }

    func unframed(_ name: String) { shown.remove(name) }
}

private struct LayoutProbeKey: EnvironmentKey {
    static let defaultValue: LayoutProbe? = nil
}

extension EnvironmentValues {
    /// The probe the views below report to; nil, and so nothing recorded, outside tests.
    package var layoutProbe: LayoutProbe? {
        get { self[LayoutProbeKey.self] }
        set { self[LayoutProbeKey.self] = newValue }
    }
}

private struct RowProbeModifier: ViewModifier {
    let id: String
    @Environment(\.layoutProbe) private var probe

    func body(content: Content) -> some View {
        content
            .onAppear { probe?.appeared(id) }
            .onDisappear { probe?.disappeared(id) }
    }
}

private struct FrameProbeModifier: ViewModifier {
    let name: String
    @Environment(\.layoutProbe) private var probe

    func body(content: Content) -> some View {
        content.background {
            if let probe {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .global)
                    Color.clear
                        .onAppear { probe.framed(name, frame) }
                        .onDisappear { probe.unframed(name) }
                        .onChange(of: frame) { _, frame in probe.framed(name, frame) }
                }
            }
        }
    }
}

extension View {
    /// Reports this row, keyed `id`, to the environment's probe while it is drawn (S-163).
    package func probedRow(_ id: String) -> some View {
        modifier(RowProbeModifier(id: id))
    }

    /// Reports this part's frame, as `name`, to the environment's probe (S-163).
    package func probedFrame(_ name: String) -> some View {
        modifier(FrameProbeModifier(name: name))
    }
}
