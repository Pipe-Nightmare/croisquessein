import AppKit
import CroisquesseinKit
import SwiftUI

/// The main window: a split view whose sidebar lists the catalog's main views and whose detail
/// shows the chosen one, or the empty window's line while there is none. The selection is the
/// window's `Navigation` (S-36), which its views read to jump from one to another.
public struct MainWindow: View {
    public let snapshot: CroisquesseinSnapshot
    @State private var navigation = Navigation()

    /// The sidebar column's width, shared with the capture body so both draw the same window.
    static let sidebarWidth: CGFloat = 220

    public init(snapshot: CroisquesseinSnapshot = .empty) {
        self.snapshot = snapshot
    }

    public var body: some View {
        NavigationSplitView {
            List(ViewCatalog.mainViews, selection: $navigation.view) { entry in
                SidebarRow(entry: entry)
            }
            .navigationSplitViewColumnWidth(Self.sidebarWidth)
        } detail: {
            Detail(snapshot: snapshot, selection: navigation.view)
        }
        .environment(\.navigation, navigation)
    }

    /// The same window in plain stacks, for captures: `ImageRenderer` draws a split view and its
    /// list blank, since both are backed by AppKit.
    public struct CaptureBody: View {
        public let snapshot: CroisquesseinSnapshot
        public let selection: String?

        public init(snapshot: CroisquesseinSnapshot, selection: String? = nil) {
            self.snapshot = snapshot
            self.selection = selection
        }

        public var body: some View {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ViewCatalog.mainViews) { entry in
                        SidebarRow(entry: entry)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                    }
                }
                .padding(.top, 12)
                .frame(width: MainWindow.sidebarWidth, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .top)
                // A capture has no vibrancy; this stands in for the sidebar's material until
                // S-04 names the surfaces.
                .background(Color.primary.opacity(0.05))
                .background(Color(nsColor: .windowBackgroundColor))

                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1)

                Detail(snapshot: snapshot, selection: selection)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
        }
    }
}

private struct SidebarRow: View {
    let entry: CatalogEntry

    var body: some View {
        if case let .sidebar(title, symbol) = entry.placement {
            Label(title(), systemImage: symbol)
        }
    }
}

private struct Detail: View {
    let snapshot: CroisquesseinSnapshot
    let selection: String?

    var body: some View {
        if let selection, let entry = ViewCatalog.entry(named: selection) {
            entry.makeView(snapshot)
        } else {
            EmptyWindow()
        }
    }
}
