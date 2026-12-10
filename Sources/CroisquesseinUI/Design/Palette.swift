import SwiftUI

/// An sRGB colour as three 8-bit channels: the value a hex like `#F0206E` names.
public struct HexColor: Hashable, Sendable, CustomStringConvertible {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    /// `HexColor(0xF0206E)` is `#F0206E`.
    public init(_ hex: UInt32) {
        red = UInt8((hex >> 16) & 0xFF)
        green = UInt8((hex >> 8) & 0xFF)
        blue = UInt8(hex & 0xFF)
    }

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `#RRGGBB`, upper case.
    public var description: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    /// The colour SwiftUI draws: exactly these channels in sRGB.
    public var color: Color {
        Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, opacity: 1)
    }

    /// WCAG 2 relative luminance, 0 for black to 1 for white.
    public var relativeLuminance: Double {
        func linear(_ channel: UInt8) -> Double {
            let c = Double(channel) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2 contrast ratio with `other`, from 1 (none) to 21 (black on white).
    public func contrast(with other: HexColor) -> Double {
        let (a, b) = (relativeLuminance, other.relativeLuminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Hue in degrees, 0 up to 360, as the HSB model measures it. 0 for a grey.
    public var hue: Double {
        let (r, g, b) = (Double(red), Double(green), Double(blue))
        let high = max(r, g, b), spread = high - min(r, g, b)
        guard spread > 0 else { return 0 }
        let sector: Double
        switch high {
        case r: sector = (g - b) / spread
        case g: sector = (b - r) / spread + 2
        default: sector = (r - g) / spread + 4
        }
        let degrees = sector * 60
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// HSB saturation, 0 for a grey to 1 for a pure hue.
    public var saturation: Double {
        let high = Double(max(red, green, blue))
        guard high > 0 else { return 0 }
        return (high - Double(min(red, green, blue))) / high
    }

    /// The shorter way round the colour wheel from this hue to `other`'s, 0 to 180 degrees.
    public func hueDistance(to other: HexColor) -> Double {
        let difference = abs(hue - other.hue)
        return min(difference, 360 - difference)
    }
}

/// One named colour with its own light and dark value. Views draw roles, never raw colours.
///
/// A role is a `ShapeStyle` that resolves from the environment's `colorScheme`, so
/// `.foregroundStyle(Palette.textPrimary)` draws the light value in light and the dark value in
/// dark, in the running app and in captures alike.
public struct PaletteRole: Hashable, Sendable, Identifiable, CustomStringConvertible {
    /// What a role is drawn as, which sets the contrast it must keep against every ground.
    public enum Kind: Hashable, Sendable {
        /// A ground or surface that other roles are drawn on.
        case ground
        /// Text: at least `Palette.textContrast` against every ground.
        case text
        /// Fills, marks and symbols: at least `Palette.graphicContrast` against every ground.
        case graphic
    }

    /// The role's name in code, in `docs/DESIGN.md` and on the specimen.
    public let name: String
    public let kind: Kind
    public let light: HexColor
    public let dark: HexColor

    public init(_ name: String, _ kind: Kind, light: HexColor, dark: HexColor) {
        self.name = name
        self.kind = kind
        self.light = light
        self.dark = dark
    }

    public var id: String { name }
    public var description: String { name }

    /// The plain value this role takes in `scheme`.
    public func value(in scheme: ColorScheme) -> HexColor {
        switch scheme {
        case .dark: dark
        default: light
        }
    }

    /// The colour this role draws in `scheme`.
    public func color(in scheme: ColorScheme) -> Color {
        value(in: scheme).color
    }
}

extension PaletteRole: ShapeStyle {
    public func resolve(in environment: EnvironmentValues) -> Color {
        color(in: environment.colorScheme)
    }
}

/// Croisquessein's colours, built from the palette in `docs/brand/README.md` (S-02).
///
/// Every value is designed for its appearance rather than inverted: light roles are deep enough
/// to hold on the lavender-white ground, dark roles bright enough to hold on the deep indigo one.
/// `docs/DESIGN.md` lists every role with both values; `PaletteTests` keeps the two in step.
public enum Palette {
    // MARK: Rules every role keeps, checked by PaletteTests.

    /// WCAG AA for body text: every text role against every ground, in both appearances.
    public static let textContrast = 4.5
    /// WCAG non-text contrast: every graphic role against every ground, in both appearances.
    public static let graphicContrast = 3.0
    /// The least hue angle, in degrees, between any two of the account and tier hues, in either
    /// appearance, so the board reads across a room.
    public static let minimumHueSeparation = 30.0
    /// The least HSB saturation of any account or tier hue, in either appearance.
    public static let minimumSaturation = 0.45

    // MARK: Ground and surfaces (levels in Surfaces.swift)

    /// The calm ground every window sits on: S-02's lavender white and deep indigo.
    public static let ground = PaletteRole("ground", .ground, light: HexColor(0xF6F3FF), dark: HexColor(0x221A5A))
    /// The first surface level: cards, panels and the sidebar.
    public static let surface = PaletteRole("surface", .ground, light: HexColor(0xFFFFFF), dark: HexColor(0x2B2269))
    /// The second surface level: a card on a card, a popover, the focused item.
    public static let raised = PaletteRole("raised", .ground, light: HexColor(0xEAE4FF), dark: HexColor(0x352B7A))

    // MARK: Text

    /// Titles, numerals and body text: deep indigo ink, never a colourless black.
    public static let textPrimary = PaletteRole(
        "textPrimary", .text, light: HexColor(0x1C1446), dark: HexColor(0xF6F3FF))
    /// Captions, sources and detail.
    public static let textSecondary = PaletteRole(
        "textSecondary", .text, light: HexColor(0x544B7D), dark: HexColor(0xC4BCEB))

    // MARK: Accounts: one vivid hue each, with room for three more in 1.1

    public static let accountClaudeCode = PaletteRole(
        "accountClaudeCode", .graphic, light: HexColor(0xD2421A), dark: HexColor(0xFF7F57))
    public static let accountCodex = PaletteRole(
        "accountCodex", .graphic, light: HexColor(0x0070F0), dark: HexColor(0x4DA0FF))
    public static let account3 = PaletteRole(
        "account3", .graphic, light: HexColor(0x4F8500), dark: HexColor(0xB3F03C))
    public static let account4 = PaletteRole(
        "account4", .graphic, light: HexColor(0x008775), dark: HexColor(0x2EE6CF))
    public static let account5 = PaletteRole(
        "account5", .graphic, light: HexColor(0x4F40FF), dark: HexColor(0x8A7FFF))

    // MARK: Tiers 1 to 3

    public static let tier1 = PaletteRole("tier1", .graphic, light: HexColor(0x0E8A3B), dark: HexColor(0x4BEB84))
    public static let tier2 = PaletteRole("tier2", .graphic, light: HexColor(0xAC2EF5), dark: HexColor(0xCE7AFF))
    public static let tier3 = PaletteRole("tier3", .graphic, light: HexColor(0xE01696), dark: HexColor(0xFF61C5))

    // MARK: Groups

    /// The ground and both surface levels, lowest first: everything other roles sit on.
    public static let grounds = [ground, surface, raised]
    public static let text = [textPrimary, textSecondary]
    /// Claude Code, Codex, then the three 1.1 slots, in that order.
    public static let accounts = [accountClaudeCode, accountCodex, account3, account4, account5]
    /// Tier 1, 2 and 3, in that order.
    public static let tiers = [tier1, tier2, tier3]
    /// Every role: grounds, text, accounts, tiers, then the status roles.
    public static var all: [PaletteRole] {
        grounds + text + accounts + tiers + StatusRole.allCases.map(\.role)
    }

    /// The hue of tier `number`, 1 to 3. Nil outside that range.
    public static func tier(_ number: Int) -> PaletteRole? {
        tiers.indices.contains(number - 1) ? tiers[number - 1] : nil
    }
}

/// A status a view shows. Never colour alone: each carries an SF Symbol and a word, and views
/// show all three.
public enum StatusRole: String, CaseIterable, Sendable, Identifiable {
    case running
    case waiting
    case cooling
    case attention
    case built
    case landed
    case failed

    public var id: String { rawValue }

    public var role: PaletteRole {
        switch self {
        case .running: PaletteRole("statusRunning", .graphic, light: HexColor(0x007FBA), dark: HexColor(0x00C2FF))
        case .waiting: PaletteRole("statusWaiting", .graphic, light: HexColor(0x776DA8), dark: HexColor(0xBFB2FF))
        case .cooling: PaletteRole("statusCooling", .graphic, light: HexColor(0x008391), dark: HexColor(0x5CE1F0))
        case .attention:
            PaletteRole("statusAttention", .graphic, light: HexColor(0xB85400), dark: HexColor(0xFF9640))
        case .built: PaletteRole("statusBuilt", .graphic, light: HexColor(0x8640FF), dark: HexColor(0xB08AFF))
        case .landed: PaletteRole("statusLanded", .graphic, light: HexColor(0x0E8746), dark: HexColor(0x3DDC84))
        case .failed: PaletteRole("statusFailed", .graphic, light: HexColor(0xE01B36), dark: HexColor(0xFF6176))
        }
    }

    /// The SF Symbol drawn beside the word, in the role's colour.
    public var symbol: String {
        switch self {
        case .running: "play.circle.fill"
        case .waiting: "clock"
        case .cooling: "snowflake"
        case .attention: "exclamationmark.triangle.fill"
        case .built: "hammer.fill"
        case .landed: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    /// The word's key in the `Design` table, `Resources/Design.xcstrings`.
    public var wordKey: String { "status.\(rawValue)" }

    /// The word, from this package's bundle.
    public var word: String { word(bundle: .module) }

    /// The word from `bundle`, so a test can pick one localisation's folder.
    public func word(bundle: Bundle) -> String {
        DesignStrings.string(wordKey, bundle: bundle)
    }
}

/// Strings in the `Design` table, `Resources/Design.xcstrings`.
public enum DesignStrings {
    public static let table = "Design"

    /// The value of `key`, from this package's bundle, never the app's.
    public static func string(_ key: String) -> String {
        string(key, bundle: .module)
    }

    /// The value of `key` from `bundle`, so a test can pick one localisation's folder.
    public static func string(_ key: String, bundle: Bundle) -> String {
        bundle.localizedString(forKey: key, value: nil, table: table)
    }
}
