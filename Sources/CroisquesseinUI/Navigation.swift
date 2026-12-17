import Observation
import SwiftUI

/// Which main view the window shows and which item in it is selected (S-36). One model for the
/// window, so a view that jumps to another (the decision log to the board) sets it here rather
/// than each view keeping a selection of its own. Views read it from `\.navigation`.
@MainActor @Observable
public final class Navigation {
    /// The column board's catalog name. Its items now live in Projects (S-130), so a jump to the
    /// board opens Projects with the item selected; the name stays for captures and older links.
    public static let board = "board"
    /// Projects' catalog name: the ranked queue, the view a jump to an item lands on (S-130).
    public static let projects = "projects"
    /// Sessions' catalog name, which the run indicator opens (S-130).
    public static let sessions = "sessions"

    /// The selected main view's catalog name, or nil for none.
    public var view: String?
    /// The selected item's id in that view, or nil for none.
    public var item: String?

    public init(view: String? = nil, item: String? = nil) {
        self.view = view
        self.item = item
    }

    /// Shows `view` with `item` selected, or none. A jump to the board lands on Projects.
    public func show(_ view: String, item: String? = nil) {
        self.view = view == Self.board ? Self.projects : view
        self.item = item
    }

    /// The sidebar's selection. One click on a destination opens it with nothing selected;
    /// clicking the open destination again keeps its selected row.
    public var destination: String? {
        get { view }
        set {
            guard newValue != view else { return }
            if let newValue { show(newValue) } else { view = nil; item = nil }
        }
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
