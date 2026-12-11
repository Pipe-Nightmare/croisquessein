import CroisquesseinKit
import Foundation
import SwiftUI

/// What `croisquessein-dev capture` did: its exit status, what it printed and the file it wrote.
public struct CaptureResult: Equatable, Sendable {
    public let status: Int32
    public let output: String
    public let error: String
    /// The PNG written, or nil when the capture failed and wrote nothing. With `--frames`, the strip.
    public let written: URL?
    /// With `--frames`, one PNG per phase in the order given; otherwise empty.
    public var frames: [URL] = []
}

/// `croisquessein-dev capture`: draws one catalog view from a state file into a PNG, headless.
///
///     capture --view <name> --state <json> --appearance light|dark --out <dir> [--size WxH]
///             [--frames 0,0.25,0.5,0.75,1] [--focus <item>] [--filter run=<run>,item=<item>,account=<account>]
///
/// The PNG is `<dir>/<name>-<appearance>.png`, `--size` points (1280 × 800 unless given) at
/// `Renderer.scale`. With `--frames`, the view is drawn once per phase, with its `motionPhase`
/// set to it, into `<name>-<appearance>-<phase>.png`, and the frames are laid side by side into
/// `<name>-<appearance>-strip.png`, instead. `--focus` draws the item with that id as hovered,
/// since a capture has no pointer; it must name an item in the state file's queue. `--filter`
/// draws the decision log with those filters set (S-36), since a capture has no menus: any of
/// `run`, `item` and `account` (`claude-code` or `codex`), comma-separated. Nothing is written
/// unless the capture succeeds.
@MainActor
public enum Capture {
    /// Exit statuses, following `sysexits.h` where one fits.
    public enum Status {
        public static let success: Int32 = 0
        /// The view name is not in the catalog.
        public static let unknownView: Int32 = 2
        public static let usage: Int32 = 64
        /// The state file did not decode.
        public static let badState: Int32 = 65
        /// The state file could not be read.
        public static let noState: Int32 = 66
        public static let renderFailed: Int32 = 70
        /// The PNG could not be written.
        public static let cannotWrite: Int32 = 73
    }

    public static let usage =
        "usage: croisquessein-dev capture --view <name> --state <json> --appearance light|dark --out <dir> [--size WxH]"
        + " [--frames <phase>,<phase>,...] [--focus <item>] [--filter run=<run>,item=<item>,account=<account>]"

    /// The file a capture of `view` in `appearance` is written to, inside `folder`.
    public static func fileURL(view: String, appearance: CaptureAppearance, in folder: URL) -> URL {
        folder.appendingPathComponent("\(view)-\(appearance.rawValue).png")
    }

    /// The file the frame of `view` at `phase` is written to, inside `folder`: `motion-dark-0.25.png`.
    public static func frameURL(view: String, appearance: CaptureAppearance, phase: Double, in folder: URL) -> URL {
        folder.appendingPathComponent("\(view)-\(appearance.rawValue)-\(phaseLabel(phase)).png")
    }

    /// The file the frame strip of `view` is written to, inside `folder`.
    public static func stripURL(view: String, appearance: CaptureAppearance, in folder: URL) -> URL {
        folder.appendingPathComponent("\(view)-\(appearance.rawValue)-strip.png")
    }

    /// A phase as frame names print it: `0`, `0.25`, `1`, to four decimal places.
    nonisolated public static func phaseLabel(_ phase: Double) -> String {
        var text = String(format: "%.4f", phase)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    /// Draws the catalog view `name` from `snapshot`, its motion at `phase` when one is given,
    /// the item `focus` as hovered and the decision log with `filter` set. Nil when the catalog has
    /// no such view.
    public static func render(
        view name: String, snapshot: CroisquesseinSnapshot, appearance: CaptureAppearance,
        size: CGSize = Renderer.defaultSize, phase: Double? = nil, focus: String? = nil,
        filter: DecisionLogFilter = .none
    ) -> CaptureBitmap? {
        guard let entry = ViewCatalog.entry(named: name) else { return nil }
        let view = entry.makeView(snapshot)
            .environment(\.drawsForCapture, true)
            .environment(\.focusedItem, focus)
            .environment(\.decisionLogFilter, filter)
        guard let phase else { return Renderer.render(view, size: size, appearance: appearance) }
        return Renderer.render(view.environment(\.motionPhase, phase), size: size, appearance: appearance)
    }

    /// Runs the command with the arguments after `capture`.
    public static func run(arguments: [String]) -> CaptureResult {
        let request: Request
        switch Request.parse(arguments) {
        case let .success(parsed): request = parsed
        case let .failure(problem): return failure(Status.usage, "\(problem.message)\n\(usage)")
        }

        guard ViewCatalog.entry(named: request.view) != nil else {
            let known = ViewCatalog.names.map { "  \($0)" }.joined(separator: "\n")
            return failure(Status.unknownView, "unknown view '\(request.view)'; known views:\n\(known)")
        }

        let data: Data
        do {
            data = try Data(contentsOf: request.state)
        } catch {
            return failure(Status.noState, "cannot read state file \(request.state.path): \(error.localizedDescription)")
        }
        let snapshot: CroisquesseinSnapshot
        do {
            snapshot = try CroisquesseinSnapshot.decode(from: data)
        } catch {
            return failure(Status.badState, "state file \(request.state.path): \(error)")
        }
        if let focus = request.focus, !snapshot.queue.items.contains(where: { $0.id == focus }) {
            return failure(Status.usage, "--focus '\(focus)' is not an item in \(request.state.path)")
        }

        if let phases = request.frames {
            return runFrames(request, snapshot: snapshot, phases: phases)
        }

        guard let bitmap = render(view: request.view, snapshot: snapshot, appearance: request.appearance,
                                  size: request.size, focus: request.focus, filter: request.filter),
              let png = bitmap.pngData()
        else {
            return failure(Status.renderFailed, "could not render view '\(request.view)'")
        }

        let file = fileURL(view: request.view, appearance: request.appearance, in: request.out)
        if let problem = write([(file, png)], into: request.out) { return problem }
        return CaptureResult(
            status: Status.success,
            output: "wrote \(file.path) (\(bitmap.width) × \(bitmap.height) pixels)\n",
            error: "", written: file)
    }

    /// Draws one frame per phase and the strip of them all, and writes them only once every one
    /// has rendered.
    private static func runFrames(_ request: Request, snapshot: CroisquesseinSnapshot, phases: [Double])
        -> CaptureResult
    {
        var outputs: [(URL, Data)] = []
        var bitmaps: [CaptureBitmap] = []
        for phase in phases {
            guard let bitmap = render(view: request.view, snapshot: snapshot, appearance: request.appearance,
                                      size: request.size, phase: phase, focus: request.focus,
                                      filter: request.filter),
                  let png = bitmap.pngData()
            else {
                return failure(Status.renderFailed,
                               "could not render view '\(request.view)' at phase \(phaseLabel(phase))")
            }
            bitmaps.append(bitmap)
            outputs.append((frameURL(view: request.view, appearance: request.appearance, phase: phase,
                                     in: request.out), png))
        }
        guard let strip = CaptureBitmap.strip(bitmaps), let stripPNG = strip.pngData() else {
            return failure(Status.renderFailed, "could not lay out the frame strip of '\(request.view)'")
        }

        let frameFiles = outputs.map(\.0)
        let stripFile = stripURL(view: request.view, appearance: request.appearance, in: request.out)
        outputs.append((stripFile, stripPNG))
        if let problem = write(outputs, into: request.out) { return problem }

        let frame = bitmaps[0]
        var lines = frameFiles.map { "wrote \($0.path) (\(frame.width) × \(frame.height) pixels)\n" }
        lines.append("wrote \(stripFile.path) (\(strip.width) × \(strip.height) pixels)\n")
        var result = CaptureResult(status: Status.success, output: lines.joined(), error: "", written: stripFile)
        result.frames = frameFiles
        return result
    }

    /// Writes each PNG, creating `folder` first. A failure result, or nil when all were written.
    private static func write(_ files: [(URL, Data)], into folder: URL) -> CaptureResult? {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return failure(Status.cannotWrite, "cannot write \(folder.path): \(error.localizedDescription)")
        }
        for (file, png) in files {
            do {
                try png.write(to: file, options: .atomic)
            } catch {
                return failure(Status.cannotWrite, "cannot write \(file.path): \(error.localizedDescription)")
            }
        }
        return nil
    }

    private static func failure(_ status: Int32, _ message: String) -> CaptureResult {
        CaptureResult(status: status, output: "", error: "croisquessein-dev capture: \(message)\n", written: nil)
    }
}

/// The parsed arguments of one capture.
struct Request: Equatable {
    var view: String
    var state: URL
    var appearance: CaptureAppearance
    var out: URL
    var size: CGSize
    /// The phases `--frames` asks for, in the order given, or nil for a single capture.
    var frames: [Double]?
    /// The item `--focus` draws as hovered, or nil.
    var focus: String?
    /// The decision log's filters `--filter` sets; none by default.
    var filter: DecisionLogFilter = .none

    struct Problem: Error, Equatable {
        let message: String
    }

    static func parse(_ arguments: [String]) -> Result<Request, Problem> {
        var values: [String: String] = [:]
        var rest = arguments[...]
        let required = ["--view", "--state", "--appearance", "--out"]
        let known = required + ["--size", "--frames", "--focus", "--filter"]
        while let flag = rest.popFirst() {
            guard known.contains(flag) else { return .failure(Problem(message: "unknown argument '\(flag)'")) }
            guard let value = rest.popFirst() else { return .failure(Problem(message: "\(flag) needs a value")) }
            values[flag] = value
        }
        for flag in required where values[flag] == nil {
            return .failure(Problem(message: "\(flag) is required"))
        }
        guard let appearance = CaptureAppearance(rawValue: values["--appearance"]!) else {
            return .failure(Problem(message: "--appearance must be light or dark"))
        }
        var size = Renderer.defaultSize
        if let text = values["--size"] {
            let parts = text.split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]),
                  (1...8192).contains(width), (1...8192).contains(height)
            else {
                return .failure(Problem(message: "--size must be WIDTHxHEIGHT in points, e.g. 1280x800"))
            }
            size = CGSize(width: width, height: height)
        }
        var frames: [Double]?
        if let text = values["--frames"] {
            guard let phases = parseFrames(text) else {
                return .failure(Problem(
                    message: "--frames must be distinct phases from 0 to 1, comma-separated, e.g. 0,0.25,0.5,0.75,1"))
            }
            frames = phases
        }
        var focus: String?
        if let text = values["--focus"] {
            let id = text.trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty else { return .failure(Problem(message: "--focus needs an item id")) }
            focus = id
        }
        var filter = DecisionLogFilter.none
        if let text = values["--filter"] {
            guard let parsed = parseFilter(text) else {
                return .failure(Problem(
                    message: "--filter must be run=<run>, item=<item> or account=claude-code|codex, comma-separated"))
            }
            filter = parsed
        }
        return .success(Request(
            view: values["--view"]!,
            state: URL(fileURLWithPath: values["--state"]!),
            appearance: appearance,
            out: URL(fileURLWithPath: values["--out"]!, isDirectory: true),
            size: size,
            frames: frames,
            focus: focus,
            filter: filter))
    }

    /// The filters in `text`: `key=value` pairs, comma-separated, each key once. Nil when any part
    /// is not one, names another key, or names an account that is not a provider.
    static func parseFilter(_ text: String) -> DecisionLogFilter? {
        var filter = DecisionLogFilter.none
        var seen: Set<String> = []
        for part in text.split(separator: ",", omittingEmptySubsequences: false) {
            let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { return nil }
            let key = pair[0].trimmingCharacters(in: .whitespaces)
            let value = pair[1].trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, seen.insert(key).inserted else { return nil }
            switch key {
            case "run": filter.run = value
            case "item": filter.item = value
            case "account":
                guard let provider = Provider(rawValue: value) else { return nil }
                filter.account = provider
            default: return nil
            }
        }
        return filter
    }

    /// The phases in `text`: comma-separated numbers from 0 to 1, no two with the same frame
    /// name. Nil when any part is not one.
    static func parseFrames(_ text: String) -> [Double]? {
        var phases: [Double] = []
        for part in text.split(separator: ",", omittingEmptySubsequences: false) {
            guard let phase = Double(part.trimmingCharacters(in: .whitespaces)), phase.isFinite,
                  (0...1).contains(phase),
                  !phases.contains(where: { Capture.phaseLabel($0) == Capture.phaseLabel(phase) })
            else { return nil }
            phases.append(phase)
        }
        return phases
    }
}

private struct FocusedItemKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct DrawsForCaptureKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The item a capture draws as hovered (`capture --focus`), since a capture has no pointer.
    /// Nil in the window, where the pointer decides.
    public var focusedItem: String? {
        get { self[FocusedItemKey.self] }
        set { self[FocusedItemKey.self] = newValue }
    }

    /// True while `Capture` draws a view. `ImageRenderer` draws AppKit-backed views blank, so a
    /// view that scrolls in the window lays its content out in plain stacks when this is set.
    public var drawsForCapture: Bool {
        get { self[DrawsForCaptureKey.self] }
        set { self[DrawsForCaptureKey.self] = newValue }
    }
}
