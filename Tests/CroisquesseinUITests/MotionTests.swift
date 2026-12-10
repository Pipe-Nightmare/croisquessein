import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import ImageIO
import SwiftUI
import Testing

@testable import CroisquesseinUI

/// Phases 0 to 1 in steps of 0.001.
private let samples = (0...1000).map { Double($0) / 1000 }

/// Where the pixels of one exact colour (within one level per channel) sit in a bitmap.
private struct ColourSpot {
    var xs: [Int] = []
    var ys: [Int] = []
    var count: Int { xs.count }
    var meanX: Double { Double(xs.reduce(0, +)) / Double(max(count, 1)) }
    var meanY: Double { Double(ys.reduce(0, +)) / Double(max(count, 1)) }

    init(_ colour: HexColor, in bitmap: CaptureBitmap) {
        let (r, g, b) = (Int(colour.red), Int(colour.green), Int(colour.blue))
        var i = 0
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                let p = bitmap.pixels
                if p[i + 3] == 255, abs(Int(p[i]) - r) <= 1, abs(Int(p[i + 1]) - g) <= 1, abs(Int(p[i + 2]) - b) <= 1 {
                    xs.append(x)
                    ys.append(y)
                }
                i += 4
            }
        }
    }

    /// The pixel counts left and right of the middle of the colour's horizontal extent.
    var countsLeftAndRight: (left: Int, right: Int) {
        guard let low = xs.min(), let high = xs.max() else { return (0, 0) }
        let middle = (low + high) / 2
        let left = xs.filter { $0 < middle }.count
        return (left, count - left)
    }
}

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("croisquessein-motion-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func pixelSize(ofPNG url: URL) throws -> (Int, Int) {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return (image.width, image.height)
}

private let emptyState = Repository.fixture("state/empty.json")

@Suite struct MotionTests {
    // MARK: Breathe

    @Test func aBreathLoopsSeamlesslyAndPeaksBetweenItsEnds() {
        #expect(Motion.breathe(0) == Motion.breathe(1))
        let rest = Motion.breathe(0)
        let peak = Motion.breathe(0.5)
        #expect(peak.scale > rest.scale)
        #expect(peak.haloScale > rest.haloScale)
        #expect(peak.haloOpacity > rest.haloOpacity)
        for phase in samples {
            let breath = Motion.breathe(phase)
            #expect(breath.scale <= peak.scale && breath.scale >= rest.scale, "scale at \(phase)")
        }
        // Fuller on the way to the peak, emptier after it.
        #expect(Motion.breathe(0.25).scale > rest.scale && Motion.breathe(0.25).scale < peak.scale)
        #expect(abs(Motion.breathe(0.25).scale - Motion.breathe(0.75).scale) < 1e-12)
        // A breath loops: phase 1.25 is phase 0.25.
        #expect(abs(Motion.breathe(1.25).scale - Motion.breathe(0.25).scale) < 1e-12)
    }

    @Test(arguments: [0, 0.001, 0.25, 0.5, 0.75, 0.999, 1, -0.4, 3.5, .infinity, .nan])
    func aStoppedSessionDoesNotBreatheAtAnyPhase(phase: Double) {
        #expect(Motion.breathe(phase, live: false) == .still)
        #expect(Motion.Breath.still.scale == 1)
        #expect(Motion.Breath.still.haloOpacity == 0)
    }

    @Test func aLiveMarkAtRestStillShowsItsHalo() {
        // A live session at the bottom of a breath is not mistaken for a stopped one.
        #expect(Motion.breathe(0) != .still)
        #expect(Motion.breathe(0).haloOpacity > 0)
    }

    // MARK: Travel

    @Test(arguments: [
        (CGPoint(x: 40, y: 100), CGPoint(x: 600, y: 100)),
        (CGPoint(x: 600, y: 80), CGPoint(x: 40, y: 120)),
    ])
    func travelStartsAtTheSourceEndsAtTheDestinationAndMovesOneWay(source: CGPoint, destination: CGPoint) {
        let path = Motion.TravelPath(from: source, to: destination)
        #expect(path.position(at: 0) == source)
        #expect(path.position(at: 1) == destination)
        let direction: CGFloat = destination.x > source.x ? 1 : -1
        var previousProgress = -1.0
        var previousX = -CGFloat.infinity
        for phase in samples {
            let progress = Motion.travel(phase)
            #expect(progress >= previousProgress, "progress went back at \(phase)")
            let x = path.position(at: phase).x * direction
            #expect(x >= previousX, "x went back at \(phase)")
            previousProgress = progress
            previousX = x
        }
        #expect(Motion.travel(0) == 0)
        #expect(Motion.travel(1) == 1)
    }

    @Test func travelBowsAwayFromTheStraightLine() {
        let path = Motion.TravelPath(from: CGPoint(x: 0, y: 100), to: CGPoint(x: 500, y: 100))
        // Screen y grows downwards: a left-to-right hand-off arcs upwards.
        #expect(path.position(at: 0.5).y < 100)
    }

    @Test(arguments: [1.0001, 1.5, 7, .infinity])
    func travelNeverLoopsPastItsDestination(phase: Double) {
        let path = Motion.TravelPath(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 300, y: 10))
        #expect(path.position(at: phase) == path.destination)
        #expect(path.position(at: -phase) == path.source)
    }

    // MARK: Land

    @Test func aLandingRestsAtItsFinalValueAfterOvershootingExactlyOnce() {
        #expect(Motion.land(0) == 0)
        #expect(Motion.land(1) == 1)
        var crossings = 0
        var previous = Motion.land(0)
        var peak = previous
        for phase in samples.dropFirst() {
            let value = Motion.land(phase)
            if previous <= 1, value > 1 { crossings += 1 }
            if previous > 1, value < 1 - 1e-12 { crossings += 1 }
            peak = max(peak, value)
            previous = value
        }
        #expect(crossings == 1, "passes its place \(crossings) times")
        #expect(peak > 1, "never overshoots")
        #expect(peak < 1.15, "overshoot \(peak) is not small")
        #expect(Motion.land(1.5) == 1)
        #expect(Motion.land(-1) == 0)
    }

    @Test func theLandingOffsetStartsAtItsDistanceAndEndsAtZero() {
        #expect(Motion.landingOffset(0, from: 70) == 70)
        #expect(Motion.landingOffset(1, from: 70) == 0)
        #expect(Motion.landingOffset(0.6, from: 70) < 0, "past its place during the overshoot")
    }

    // MARK: From a clock to a phase

    @Test func aClockGivesALoopingPhaseForABreathAndAOneOffPhaseForTheOthers() {
        #expect(Motion.loopPhase(elapsed: 0, period: Motion.breathPeriod) == 0)
        #expect(Motion.loopPhase(elapsed: Motion.breathPeriod * 2.25, period: Motion.breathPeriod) == 0.25)
        #expect(Motion.oncePhase(elapsed: Motion.travelDuration / 2, duration: Motion.travelDuration) == 0.5)
        #expect(Motion.oncePhase(elapsed: Motion.landDuration * 3, duration: Motion.landDuration) == 1)
        #expect(Motion.oncePhase(elapsed: -1, duration: Motion.landDuration) == 0)
    }

    // MARK: --frames

    @MainActor @Test func framesWithFivePhasesWriteFiveFramesAndOneStripFiveFramesWide() throws {
        let out = try temporaryFolder()
        let result = Capture.run(arguments: [
            "--view", "motion", "--state", emptyState.path, "--appearance", "dark", "--out", out.path,
            "--size", "640x400", "--frames", "0,0.25,0.5,0.75,1",
        ])
        #expect(result.status == 0, "\(result.error)")
        let names = ["0", "0.25", "0.5", "0.75", "1"].map { "motion-dark-\($0).png" }
        #expect(result.frames.map(\.lastPathComponent) == names)
        #expect(result.written?.lastPathComponent == "motion-dark-strip.png")
        let written = try FileManager.default.contentsOfDirectory(atPath: out.path).sorted()
        #expect(written == (names + ["motion-dark-strip.png"]).sorted())
        for frame in result.frames {
            let (width, height) = try pixelSize(ofPNG: frame)
            #expect(width == 1280 && height == 800, "\(frame.lastPathComponent)")
        }
        let (width, height) = try pixelSize(ofPNG: out.appendingPathComponent("motion-dark-strip.png"))
        #expect(width == 5 * 1280)
        #expect(height == 800)
    }

    @Test func aStripLaysItsFramesSideBySide() throws {
        let red = CaptureBitmap(width: 2, height: 2, pixels: [UInt8](repeating: 0, count: 16).enumerated()
            .map { $0.offset % 4 == 0 || $0.offset % 4 == 3 ? 255 : 0 })
        let blue = CaptureBitmap(width: 1, height: 2, pixels: [0, 0, 255, 255, 0, 0, 255, 255])
        let strip = try #require(CaptureBitmap.strip([red, blue, red]))
        #expect(strip.width == 5)
        #expect(strip.height == 2)
        for y in 0..<2 {
            #expect(strip.rgba(x: 1, y: y).r == 1)
            #expect(strip.rgba(x: 2, y: y).b == 1)
            #expect(strip.rgba(x: 3, y: y).r == 1)
        }
        #expect(CaptureBitmap.strip([]) == nil)
        #expect(CaptureBitmap.strip([red, CaptureBitmap(width: 1, height: 1, pixels: [0, 0, 0, 255])]) == nil)
    }

    @MainActor @Test(arguments: ["", "0,", "0,2", "-0.1", "0,0.5,0", "half", "0,nan"])
    func badFramesExitWithUsageAndWriteNothing(frames: String) throws {
        let out = try temporaryFolder().appendingPathComponent("out", isDirectory: true)
        let result = Capture.run(arguments: [
            "--view", "motion", "--state", emptyState.path, "--appearance", "light", "--out", out.path,
            "--frames", frames,
        ])
        #expect(result.status == Capture.Status.usage)
        #expect(result.error.contains("--frames must be"), "\(result.error)")
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }

    @Test(arguments: [(0.0, "0"), (0.25, "0.25"), (0.5, "0.5"), (1.0, "1"), (1.0 / 3, "0.3333")])
    func aFrameIsNamedByItsPhase(phase: Double, label: String) {
        #expect(Capture.phaseLabel(phase) == label)
    }

    // MARK: The specimen draws the curves

    /// The motion specimen at each phase moves exactly as `Motion` says: the live mark breathes
    /// and the stopped one keeps still, the token travels from Claude Code to Codex, and the card
    /// drops into its place, passes it once and settles.
    @MainActor @Test(arguments: [CaptureAppearance.light, .dark])
    func theMotionSpecimenFramesMoveAsTheMotionsSay(appearance: CaptureAppearance) throws {
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let phases = [0, 0.25, 0.5, 0.75, 1.0]
        let frames = try phases.map {
            try #require(Capture.render(view: "motion", snapshot: .empty, appearance: appearance, phase: $0))
        }
        let marks = frames.map { ColourSpot(StatusRole.running.role.value(in: scheme), in: $0).countsLeftAndRight }
        let tokens = frames.map { ColourSpot(Palette.tier2.value(in: scheme), in: $0) }
        let cards = frames.map { ColourSpot(Palette.tier3.value(in: scheme), in: $0) }

        // Breathe: the live mark (left) is the same at 0 and 1 and fullest at 0.5; the stopped
        // mark (right) never changes.
        #expect(marks[0].left > 0 && marks[0].right > 0)
        #expect(marks[0].left == marks[4].left)
        #expect(Double(marks[2].left) > Double(marks[0].left) * 1.1, "\(marks.map(\.left))")
        #expect(marks[1].left > marks[0].left && marks[1].left < marks[2].left)
        #expect(Set(marks.map(\.right)).count == 1, "stopped mark changed: \(marks.map(\.right))")

        // Travel: the token moves one way, from the left swatch to the right one.
        #expect(tokens.allSatisfy { $0.count > 0 })
        for (before, after) in zip(tokens, tokens.dropFirst()) {
            #expect(after.meanX > before.meanX, "token went back")
        }
        #expect(tokens[4].meanX - tokens[0].meanX > Double(frames[0].width) / 3)

        // Land: above its place at the start, below it during the overshoot, in it at rest.
        let rest = cards[4].meanY
        let drop = LandStage.drop * Double(Renderer.scale)
        #expect(abs(cards[0].meanY - (rest - drop)) < 2, "start \(cards[0].meanY), rest \(rest)")
        #expect(cards[1].meanY < rest)
        #expect(cards[2].meanY > rest + 4, "no overshoot at 0.5: \(cards[2].meanY) vs \(rest)")
        #expect(cards[3].meanY > rest)
    }

    @MainActor @Test func aPlainCaptureDrawsEveryMotionAtRest() throws {
        let plain = try #require(Capture.render(view: "motion", snapshot: .empty, appearance: .light))
        let atRest = try #require(Capture.render(view: "motion", snapshot: .empty, appearance: .light, phase: 1))
        #expect(plain == atRest)
    }
}
