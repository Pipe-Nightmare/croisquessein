import CroisquesseinTestSupport
import Foundation
import Testing

/// Seen only in the running app: `ImageRenderer` draws no toolbar and no `Form`, so this reads the
/// source that fixes it. The live observation is in the pull request.
@Suite struct WindowChromeTests {
    static func source(_ path: String) throws -> String {
        try String(contentsOf: Repository.url(path), encoding: .utf8)
    }

    /// B-44: the title bar above the detail is the page's ground in both appearances, not grey.
    @Test func theWindowToolbarWearsThePageGround() throws {
        let window = try Self.source("Sources/CroisquesseinUI/MainWindow.swift")
        #expect(window.contains(".toolbarBackground(Palette.ground, for: .windowToolbar)"))
        #expect(window.contains(".toolbarBackground(.visible, for: .windowToolbar)"))
    }
}
