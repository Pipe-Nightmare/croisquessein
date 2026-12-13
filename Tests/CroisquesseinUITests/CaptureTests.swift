import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import CroisquesseinUI

/// Mean relative luminance (WCAG) of a bitmap's pixels, and the share of pixels below `threshold`.
private func luminance(of bitmap: CaptureBitmap, threshold: Double) -> (mean: Double, shareBelow: Double) {
    func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    var total = 0.0
    var below = 0
    for y in 0..<bitmap.height {
        for x in 0..<bitmap.width {
            let p = bitmap.rgba(x: x, y: y)
            let l = 0.2126 * linear(p.r) + 0.7152 * linear(p.g) + 0.0722 * linear(p.b)
            total += l
            if l < threshold { below += 1 }
        }
    }
    let count = Double(bitmap.width * bitmap.height)
    return (total / count, Double(below) / count)
}

/// A fresh, empty temporary folder.
private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("croisquessein-capture-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func files(in folder: URL) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
}

private func pixelSize(ofPNG url: URL) throws -> (Int, Int) {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return (image.width, image.height)
}

private let emptyState = Repository.fixture("state/empty.json")

@MainActor @Suite struct CaptureTests {
    /// Middle grey (L* 50). Dark surfaces sit well below it, light ones well above.
    static let luminanceThreshold = 0.18

    @Test func emptyCapturedDarkIsDarkSurfacedAndLightIsLightSurfaced() throws {
        let dark = try #require(Capture.render(view: "empty", snapshot: .empty, appearance: .dark))
        let light = try #require(Capture.render(view: "empty", snapshot: .empty, appearance: .light))
        let darkLuminance = luminance(of: dark, threshold: Self.luminanceThreshold)
        let lightLuminance = luminance(of: light, threshold: Self.luminanceThreshold)
        #expect(darkLuminance.mean < Self.luminanceThreshold, "dark mean \(darkLuminance.mean)")
        #expect(lightLuminance.mean > Self.luminanceThreshold, "light mean \(lightLuminance.mean)")
        // Not half and half: a capture setting only the SwiftUI scheme or only the AppKit
        // appearance draws some surfaces in the other appearance.
        #expect(darkLuminance.shareBelow > 0.95, "dark share below \(darkLuminance.shareBelow)")
        #expect(lightLuminance.shareBelow < 0.05, "light share below \(lightLuminance.shareBelow)")
    }

    @Test func theDefaultCaptureIs1280By800PointsAtScale2() throws {
        let bitmap = try #require(Capture.render(view: "empty", snapshot: .empty, appearance: .light))
        #expect(Renderer.scale == 2)
        #expect(bitmap.width == 2560)
        #expect(bitmap.height == 1600)
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func theWrittenPNGIsTheRequestedSizeTimesTheScale(appearance: CaptureAppearance) throws {
        let out = try temporaryFolder()
        let result = Capture.run(arguments: [
            "--view", "empty", "--state", emptyState.path, "--appearance", appearance.rawValue,
            "--out", out.path, "--size", "640x400",
        ])
        #expect(result.status == 0, "\(result.error)")
        let file = out.appendingPathComponent("empty-\(appearance.rawValue).png")
        #expect(result.written == file)
        #expect(files(in: out) == [file.lastPathComponent])
        let (width, height) = try pixelSize(ofPNG: file)
        #expect(width == 1280)
        #expect(height == 800)
    }

    @Test func anUnknownViewListsTheKnownOnesExitsTwoAndWritesNothing() throws {
        let out = try temporaryFolder().appendingPathComponent("out", isDirectory: true)
        let result = Capture.run(arguments: [
            "--view", "no-such-view", "--state", emptyState.path, "--appearance", "dark", "--out", out.path,
        ])
        #expect(result.status == 2)
        #expect(result.written == nil)
        #expect(result.error.contains("unknown view 'no-such-view'"))
        for name in ViewCatalog.names {
            #expect(result.error.contains("  \(name)\n"), "\(name) not listed in \(result.error)")
        }
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }

    @Test(arguments: [
        (#"{"version": "one"}"#, "field 'version' is not a"),
        ("{}", "field 'version' is missing"),
        (#"{"version": 2}"#, "field 'version' is 2, newer"),
        ("not json", "not a snapshot"),
    ])
    func aStateFileThatFailsToDecodeNamesTheFieldAndWritesNothing(json: String, message: String) throws {
        let folder = try temporaryFolder()
        let state = folder.appendingPathComponent("state.json")
        try Data(json.utf8).write(to: state)
        let out = folder.appendingPathComponent("out", isDirectory: true)
        let result = Capture.run(arguments: [
            "--view", "empty", "--state", state.path, "--appearance", "light", "--out", out.path,
        ])
        #expect(result.status == Capture.Status.badState)
        #expect(result.written == nil)
        #expect(result.error.contains(message), "\(result.error)")
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func theSameStateCapturedTwiceIsPixelIdentical(appearance: CaptureAppearance) throws {
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: emptyState))
        let first = try #require(Capture.render(view: "empty", snapshot: snapshot, appearance: appearance))
        let second = try #require(Capture.render(view: "empty", snapshot: snapshot, appearance: appearance))
        #expect(first == second)
    }

    /// A colour resolved through AppKit while the view is drawn follows the capture's appearance,
    /// not the machine's: the half of the appearance the SwiftUI environment does not reach.
    @Test(arguments: [CaptureAppearance.light, .dark])
    func colorsResolvedThroughAppKitFollowTheCaptureAppearance(appearance: CaptureAppearance) throws {
        struct ResolvesThroughAppKit: View {
            var body: some View {
                Color(cgColor: NSColor.windowBackgroundColor.cgColor)
            }
        }
        let bitmap = try #require(
            Renderer.render(ResolvesThroughAppKit(), size: CGSize(width: 40, height: 40), appearance: appearance))
        let mean = luminance(of: bitmap, threshold: Self.luminanceThreshold).mean
        switch appearance {
        case .dark: #expect(mean < Self.luminanceThreshold, "dark mean \(mean)")
        case .light: #expect(mean > Self.luminanceThreshold, "light mean \(mean)")
        }
    }

    /// The bitmap's first row is the view's top edge, so captures are not upside down.
    @Test func theTopOfTheViewIsTheTopOfTheCapture() throws {
        let view = VStack(spacing: 0) {
            Color.black
            Color.white
        }
        let bitmap = try #require(Renderer.render(view, size: CGSize(width: 40, height: 40), appearance: .light))
        #expect(bitmap.rgba(x: 10, y: 10).r < 0.1)
        #expect(bitmap.rgba(x: 10, y: bitmap.height - 10).r > 0.9)
    }

    @Test(arguments: [
        ([String](), "--view is required"),
        (["--view", "empty", "--state", "s.json", "--appearance", "dusk", "--out", "o"], "--appearance must be"),
        (["--view", "empty", "--state", "s.json", "--appearance", "dark", "--out", "o", "--size", "wide"], "--size"),
        (["--view", "empty", "--frame", "0"], "unknown argument '--frame'"),
        (["--view"], "--view needs a value"),
    ])
    func badArgumentsExitWithUsage(arguments: [String], message: String) {
        let result = Capture.run(arguments: arguments)
        #expect(result.status == Capture.Status.usage)
        #expect(result.error.contains(message), "\(result.error)")
        #expect(result.error.contains(Capture.usage))
    }

    @Test func theEmptyFixtureDecodesToTheEmptySnapshot() throws {
        #expect(try CroisquesseinSnapshot.decode(from: Data(contentsOf: emptyState)) == .empty)
    }

    @Test func everySidebarViewIsInTheCatalog() {
        let names = Set(ViewCatalog.names)
        #expect(ViewCatalog.mainViews.allSatisfy { names.contains($0.name) })
        #expect(Set(ViewCatalog.names).count == ViewCatalog.names.count, "duplicate view names")
    }

    /// The app's window is the main window, not S-01's empty placeholder.
    @Test func theAppShowsTheMainWindow() throws {
        let source = try String(contentsOf: Repository.url("App/Croisquessein/CroisquesseinApp.swift"), encoding: .utf8)
        #expect(source.contains(/MainWindow\(model: menuBar\.window, runControl: menuBar\.runControl[,)]/))
        #expect(!source.contains("EmptyWindow()"))
    }
}
