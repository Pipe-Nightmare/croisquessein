import AppKit
import CroisquesseinRemoteUI
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

/// Every locale the remote header ships in.
private let locales = ["en", "es", "de", "fr", "ja"]

private func localisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// `view` in a real AppKit window of `size`, laid out and drawn as the app draws it.
@MainActor private func host<V: View>(_ view: V, size: CGSize) -> NSWindow {
    let shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
                         defer: false)
    shell.isReleasedWhenClosed = false
    shell.contentView = NSHostingView(rootView: view)
    shell.setContentSize(size)
    for _ in 0..<4 {
        shell.layoutIfNeeded()
        shell.contentView?.layoutSubtreeIfNeeded()
        shell.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    return shell
}

/// B-10: the remote header's Board / Sessions / Accounts switch keeps each label whole on one line.
@MainActor @Suite struct RemoteHeaderTests {
    /// A label's own size on one line, as the switch draws it.
    private func oneLine(_ pane: StudioPane, _ bundle: Bundle) -> CGSize {
        NSHostingView(rootView: Label(pane.title(bundle), systemImage: pane.symbol).font(.headline).fixedSize())
            .fittingSize
    }

    @Test(arguments: [true, false], [860.0, 1120.0])
    func thePaneSwitchKeepsEveryLabelOnOneLineInEveryLocale(_ stale: Bool, width: Double) throws {
        for locale in locales {
            let bundle = try localisation(locale)
            let probe = LayoutProbe()
            let size = CGSize(width: width, height: 700)
            let shell = host(RemoteBoardPanel.dispatchCapture(nil, stale: stale)
                .environment(\.remoteHeaderLocalisation, bundle).environment(\.layoutProbe, probe), size: size)
            defer { shell.close() }
            let context = "\(locale), \(stale ? "stale" : "connected"), \(Int(width)) pt"
            for pane in StudioPane.allCases {
                let frame = try #require(probe.frames["remote.pane." + pane.rawValue], "\(context): \(pane)")
                let whole = oneLine(pane, bundle)
                #expect(frame.height <= whole.height + 1, "\(context): \(pane.title(bundle)) takes \(frame.height) pt")
                #expect(frame.width >= whole.width - 1, "\(context): \(pane.title(bundle)) is \(frame.width) pt")
            }
            let hostLabel = try #require(probe.frames["remote.host"], "\(context)")
            let paneSwitch = try #require(probe.frames["remote.paneSwitch"], "\(context)")
            let change = try #require(probe.frames["remote.changeHost"], "\(context)")
            #expect(hostLabel.maxX <= paneSwitch.minX && paneSwitch.maxX <= change.minX, "\(context)")
            #expect(change.maxX <= width, "\(context): Change host ends at \(change.maxX)")
        }
    }

    /// B-19: connected, at the MacBook's 900 × 562 window, with the short and the hundred-entry
    /// Board, the switch still keeps every label whole on one line in every locale.
    @Test(arguments: [false, true])
    func theConnectedHeaderKeepsEveryLabelOnOneLineAtTheMacBooksWindow(_ long: Bool) throws {
        let size = CGSize(width: 900, height: 562)
        for locale in locales {
            let bundle = try localisation(locale)
            let probe = LayoutProbe()
            let panel = long ? RemoteBoardPanel.longDispatchCapture() : RemoteBoardPanel.dispatchCapture(nil)
            let shell = host(panel.environment(\.remoteHeaderLocalisation, bundle).environment(\.layoutProbe, probe),
                             size: size)
            defer { shell.close() }
            let context = "\(locale), connected, \(long ? "long" : "short") Board, 900 × 562"
            for pane in StudioPane.allCases {
                let frame = try #require(probe.frames["remote.pane." + pane.rawValue], "\(context): \(pane)")
                let whole = oneLine(pane, bundle)
                #expect(frame.height <= whole.height + 1, "\(context): \(pane.title(bundle)) takes \(frame.height) pt")
                #expect(frame.width >= whole.width - 1, "\(context): \(pane.title(bundle)) is \(frame.width) pt")
            }
            let hostLabel = try #require(probe.frames["remote.host"], "\(context)")
            let paneSwitch = try #require(probe.frames["remote.paneSwitch"], "\(context)")
            let change = try #require(probe.frames["remote.changeHost"], "\(context)")
            #expect(hostLabel.maxX <= paneSwitch.minX && paneSwitch.maxX <= change.minX, "\(context)")
            #expect(change.maxX <= size.width, "\(context): Change host ends at \(change.maxX)")
        }
    }
}
