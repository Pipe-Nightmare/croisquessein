import SwiftUI

/// Where one dependency line runs between two cards: a curve from the side of the item waited on
/// to the side of the item that waits, ending in an arrowhead.
public struct DependencyRoute: Equatable, Sendable {
    public let start: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let end: CGPoint

    /// How far a line between two cards in one column bows out past their left edges.
    public static let sameColumnBow: CGFloat = 11
    /// The arrowhead's length and half its width, in points.
    public static let arrowLength: CGFloat = 9
    public static let arrowHalfWidth: CGFloat = 5

    /// The route from the card in `from` (waited on) to the card in `to` (waiting).
    ///
    /// Cards in different columns join facing edges at their middles, leaving and arriving level.
    /// Cards in one column join their left edges, bowing out into the gap beside the column, so
    /// the line never crosses the cards between them.
    public init(from: CGRect, to: CGRect) {
        if to.minX >= from.maxX {
            start = CGPoint(x: from.maxX, y: from.midY)
            end = CGPoint(x: to.minX, y: to.midY)
        } else if to.maxX <= from.minX {
            start = CGPoint(x: from.minX, y: from.midY)
            end = CGPoint(x: to.maxX, y: to.midY)
        } else {
            start = CGPoint(x: from.minX, y: from.midY)
            end = CGPoint(x: to.minX, y: to.midY)
            // A cubic with both controls this far out reaches three quarters of the way: the bow.
            let x = min(from.minX, to.minX) - Self.sameColumnBow * 4 / 3
            control1 = CGPoint(x: x, y: start.y)
            control2 = CGPoint(x: x, y: end.y)
            return
        }
        let half = (end.x - start.x) / 2
        control1 = CGPoint(x: start.x + half, y: start.y)
        control2 = CGPoint(x: end.x - half, y: end.y)
    }

    /// The curve, without its arrowhead.
    public var path: Path {
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: control1, control2: control2)
        return path
    }

    /// The direction the line arrives in at `end`, as a unit vector.
    public var arrival: CGVector {
        let dx = end.x - control2.x, dy = end.y - control2.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return CGVector(dx: 1, dy: 0) }
        return CGVector(dx: dx / length, dy: dy / length)
    }

    /// A filled triangle whose tip is `end`, pointing the way the line arrives.
    public var arrowhead: Path {
        let direction = arrival
        let base = CGPoint(x: end.x - direction.dx * Self.arrowLength, y: end.y - direction.dy * Self.arrowLength)
        let normal = CGVector(dx: -direction.dy, dy: direction.dx)
        var path = Path()
        path.move(to: end)
        path.addLine(to: CGPoint(x: base.x + normal.dx * Self.arrowHalfWidth, y: base.y + normal.dy * Self.arrowHalfWidth))
        path.addLine(to: CGPoint(x: base.x - normal.dx * Self.arrowHalfWidth, y: base.y - normal.dy * Self.arrowHalfWidth))
        path.closeSubpath()
        return path
    }
}

/// Each card's bounds, collected so the lines can find their ends.
struct CardBoundsKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The focused item's lines, drawn beneath the cards in the focused card's colour. Nothing is drawn
/// without focus, so the board stays calm.
struct DependencyLines: View {
    let lines: [DependencyLine]
    let frames: [String: CGRect]
    let role: PaletteRole

    static let lineWidth: CGFloat = 2.5
    static let startDot: CGFloat = 7

    var body: some View {
        ZStack {
            ForEach(lines, id: \.self) { line in
                if let from = frames[line.from], let to = frames[line.to] {
                    let route = DependencyRoute(from: from, to: to)
                    route.path.stroke(role, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                    route.arrowhead.fill(role)
                    Circle()
                        .fill(role)
                        .frame(width: Self.startDot, height: Self.startDot)
                        .position(route.start)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
