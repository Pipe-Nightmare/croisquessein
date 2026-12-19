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
/// The window's page margin (S-186). Every local destination insets its page by this much, the
/// same as the workspace header above it, so the title and the first row stay in one place when
/// the destination changes.
enum PageLayout {
    static let margin: CGFloat = 21
}
