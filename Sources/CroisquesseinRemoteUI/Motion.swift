import CoreGraphics
import SwiftUI

/// Croisquessein's three motions, each a pure function of a phase from 0 to 1.
///
/// A live session **breathes**, a hand-off **travels** from one account to the next, and a
/// landing **lands**. Nothing else moves. A view never animates on its own clock: it takes a
/// phase, asks `Motion` for the values at that phase (a scale, an opacity, a point on a path, a
/// settling offset) and draws them. A capture pins any phase (`--frames`), and a test checks a
/// curve without waiting for it. `docs/DESIGN.md` lists every constant here.
public enum Motion {
    // MARK: Durations, in seconds. No test measures them in real time.
    /// One breath: out and back in. Slow enough to read as calm, never as an alert.
    public static let breathPeriod: Double = 4

    /// A hand-off token's flight from one account's anchor to the other's.
    public static let travelDuration: Double = 1.2

    /// A card settling into its landed place, overshoot included.
    public static let landDuration: Double = 0.9

    // MARK: Shape constants
    /// How much a live mark grows at the top of a breath: 1 + this.
    public static let breathGrowth: Double = 0.08

    /// The halo around a live mark: its scale at rest and at the top of a breath.
    public static let haloRestScale: Double = 1.3
    public static let haloPeakScale: Double = 1.9

    /// The halo's opacity at rest and at the top of a breath.
    public static let haloRestOpacity: Double = 0.18
    public static let haloPeakOpacity: Double = 0.42

    /// How far a travel path bows away from the straight line between its anchors, as a share of
    /// the distance between them, so the token reads as thrown rather than slid.
    public static let travelLift: Double = 0.22

    /// The landing's overshoot strength (the "back" easing constant). 1.70158 overshoots by
    /// about 10% of the drop, once, at a phase near 0.6.
    public static let landOvershoot: Double = 1.70158

    // MARK: Breathe
    /// What a session mark draws at one phase of a breath.
    public struct Breath: Equatable, Sendable {
        /// The mark's own scale.
        public let scale: Double

        /// The halo's scale relative to the mark. 1 with no halo.
        public let haloScale: Double

        /// The halo's opacity. 0 when the session is not live.
        public let haloOpacity: Double

        /// A mark that does not breathe: its session is not live.
        public static let still = Breath(scale: 1, haloScale: 1, haloOpacity: 0)
    }

    /// The breath at `phase`: a seamless loop, at rest at 0 and 1 and fullest at 0.5.
    ///
    /// A session that is not `live` gets `Breath.still` at every phase, so a still mark always
    /// means a still session. Phases outside 0…1 wrap, because a breath loops.
    public static func breathe(_ phase: Double, live: Bool = true) -> Breath {
        guard live, phase.isFinite else { return .still }
        let wrapped = phase - phase.rounded(.down)
        // 0 at rest, 1 at the top of the breath; smooth at the loop's seam.
        let depth = (1 - cos(2 * Double.pi * wrapped)) / 2
        return Breath(
            scale: 1 + breathGrowth * depth,
            haloScale: haloRestScale + (haloPeakScale - haloRestScale) * depth,
            haloOpacity: haloRestOpacity + (haloPeakOpacity - haloRestOpacity) * depth)
    }

    // MARK: Travel
    /// How far along its path a hand-off token is at `phase`: 0 at the source, 1 at the
    /// destination, easing out of the source and into the destination.
    ///
    /// Never decreases and never loops: phases below 0 stay at the source, above 1 at the
    /// destination.
    public static func travel(_ phase: Double) -> Double {
        let p = clamp(phase)
        return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
    }

    /// The curve a hand-off token follows from one card's anchor to another's.
    public struct TravelPath: Equatable, Sendable {
        public let source: CGPoint
        public let destination: CGPoint

        /// The curve's control point: above the midpoint by `Motion.travelLift` of the distance.
        public let control: CGPoint
        public init(from source: CGPoint, to destination: CGPoint) {
            self.source = source
            self.destination = destination
            let dx = destination.x - source.x, dy = destination.y - source.y
            let length = (dx * dx + dy * dy).squareRoot()
            // Bow to the left of the direction of travel: upwards (screen y up is negative) for a
            // left-to-right hand-off.
            let normal = length > 0 ? CGPoint(x: dy / length, y: -dx / length) : .zero
            let lift = CGFloat(Motion.travelLift) * length
            control = CGPoint(
                x: (source.x + destination.x) / 2 + normal.x * lift,
                y: (source.y + destination.y) / 2 + normal.y * lift)
        }

        /// The point `progress` of the way along the curve, 0 to 1.
        public func point(at progress: Double) -> CGPoint {
            let t = CGFloat(Motion.clamp(progress)), u = 1 - t
            return CGPoint(
                x: u * u * source.x + 2 * u * t * control.x + t * t * destination.x,
                y: u * u * source.y + 2 * u * t * control.y + t * t * destination.y)
        }

        /// Where the token is at `phase` of its travel.
        public func position(at phase: Double) -> CGPoint {
            point(at: Motion.travel(phase))
        }

        /// The whole curve, for drawing its track.
        public var path: Path {
            var path = Path()
            path.move(to: source)
            path.addQuadCurve(to: destination, control: control)
            return path
        }
    }

    // MARK: Land
    /// How settled a landing card is at `phase`: 0 where it starts, 1 in its landed place.
    ///
    /// It passes its place once, by about 10%, comes back and rests at exactly 1. Phases below 0
    /// stay at the start, above 1 at rest: a landing happens once.
    public static func land(_ phase: Double) -> Double {
        let clamped = clamp(phase)
        // Exact at both ends, where the polynomial's rounding would leave a trace.
        if clamped == 0 { return 0 }
        if clamped == 1 { return 1 }
        let p = clamped - 1
        let c1 = landOvershoot, c3 = landOvershoot + 1
        return 1 + c3 * p * p * p + c1 * p * p
    }

    /// The card's offset from its landed place, in points, at `phase` of a landing that starts
    /// `distance` points away: `distance` at 0, 0 at rest, past 0 during the overshoot.
    public static func landingOffset(_ phase: Double, from distance: Double) -> Double {
        (1 - land(phase)) * distance
    }

    // MARK: From a clock to a phase
    /// The phase of a looping motion (a breath) `elapsed` seconds after it started.
    public static func loopPhase(elapsed: Double, period: Double) -> Double {
        guard period > 0, elapsed.isFinite else { return 0 }
        let cycles = elapsed / period
        return cycles - cycles.rounded(.down)
    }

    /// The phase of a one-off motion (travel, land) `elapsed` seconds after it started: 1, and
    /// staying 1, once `duration` has passed.
    public static func oncePhase(elapsed: Double, duration: Double) -> Double {
        guard duration > 0 else { return 1 }
        return clamp(elapsed / duration)
    }

    package static func clamp(_ phase: Double) -> Double {
        guard phase.isFinite else { return phase > 0 ? 1 : 0 }
        return min(max(phase, 0), 1)
    }
}

private struct MotionPhaseKey: EnvironmentKey {
    static let defaultValue: Double = 1
}

extension EnvironmentValues {
    /// The phase, 0 to 1, a view built for capture draws its motion at. `capture --frames` sets
    /// it once per frame; a plain capture leaves it at 1, every motion at rest.
    public var motionPhase: Double {
        get { self[MotionPhaseKey.self] }
        set { self[MotionPhaseKey.self] = newValue }
    }
}
