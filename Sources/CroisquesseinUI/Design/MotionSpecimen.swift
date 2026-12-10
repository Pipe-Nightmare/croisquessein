import SwiftUI

/// The three motions at one phase: `capture --view motion --frames 0,0.25,0.5,0.75,1`.
///
/// A live session mark breathes beside a stopped one that keeps still, a hand-off token travels
/// from the Claude Code swatch to the Codex one, and a card lands in its place. Every value comes
/// from `Motion` at the environment's `motionPhase`, so a frame strip shows the curves exactly.
/// Laid out in plain stacks and shapes, so `ImageRenderer` draws all of it.
public struct MotionSpecimen: View {
    @Environment(\.motionPhase) private var phase
    public init() {}
    public var body: some View {
        VStack(alignment: .leading, spacing: Surfaces.gap) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(DesignStrings.string("motion.title"))
                        .typeStyle(.title)
                        .foregroundStyle(Palette.textPrimary)
                    Text(DesignStrings.string("motion.subtitle"))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Text(verbatim: "\(DesignStrings.string("motion.phase")) \(Capture.phaseLabel(phase))")
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
            }
            MotionCard(key: "motion.breathe") { BreatheStage(phase: phase) }
            MotionCard(key: "motion.travel") { TravelStage(phase: phase) }
            MotionCard(key: "motion.land") { LandStage(phase: phase) }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }
}

/// One motion's card: its name and what it means on the left, its stage filling the rest.
private struct MotionCard<Stage: View>: View {
    let key: String
    @ViewBuilder let stage: Stage
    var body: some View {
        HStack(alignment: .center, spacing: Surfaces.gap) {
            VStack(alignment: .leading, spacing: 6) {
                Text(DesignStrings.string(key))
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                Text(DesignStrings.string("\(key).meaning"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 260, alignment: .leading)
            stage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .surface(.surface)
    }
}

/// A session mark: a dot in the running hue, breathing while its session is live.
struct SessionMark: View {
    static let diameter: CGFloat = 30
    let breath: Motion.Breath
    var body: some View {
        ZStack {
            Circle()
                .fill(StatusRole.running.role)
                .opacity(breath.haloOpacity)
                .frame(width: Self.diameter * breath.haloScale, height: Self.diameter * breath.haloScale)
            Circle()
                .fill(StatusRole.running.role)
                .frame(width: Self.diameter * breath.scale, height: Self.diameter * breath.scale)
        }
        .frame(width: Self.diameter * Motion.haloPeakScale, height: Self.diameter * Motion.haloPeakScale)
    }
}

private struct BreatheStage: View {
    let phase: Double
    var body: some View {
        HStack(spacing: 96) {
            labelled("motion.breathe.live") { SessionMark(breath: Motion.breathe(phase)) }
            labelled("motion.breathe.stopped") { SessionMark(breath: Motion.breathe(phase, live: false)) }
        }
    }

    private func labelled(_ key: String, @ViewBuilder mark: () -> some View) -> some View {
        VStack(spacing: 10) {
            mark()
            Text(DesignStrings.string(key))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
        }
    }
}

/// An account swatch a token leaves or reaches: the account's hue, with its name.
private struct AccountSwatch: View {
    static let size = CGSize(width: 150, height: 64)
    let name: String
    let role: PaletteRole
    var body: some View {
        RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous)
            .fill(role)
            .overlay(alignment: .bottomLeading) {
                Text(verbatim: name)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.surface)
                    .padding(10)
            }
            .frame(width: Self.size.width, height: Self.size.height)
    }
}

private struct TravelStage: View {
    static let tokenDiameter: CGFloat = 22
    let phase: Double
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let swatch = AccountSwatch.size
            let y = size.height - swatch.height / 2 - 6
            let sourceCentre = CGPoint(x: swatch.width / 2 + 24, y: y)
            let destinationCentre = CGPoint(x: size.width - swatch.width / 2 - 24, y: y)
            // Anchors sit on each swatch's top edge, where a token leaves and arrives.
            let path = Motion.TravelPath(
                from: CGPoint(x: sourceCentre.x, y: y - swatch.height / 2),
                to: CGPoint(x: destinationCentre.x, y: y - swatch.height / 2))
            ZStack {
                path.path
                    .stroke(Palette.textSecondary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [4, 6]))
                AccountSwatch(name: "Claude Code", role: Palette.accountClaudeCode)
                    .position(sourceCentre)
                AccountSwatch(name: "Codex", role: Palette.accountCodex)
                    .position(destinationCentre)
                Circle()
                    .fill(Palette.tier2)
                    .frame(width: Self.tokenDiameter, height: Self.tokenDiameter)
                    .position(path.position(at: phase))
            }
        }
    }
}

struct LandStage: View {
    static let card = CGSize(width: 220, height: 52)

    /// How far above its place the card starts, in points.
    static let drop: Double = 70
    let phase: Double
    var body: some View {
        GeometryReader { geometry in
            let place = CGPoint(x: geometry.size.width / 2, y: geometry.size.height - Self.card.height / 2 - 6)
            ZStack {
                RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous)
                    .strokeBorder(StatusRole.landed.role, style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                    .frame(width: Self.card.width + 12, height: Self.card.height + 12)
                    .position(place)
                LandingCard()
                    .frame(width: Self.card.width, height: Self.card.height)
                    .position(x: place.x, y: place.y - Motion.landingOffset(phase, from: Self.drop))
            }
        }
    }
}

/// A board card as the landing moves it: the tier stripe, the item and its landed status.
private struct LandingCard: View {
    var body: some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(Palette.tier3)
                .frame(width: 8)
            Text(verbatim: "S-05")
                .typeStyle(.detail)
                .foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 0)
            Image(systemName: StatusRole.landed.symbol)
                .font(.system(size: TypeScale.body + 3, weight: .semibold))
                .foregroundStyle(StatusRole.landed.role)
            Text(StatusRole.landed.word)
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .padding(.trailing, 12)
        }
        .background(Palette.raised)
        .clipShape(RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
    }
}
