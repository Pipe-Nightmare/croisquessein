import AppKit
import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let schemes: [ColorScheme] = [.light, .dark]

private func name(_ scheme: ColorScheme) -> String { scheme == .dark ? "dark" : "light" }

/// Signalbox's theme, never used here (S-02, `test/check_brand.py`).
private let signalboxYellow = HexColor(0xFFD400)
private let signalboxNearBlack = HexColor(0x111315)

/// Every account and tier hue, the roles the board tells apart at a glance.
private var hues: [PaletteRole] { Palette.accounts + Palette.tiers }

@Suite struct PaletteTests {
    // MARK: The WCAG arithmetic itself

    @Test func contrastIsTheWCAGRatio() {
        let black = HexColor(0x000000), white = HexColor(0xFFFFFF)
        #expect(abs(black.contrast(with: white) - 21) < 0.0001)
        #expect(white.contrast(with: black) == black.contrast(with: white))
        #expect(white.contrast(with: white) == 1)
        // docs/brand/README.md: the track pink is 3.73:1 on the light ground, 3.77:1 on the dark.
        let pink = HexColor(0xF0206E)
        #expect(String(format: "%.2f", pink.contrast(with: HexColor(0xF6F3FF))) == "3.73")
        #expect(String(format: "%.2f", pink.contrast(with: HexColor(0x221A5A))) == "3.77")
        // WCAG's example: #777777 on white is 4.48:1, just under AA.
        #expect(String(format: "%.2f", HexColor(0x777777).contrast(with: white)) == "4.48")
    }

    @Test func hueSaturationAndDistanceFollowTheHSBModel() {
        #expect(HexColor(0xFF0000).hue == 0)
        #expect(HexColor(0x00FF00).hue == 120)
        #expect(HexColor(0x0000FF).hue == 240)
        #expect(HexColor(0xFF00FF).hue == 300)
        #expect(HexColor(0x808080).saturation == 0)
        #expect(HexColor(0xFF8080).saturation > 0.49 && HexColor(0xFF8080).saturation < 0.5)
        #expect(HexColor(0xFF0000).hueDistance(to: HexColor(0xFF00FF)) == 60)
        #expect(HexColor(0x00FF00).hueDistance(to: HexColor(0xFF00FF)) == 180)
        #expect(HexColor(0xF0206E).description == "#F0206E")
    }

    // MARK: Contrast, in both appearances

    @Test(arguments: schemes)
    func everyTextRoleMeetsAAAgainstEveryGround(scheme: ColorScheme) {
        let text = Palette.all.filter { $0.kind == .text }
        #expect(text.count == 2)
        for role in text {
            for ground in Palette.grounds {
                let ratio = role.value(in: scheme).contrast(with: ground.value(in: scheme))
                #expect(ratio >= Palette.textContrast,
                        "\(role) on \(ground), \(name(scheme)): \(String(format: "%.2f", ratio)):1")
            }
        }
    }

    @Test(arguments: schemes)
    func everyGraphicRoleMeetsThreeToOneAgainstEveryGround(scheme: ColorScheme) {
        let graphic = Palette.all.filter { $0.kind == .graphic }
        #expect(graphic.count == Palette.accounts.count + Palette.tiers.count + StatusRole.allCases.count)
        for role in graphic {
            for ground in Palette.grounds {
                let ratio = role.value(in: scheme).contrast(with: ground.value(in: scheme))
                #expect(ratio >= Palette.graphicContrast,
                        "\(role) on \(ground), \(name(scheme)): \(String(format: "%.2f", ratio)):1")
            }
        }
    }

    // MARK: Hues that read across a room

    @Test(arguments: schemes)
    func accountAndTierHuesArePairwiseApart(scheme: ColorScheme) {
        #expect(Palette.accounts.count == 5, "Claude Code, Codex and three for 1.1")
        #expect(Palette.tiers.count == 3)
        for (i, a) in hues.enumerated() {
            for b in hues[(i + 1)...] {
                let distance = a.value(in: scheme).hueDistance(to: b.value(in: scheme))
                #expect(distance >= Palette.minimumHueSeparation,
                        "\(a) and \(b), \(name(scheme)): \(String(format: "%.1f", distance))°")
            }
        }
    }

    @Test(arguments: schemes)
    func accountAndTierHuesMeetTheSaturationFloor(scheme: ColorScheme) {
        for role in hues {
            let saturation = role.value(in: scheme).saturation
            #expect(saturation >= Palette.minimumSaturation,
                    "\(role), \(name(scheme)): saturation \(String(format: "%.2f", saturation))")
        }
    }

    /// Each hue is the same hue in both appearances, so an account keeps its colour in a dark room.
    @Test func eachAccountAndTierKeepsItsHueAcrossAppearances() {
        for role in hues {
            #expect(role.light.hueDistance(to: role.dark) < 5, "\(role): \(role.light) vs \(role.dark)")
        }
    }

    // MARK: Croisquessein's own palette

    @Test(arguments: schemes)
    func noRoleIsOrReadsAsSignalboxsColours(scheme: ColorScheme) {
        for role in Palette.all {
            let value = role.value(in: scheme)
            #expect(value != signalboxYellow, "\(role) is #FFD400")
            #expect(value != signalboxNearBlack, "\(role) is #111315")
            // check_brand.py's nearness rules: within 64 of the yellow in RGB, or this dark
            // with less than 32 of chroma, reads as Signalbox.
            let dr = Double(value.red) - Double(signalboxYellow.red)
            let dg = Double(value.green) - Double(signalboxYellow.green)
            let db = Double(value.blue) - Double(signalboxYellow.blue)
            #expect((dr * dr + dg * dg + db * db).squareRoot() >= 64, "\(role) \(value) reads as #FFD400")
            let chroma = Int(max(value.red, value.green, value.blue)) - Int(min(value.red, value.green, value.blue))
            #expect(value.relativeLuminance >= 0.03 || chroma >= 32, "\(role) \(value) reads as #111315")
        }
    }

    /// The grounds and the colours S-02 kept for the app are the brand README's values.
    @Test func theGroundsAndBrandColoursComeFromTheBrandPalette() throws {
        let brand = try String(contentsOf: Repository.url("docs/brand/README.md"), encoding: .utf8)
        func brandHex(_ role: String) throws -> HexColor {
            let line = try #require(brand.split(separator: "\n").first { $0.hasPrefix("| \(role) |") })
            let hex = try #require(line.split(separator: "`").dropFirst().first)
            return HexColor(try #require(UInt32(hex.dropFirst(), radix: 16)))
        }
        #expect(Palette.ground.light == (try brandHex("Ground light")))
        #expect(Palette.ground.dark == (try brandHex("Ground dark")))
        #expect(StatusRole.running.role.dark == (try brandHex("Car cyan (dark)")))
        #expect(StatusRole.landed.role.dark == (try brandHex("Fuel green")))
    }

    @Test func roleNamesAreUniqueAndHuesDistinct() {
        let names = Palette.all.map(\.name)
        #expect(Set(names).count == names.count, "\(names)")
        for scheme in schemes {
            let values = hues.map { $0.value(in: scheme) }
            #expect(Set(values).count == values.count)
        }
        #expect(Palette.tier(1) == Palette.tier1)
        #expect(Palette.tier(3) == Palette.tier3)
        #expect(Palette.tier(0) == nil)
        #expect(Palette.tier(4) == nil)
    }

    // MARK: Resolving from the colour scheme

    @Test(arguments: schemes)
    func everyRoleResolvesFromTheColorSchemeToItsPlainValue(scheme: ColorScheme) {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        for role in Palette.all {
            let expected = scheme == .dark ? role.dark : role.light
            #expect(role.value(in: scheme) == expected)
            #expect(role.resolve(in: environment) == expected.color, "\(role), \(name(scheme))")
        }
        #expect(SurfaceLevel.allCases.map(\.role) == Palette.grounds)
    }

    // MARK: Status: colour, symbol and word

    @Test func everyStatusRoleHasASymbolAndAWordInAllFiveLocales() throws {
        #expect(StatusRole.allCases.map(\.rawValue) ==
                ["running", "waiting", "cooling", "attention", "built", "landed", "failed"])
        let table = Repository.url("Sources/CroisquesseinRemoteUI/Resources/Design.xcstrings")
        let catalog = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: table)) as? [String: Any])
        let keys = Set((catalog["strings"] as? [String: Any] ?? [:]).keys)
        let missing = try missingValues(in: table)
        for status in StatusRole.allCases {
            #expect(NSImage(systemSymbolName: status.symbol, accessibilityDescription: nil) != nil,
                    "\(status): no SF Symbol '\(status.symbol)'")
            #expect(keys.contains(status.wordKey), "\(status): no key \(status.wordKey)")
            #expect(missing.filter { $0.key == status.wordKey }.isEmpty, "\(missing)")
            #expect(status.word != status.wordKey, "\(status) shows its key")
        }
        let symbols = StatusRole.allCases.map(\.symbol)
        #expect(Set(symbols).count == symbols.count, "two statuses share a symbol")
    }

    @Test(arguments: requiredLocales)
    func statusWordsResolveInEachLocale(locale: String) throws {
        let folder = try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
        let words = StatusRole.allCases.map { $0.word(bundle: folder) }
        for (status, word) in zip(StatusRole.allCases, words) {
            #expect(!word.isEmpty && word != status.wordKey, "\(locale): \(status) is '\(word)'")
        }
        #expect(Set(words).count == words.count, "\(locale): two statuses share a word")
        if locale == "en" {
            #expect(words == ["Running", "Waiting", "Cooling", "Needs attention", "Built", "Landed", "Failed"])
        }
    }

    // MARK: docs/DESIGN.md stays in step

    @Test func designDocListsEveryRoleWithItsLightAndDarkValue() throws {
        let doc = try String(contentsOf: Repository.url("docs/DESIGN.md"), encoding: .utf8)
        let row = /^\| `(\w+)` \| `#([0-9A-F]{6})` \| `#([0-9A-F]{6})` \|/
        var documented: [String: (String, String)] = [:]
        for line in doc.split(separator: "\n") {
            if let match = String(line).firstMatch(of: row) {
                documented[String(match.1)] = (String(match.2), String(match.3))
            }
        }
        #expect(Set(documented.keys) == Set(Palette.all.map(\.name)))
        for role in Palette.all {
            let values = documented[role.name]
            #expect(values?.0 == String(role.light.description.dropFirst()), "\(role) light in DESIGN.md")
            #expect(values?.1 == String(role.dark.description.dropFirst()), "\(role) dark in DESIGN.md")
        }
        for style in TypeStyle.allCases {
            #expect(doc.contains("| `\(style.rawValue)` | \(Int(style.size)) |"), "\(style) in DESIGN.md")
        }
    }
}

// MARK: The specimen draws what the palette says

/// Every opaque colour in a bitmap, packed as 0xRRGGBB.
private func opaqueColours(in bitmap: CaptureBitmap) -> [UInt32: Int] {
    var counts: [UInt32: Int] = [:]
    var i = 0
    while i < bitmap.pixels.count {
        if bitmap.pixels[i + 3] == 255 {
            let key = UInt32(bitmap.pixels[i]) << 16 | UInt32(bitmap.pixels[i + 1]) << 8 | UInt32(bitmap.pixels[i + 2])
            counts[key, default: 0] += 1
        }
        i += 4
    }
    return counts
}

/// Pixels of `colour`, or within one level of it per channel (sRGB rounding).
private func pixels(of colour: HexColor, in counts: [UInt32: Int]) -> Int {
    var total = 0
    for dr in -1...1 {
        for dg in -1...1 {
            for db in -1...1 {
                let r = Int(colour.red) + dr, g = Int(colour.green) + dg, b = Int(colour.blue) + db
                guard (0...255).contains(r), (0...255).contains(g), (0...255).contains(b) else { continue }
                total += counts[UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b)] ?? 0
            }
        }
    }
    return total
}

@MainActor @Suite struct SpecimenTests {
    @Test(arguments: CaptureAppearance.allCases)
    func theSpecimenDrawsEveryRoleAtItsResolvedValue(appearance: CaptureAppearance) throws {
        let bitmap = try #require(Capture.render(view: "specimen", snapshot: .empty, appearance: appearance))
        let counts = opaqueColours(in: bitmap)
        let scheme = appearance.colorScheme
        // The ground is the page: its corners and at least a tenth of it.
        let ground = Palette.ground.value(in: scheme)
        for (x, y) in [(2, 2), (bitmap.width - 3, bitmap.height - 3)] {
            let p = bitmap.rgba(x: x, y: y)
            #expect(HexColor(red: UInt8((p.r * 255).rounded()), green: UInt8((p.g * 255).rounded()),
                             blue: UInt8((p.b * 255).rounded())) == ground, "\(appearance): corner \(x), \(y)")
        }
        #expect(pixels(of: ground, in: counts) > bitmap.width * bitmap.height / 10)
        // Every ground and graphic role is filled somewhere at its own value: a swatch, a bar or
        // a panel. Text is antialiased, so its exact value is not asserted.
        for role in Palette.all where role.kind != .text {
            let found = pixels(of: role.value(in: scheme), in: counts)
            #expect(found >= 200, "\(appearance): \(role) \(role.value(in: scheme)) has \(found) pixels")
        }
    }

    @Test(arguments: CaptureAppearance.allCases)
    func theSpecimenCapturedTwiceIsPixelIdentical(appearance: CaptureAppearance) throws {
        let first = try #require(Capture.render(view: "specimen", snapshot: .empty, appearance: appearance))
        let second = try #require(Capture.render(view: "specimen", snapshot: .empty, appearance: appearance))
        #expect(first == second)
    }

    /// A swatch caption is one line, so the longest role name must fit without an ellipsis.
    @Test func everySwatchCaptionFitsItsSwatch() {
        let attributes = [NSAttributedString.Key.font: TypeStyle.detail.nsFont]
        for role in Palette.accounts + Palette.tiers {
            let width = (role.name as NSString).size(withAttributes: attributes).width
            #expect(width <= Specimen.swatchWidth, "\(role) is \(width) pt wide")
        }
    }

    @Test func theSpecimenIsACaptureOnlyCatalogView() throws {
        let entry = try #require(ViewCatalog.entry(named: "specimen"))
        if case .sidebar = entry.placement { Issue.record("the specimen is not a main view") }
    }
}
