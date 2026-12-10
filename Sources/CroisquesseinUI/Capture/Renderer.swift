import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Light or dark, as a capture draws it.
public enum CaptureAppearance: String, CaseIterable, Sendable {
    case light
    case dark

    var colorScheme: ColorScheme {
        switch self {
        case .light: .light
        case .dark: .dark
        }
    }

    var appearanceName: NSAppearance.Name {
        switch self {
        case .light: .aqua
        case .dark: .darkAqua
        }
    }
}

/// The pixel format every capture uses, whatever the machine's display.
enum CaptureFormat {
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
}

/// A rendered capture: 8-bit sRGB RGBA pixels, premultiplied, rows top to bottom.
public struct CaptureBitmap: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    /// The colour at `x`, `y` as 0…1 components.
    public func rgba(x: Int, y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
        let i = (y * width + x) * 4
        return (Double(pixels[i]) / 255, Double(pixels[i + 1]) / 255,
                Double(pixels[i + 2]) / 255, Double(pixels[i + 3]) / 255)
    }

    /// `frames` laid side by side, left to right, in one bitmap. Nil when there are none or
    /// their heights differ.
    public static func strip(_ frames: [CaptureBitmap]) -> CaptureBitmap? {
        guard let height = frames.first?.height, frames.allSatisfy({ $0.height == height }) else { return nil }
        let width = frames.reduce(0) { $0 + $1.width }
        var pixels = [UInt8]()
        pixels.reserveCapacity(width * height * 4)
        for y in 0..<height {
            for frame in frames {
                let row = y * frame.width * 4
                pixels.append(contentsOf: frame.pixels[row..<(row + frame.width * 4)])
            }
        }
        return CaptureBitmap(width: width, height: height, pixels: pixels)
    }
    /// The bitmap as an image, for writing out.
    public func cgImage() -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CaptureFormat.colorSpace, bitmapInfo: CaptureFormat.bitmapInfo, provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// The bitmap as PNG data.
    public func pngData() -> Data? {
        guard let image = cgImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// Draws a SwiftUI view into a bitmap without a window, a screen or a running app, so captures
/// work on build Macs with no display.
@MainActor
public enum Renderer {
    /// Every capture is drawn at twice its point size.
    nonisolated public static let scale: CGFloat = 2
    /// A capture's size in points unless `--size` says otherwise.
    nonisolated public static let defaultSize = CGSize(width: 1280, height: 800)

    /// Renders `view` at `size` points and `scale`, in `appearance`.
    ///
    /// The appearance is set twice on purpose: SwiftUI's colours, `Color(nsColor:)` included,
    /// follow `colorScheme` in its environment (which `ImageRenderer` leaves light), but a colour
    /// resolved through AppKit while drawing (`NSColor.windowBackgroundColor.cgColor`) follows the
    /// current drawing appearance, which is otherwise the machine's. Setting only one gives a
    /// capture that is half light and half dark; `CaptureTests` checks both halves.
    ///
    /// `ImageRenderer` draws SwiftUI's own views only: views backed by AppKit (lists, scroll views,
    /// text fields, split views) come out blank, so a view meant for capture lays its content out
    /// in plain stacks or provides a capture body, as `MainWindow.CaptureBody` does.
    public static func render(
        _ view: some View, size: CGSize = defaultSize, appearance: CaptureAppearance
    ) -> CaptureBitmap? {
        let content = view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, appearance.colorScheme)
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(size)

        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        guard width > 0, height > 0,
              let drawingAppearance = NSAppearance(named: appearance.appearanceName),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CaptureFormat.colorSpace, bitmapInfo: CaptureFormat.bitmapInfo.rawValue)
        else { return nil }

        var drawn = false
        drawingAppearance.performAsCurrentDrawingAppearance {
            // Draw into a fixed sRGB bitmap rather than taking `cgImage`, whose colour space
            // follows the machine's display, so the same view gives the same pixels everywhere.
            // `render` draws in Core Graphics' own bottom-left coordinates, as into a PDF page.
            context.scaleBy(x: scale, y: scale)
            renderer.render(rasterizationScale: scale) { _, draw in
                draw(context)
                drawn = true
            }
        }
        guard drawn, let data = context.data else { return nil }
        let bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
        return CaptureBitmap(width: width, height: height, pixels: bytes)
    }
}
