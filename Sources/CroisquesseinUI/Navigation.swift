import Observation
import SwiftUI

/// Which main view the window shows and which item in it is selected (S-36). One model for the
/// window, so a view that jumps to another (the decision log to the board) sets it here rather
/// than each view keeping a selection of its own. Views read it from `\.navigation`.
@MainActor @Observable
public final class Navigation {
    /// The board's catalog name, the view a jump to an item lands on.
    public static let board = "board"

    /// The selected main view's catalog name, or nil for none.
    public var view: String?
    /// The selected item's id in that view, or nil for none.
    public var item: String?

    public init(view: String? = nil, item: String? = nil) {
        self.view = view
        self.item = item
    }

    /// Shows `view` with `item` selected, or none.
    public func show(_ view: String, item: String? = nil) {
        self.view = view
        self.item = item
    }
}

private struct NavigationKey: EnvironmentKey {
    static let defaultValue: Navigation? = nil
}

extension EnvironmentValues {
    /// The window's navigation model. Nil (the default) outside a window, in a capture or a test,
    /// where choosing an entry jumps nowhere.
    public var navigation: Navigation? {
        get { self[NavigationKey.self] }
        set { self[NavigationKey.self] = newValue }
    }
}
