import CroisquesseinKit
import Foundation
import SwiftUI

/// What `croisquessein-dev capture` did: its exit status, what it printed and the file it wrote.
public struct CaptureResult: Equatable, Sendable {
    public let status: Int32
    public let output: String
    public let error: String
    /// The PNG written, or nil when the capture failed and wrote nothing.
    public let written: URL?
}

/// `croisquessein-dev capture`: draws one catalog view from a state file into a PNG, headless.
///
///     capture --view <name> --state <json> --appearance light|dark --out <dir> [--size WxH]
///
/// The PNG is `<dir>/<name>-<appearance>.png`, `--size` points (1280 × 800 unless given) at
/// `Renderer.scale`. Nothing is written unless the capture succeeds.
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

    /// The file a capture of `view` in `appearance` is written to, inside `folder`.
    public static func fileURL(view: String, appearance: CaptureAppearance, in folder: URL) -> URL {
        folder.appendingPathComponent("\(view)-\(appearance.rawValue).png")
    }

    /// Draws the catalog view `name` from `snapshot`. Nil when the catalog has no such view.
    public static func render(
        view name: String, snapshot: CroisquesseinSnapshot, appearance: CaptureAppearance,
        size: CGSize = Renderer.defaultSize
    ) -> CaptureBitmap? {
        guard let entry = ViewCatalog.entry(named: name) else { return nil }
        return Renderer.render(entry.makeView(snapshot), size: size, appearance: appearance)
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

        guard let bitmap = render(view: request.view, snapshot: snapshot, appearance: request.appearance,
                                  size: request.size),
              let png = bitmap.pngData()
        else {
            return failure(Status.renderFailed, "could not render view '\(request.view)'")
        }

        let file = fileURL(view: request.view, appearance: request.appearance, in: request.out)
        do {
            try FileManager.default.createDirectory(at: request.out, withIntermediateDirectories: true)
            try png.write(to: file, options: .atomic)
        } catch {
            return failure(Status.cannotWrite, "cannot write \(file.path): \(error.localizedDescription)")
        }
        return CaptureResult(
            status: Status.success,
            output: "wrote \(file.path) (\(bitmap.width) × \(bitmap.height) pixels)\n",
            error: "", written: file)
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

    struct Problem: Error, Equatable {
        let message: String
    }

    static func parse(_ arguments: [String]) -> Result<Request, Problem> {
        var values: [String: String] = [:]
        var rest = arguments[...]
        let known = ["--view", "--state", "--appearance", "--out", "--size"]
        while let flag = rest.popFirst() {
            guard known.contains(flag) else { return .failure(Problem(message: "unknown argument '\(flag)'")) }
            guard let value = rest.popFirst() else { return .failure(Problem(message: "\(flag) needs a value")) }
            values[flag] = value
        }
        for flag in known.dropLast() where values[flag] == nil {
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
        return .success(Request(
            view: values["--view"]!,
            state: URL(fileURLWithPath: values["--state"]!),
            appearance: appearance,
            out: URL(fileURLWithPath: values["--out"]!, isDirectory: true),
            size: size))
    }
}
