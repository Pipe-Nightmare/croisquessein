import CroisquesseinKit
import Foundation
import SwiftUI

/// The names and symbols the app's scenes use. The app target reads them from here so the
/// window and the menu bar item are both titled from `AppIdentity.name`, and tests can check it.
public enum AppScenes {
    /// The main window's title.
    public static var windowTitle: String { AppIdentity.name }
    /// The menu bar item's title, which is also its accessibility label.
    public static var menuBarTitle: String { AppIdentity.name }
    /// The main window group's identifier.
    public static let mainWindowID = "main"
    /// The menu bar item's image until S-07 brings Croisquessein's own glyph.
    public static let menuBarSymbol = "flag.checkered"
}

/// The window before any work source is set: one line saying so.
public struct EmptyWindow: View {
    public init() {}

    /// Strings in the `App` table, `Resources/App.xcstrings`.
    public enum Strings {
        public static let table = "App"
        public static let noWorkSourceKey = "empty.noWorkSource"

        /// "No work source set yet", looked up in this package's bundle, never the app's.
        public static func noWorkSource() -> String {
            noWorkSource(bundle: .module)
        }

        /// The same string from `bundle`, so a test can pick one localisation's folder.
        public static func noWorkSource(bundle: Bundle) -> String {
            bundle.localizedString(forKey: noWorkSourceKey, value: nil, table: table)
        }
    }

    public var body: some View {
        Text(Strings.noWorkSource())
            .font(.title3)
            .foregroundStyle(.secondary)
            .padding(40)
            .frame(minWidth: 480, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
    }
}

/// The menu bar item's menu until S-08 gives it real content: the same one line.
public struct EmptyMenu: View {
    public init() {}

    public var body: some View {
        Text(EmptyWindow.Strings.noWorkSource())
    }
}
