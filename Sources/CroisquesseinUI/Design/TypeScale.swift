import AppKit
import SwiftUI

/// Croisquessein's four type styles. System fonts only; every size lives in `TypeScale`.
public enum TypeStyle: String, CaseIterable, Sendable, Identifiable {
    /// The headline numeral: usage, counts, countdowns. Rounded, bold, with even-width digits.
    case numeral
    /// A view's or a card's title.
    case title
    /// Running text and labels.
    case body
    /// Monospaced detail: hashes, paths, branch names, hex values.
    case detail

    public var id: String { rawValue }

    /// Weights the styles use, named once for both SwiftUI and AppKit.
    public enum Weight: Sendable {
        case regular
        case semibold
        case bold

        var font: Font.Weight {
            switch self {
            case .regular: .regular
            case .semibold: .semibold
            case .bold: .bold
            }
        }

        var appKit: NSFont.Weight {
            switch self {
            case .regular: .regular
            case .semibold: .semibold
            case .bold: .bold
            }
        }
    }

    /// The point size, from `TypeScale`.
    public var size: CGFloat {
        switch self {
        case .numeral: TypeScale.numeral
        case .title: TypeScale.title
        case .body: TypeScale.body
        case .detail: TypeScale.detail
        }
    }

    public var weight: Weight {
        switch self {
        case .numeral: .bold
        case .title: .semibold
        case .body, .detail: .regular
        }
    }

    public var design: Font.Design {
        switch self {
        case .numeral: .rounded
        case .title, .body: .default
        case .detail: .monospaced
        }
    }

    /// The font views draw with.
    public var font: Font {
        let font = Font.system(size: size, weight: weight.font, design: design)
        return self == .numeral ? font.monospacedDigit() : font
    }

    /// The same face as an AppKit font, for measuring text and for tests.
    public var nsFont: NSFont {
        switch design {
        case .monospaced:
            return NSFont.monospacedSystemFont(ofSize: size, weight: weight.appKit)
        case .rounded:
            let base = NSFont.systemFont(ofSize: size, weight: weight.appKit)
            guard let rounded = base.fontDescriptor.withDesign(.rounded) else { return base }
            return NSFont(descriptor: rounded, size: size) ?? base
        default:
            return NSFont.systemFont(ofSize: size, weight: weight.appKit)
        }
    }
}

/// Every type size, in points, in one place.
public enum TypeScale {
    public static let numeral: CGFloat = 40
    public static let title: CGFloat = 22
    public static let body: CGFloat = 13
    public static let detail: CGFloat = 11
}

extension View {
    /// Sets one of the four type styles.
    public func typeStyle(_ style: TypeStyle) -> some View {
        font(style.font)
    }
}
