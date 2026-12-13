import SwiftUI

/// The ground and the two surface levels a view stacks, lowest first.
///
/// A window is drawn on `ground`; cards and panels on `surface`; a card on a card, a popover or
/// the focused item on `raised`. In light the first surface lifts to white and the second sinks
/// to a deeper lavender well; in dark each level is a lighter indigo, as macOS raises surfaces.
public enum SurfaceLevel: String, CaseIterable, Sendable, Identifiable {
    case ground
    case surface
    case raised

    public var id: String { rawValue }

    /// The level's colour role in `Palette`.
    public var role: PaletteRole {
        switch self {
        case .ground: Palette.ground
        case .surface: Palette.surface
        case .raised: Palette.raised
        }
    }

    /// The corner radius of a shape filled at this level. The ground fills its window edge to edge.
    public var cornerRadius: CGFloat {
        switch self {
        case .ground: 0
        case .surface: Surfaces.cornerRadius
        case .raised: Surfaces.raisedCornerRadius
        }
    }
}

/// Spacing and corner sizes the surfaces share, in points.
public enum Surfaces {
    public static let cornerRadius: CGFloat = 14
    public static let raisedCornerRadius: CGFloat = 10
    /// Inside a surface, between its edge and its content.
    public static let padding: CGFloat = 20
    /// Between two surfaces side by side, and between a window's edge and its first surface.
    public static let gap: CGFloat = 20
}

extension View {
    /// Draws this view on `level`: its padding, then the level's colour in its rounded shape.
    public func surface(_ level: SurfaceLevel, padding: CGFloat = Surfaces.padding) -> some View {
        self
            .padding(padding)
            .background(level.role, in: RoundedRectangle(cornerRadius: level.cornerRadius, style: .continuous))
    }
}
