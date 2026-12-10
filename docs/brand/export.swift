// export.swift — render Croisquessein's SVG masters to PNG with Apple's own frameworks only.
//
// From the repository root:
//   swift docs/brand/export.swift                       the four 1024 × 1024 PNG masters, beside their SVGs
//   swift docs/brand/export.swift preview <dir>         the icon at 16, 32, 128 and 512 points and the glyph on bars
//   swift docs/brand/export.swift svg <in> <out> <px>   any square SVG to a <px> × <px> PNG
//
// AppKit draws the SVG (NSImage reads SVG natively); the bitmap is sRGB, so a hex in the SVG is the
// same value in the PNG. If `swift` fails with "redefinition of module", unset CPATH for the run.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("export.swift: \(message)\n".utf8))
    exit(1)
}

func load(_ path: String) -> NSImage {
    guard let image = NSImage(contentsOf: URL(fileURLWithPath: path)) else { fail("cannot read \(path)") }
    return image
}

func color(_ hex: String) -> CGColor {
    let v = Int(hex.dropFirst(), radix: 16)!
    return CGColor(colorSpace: srgb, components: [
        CGFloat((v >> 16) & 0xFF) / 255, CGFloat((v >> 8) & 0xFF) / 255, CGFloat(v & 0xFF) / 255, 1,
    ])!
}

/// Draws into a fresh sRGB bitmap of `width` × `height` pixels and writes it as PNG.
func render(width: Int, height: Int, to out: String, _ draw: (CGContext) -> Void) {
    guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { fail("cannot make a bitmap") }
    ctx.interpolationQuality = .high
    let previous = NSGraphicsContext.current
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    draw(ctx)
    NSGraphicsContext.current = previous
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL,
                                                     UTType.png.identifier as CFString, 1, nil)
    else { fail("cannot write \(out)") }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fail("cannot write \(out)") }
    print("wrote \(out) (\(width) × \(height))")
}

/// Draws `svg` into `rect`. With `tint`, every drawn pixel takes that colour (how macOS shows a
/// template image). With `masked`, the art is clipped to an approximation of macOS's icon mask.
func place(_ svg: NSImage, in rect: CGRect, ctx: CGContext, tint: String? = nil, masked: Bool = false) {
    ctx.saveGState()
    if masked {
        let radius = rect.width * 0.225
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
    }
    if let tint {
        ctx.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        svg.draw(in: rect)
        ctx.setBlendMode(.sourceIn)
        ctx.setFillColor(color(tint))
        ctx.fill(rect)
        ctx.endTransparencyLayer()
    } else {
        svg.draw(in: rect)
    }
    ctx.restoreGState()
}

func exportSVG(_ input: String, _ output: String, _ px: Int) {
    let svg = load(input)
    render(width: px, height: px, to: output) { ctx in
        place(svg, in: CGRect(x: 0, y: 0, width: px, height: px), ctx: ctx)
    }
}

let brand = "docs/brand"
let masters = [
    ("croisquessein-mark-light.svg", "croisquessein-light.png"),
    ("croisquessein-mark-dark.svg", "croisquessein-dark.png"),
    ("croisquessein-icon-light.svg", "croisquessein-icon-light.png"),
    ("croisquessein-icon-dark.svg", "croisquessein-icon-dark.png"),
]

func preview(_ dir: String) {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    for appearance in ["light", "dark"] {
        let icon = load("\(brand)/croisquessein-icon-\(appearance).svg")
        // Each size alone at 1x and 2x, masked as the Dock and Finder show it.
        for points in [16, 32, 128, 512] {
            for scale in [1, 2] {
                let px = points * scale
                let suffix = scale == 1 ? "" : "@2x"
                render(width: px, height: px, to: "\(dir)/icon-\(appearance)-\(points)pt\(suffix).png") { ctx in
                    place(icon, in: CGRect(x: 0, y: 0, width: px, height: px), ctx: ctx, masked: true)
                }
            }
        }
        // All four sizes side by side at 2x on a neutral window ground, smallest first.
        let ground = appearance == "light" ? "#ECECEC" : "#1E1E1E"
        let gap = 48, sizes = [16, 32, 128, 512].map { $0 * 2 }
        let width = sizes.reduce(gap) { $0 + $1 + gap }, height = sizes.max()! + gap * 2
        render(width: width, height: height, to: "\(dir)/icon-sizes-\(appearance).png") { ctx in
            ctx.setFillColor(color(ground))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            var x = gap
            for s in sizes {
                place(icon, in: CGRect(x: x, y: (height - s) / 2, width: s, height: s), ctx: ctx, masked: true)
                x += s + gap
            }
        }
    }
    // The glyph as a template image on a 24-point menu bar, at 2x, beside a stand-in neighbour.
    let glyph = load("\(brand)/croisquessein-glyph.svg")
    for (name, bar, ink) in [("light", "#F3F3F3", "#000000"), ("dark", "#2B2B2E", "#FFFFFF")] {
        let scale = 2, barHeight = 24 * scale, width = 220 * scale, glyphSize = 18 * scale
        render(width: width, height: barHeight, to: "\(dir)/glyph-bar-\(name).png") { ctx in
            ctx.setFillColor(color(bar))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: barHeight))
            let y = (barHeight - glyphSize) / 2
            for (i, x) in [40, 100, 160].map({ $0 * scale }).enumerated() {
                if i == 1 {
                    place(glyph, in: CGRect(x: x, y: y, width: glyphSize, height: glyphSize), ctx: ctx, tint: ink)
                } else {
                    // A plain stand-in for a neighbouring system item, for scale.
                    ctx.setFillColor(color(ink))
                    ctx.fill(CGRect(x: x, y: y + glyphSize / 4, width: glyphSize, height: glyphSize / 2))
                }
            }
        }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case nil:
    for (svg, png) in masters { exportSVG("\(brand)/\(svg)", "\(brand)/\(png)", 1024) }
case "preview" where args.count == 2:
    preview(args[1])
case "svg" where args.count == 4:
    guard let px = Int(args[3]), px > 0 else { fail("size must be a positive whole number") }
    exportSVG(args[1], args[2], px)
default:
    fail("usage: export.swift | export.swift preview <dir> | export.swift svg <in.svg> <out.png> <px>")
}
