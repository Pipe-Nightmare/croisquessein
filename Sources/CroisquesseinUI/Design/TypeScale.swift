import AppKit

extension TypeStyle.Weight {
    var appKit: NSFont.Weight {
        switch self {
        case .regular: .regular
        case .semibold: .semibold
        case .bold: .bold
        }
    }
}

extension TypeStyle {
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
