#if canImport(AppKit)
import AppKit
import CroisquesseinRemote
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinRemoteUI

/// `view` in a real AppKit window of `size`, laid out and drawn as the app draws it.
@MainActor private func host<V: View>(_ view: V, size: CGSize, dark: Bool = false) -> NSWindow {
    let shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
                         defer: false)
    shell.isReleasedWhenClosed = false
    shell.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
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

/// B-49: at an accessibility type size the tablet's Accounts page stacks its cards in one column,
/// so every card, its Pause button and the last update lie inside the page.
///
/// The Mac host draws the cards' body at a fixed 13 points whatever the type size (B-08), so these
/// tests prove the layout the tablet chooses at each size, not the tablet's 53-point text itself.
@MainActor @Suite struct AccountLargeTypeTests {
    private let studio = StudioIdentity(version: StudioClient.version, name: "Studio B")
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    /// Both accounts with both windows known, as S-198's frame showed them.
    private func accounts() -> RemoteAccountsState {
        let windows: [RemoteAccountsState.Figure] = [
            .init(window: .fiveHour, usedPercent: 62, source: .reported, resetsAt: now + 3900),
            .init(window: .weekly, usedPercent: 41, source: .estimated, resetsAt: now + 86_400 * 3 + 3600 * 4),
        ]
        return .init(host: studio, accounts: [
            .init(provider: .claudeCode, windows: windows, cooling: nil, paused: false, workers: 1),
            .init(provider: .codex, windows: windows, cooling: nil, paused: false, workers: 0),
        ], now: now)
    }

    private func page(_ typeSize: DynamicTypeSize, probe: LayoutProbe) -> some View {
        PadAccounts(accounts: accounts(), updated: now, stale: false,
                    control: { _ in AccountControl(enabled: true, outcome: nil) { _ in } }, refresh: {})
            .environment(\.dynamicTypeSize, typeSize)
            .environment(\.layoutProbe, probe)
    }

    /// The tablet's Accounts tab at `width` and `typeSize`: each card, its Pause button, its
    /// resets and the last update drawn inside the page. Returns the cards' and resets' frames.
    private func drawn(width: CGFloat, _ typeSize: DynamicTypeSize, name: String) throws
        -> (cards: [CGRect], resets: [[CGRect]]) {
        let probe = LayoutProbe()
        let size = CGSize(width: width, height: 2400)
        let view = page(typeSize, probe: probe)
        let shell = host(view, size: size)
        defer { shell.close() }
        let context = "\(Int(width)) pt, \(typeSize)"
        func inside(_ frame: CGRect, _ what: String) {
            #expect(frame.width > 0 && frame.minX >= -0.5 && frame.maxX <= width + 0.5,
                    "\(context): \(what) spans \(frame) of a \(width) pt page")
        }
        let update = try #require(probe.frames["remote.update"], "\(context): the last update is not drawn")
        inside(update, "the last update")
        var cards: [CGRect] = []
        var resets: [[CGRect]] = []
        for card in RemoteAccountsViewModel(remote: accounts()).cards {
            let frame = try #require(probe.frames[card.anchorName], "\(context): \(card.anchorName) not drawn")
            inside(frame, card.anchorName)
            let pause = try #require(probe.frames[card.anchorName + ".pause"], "\(context): \(card.name)'s Pause not drawn")
            inside(pause, "\(card.name)'s Pause")
            #expect(frame.insetBy(dx: -0.5, dy: -0.5).contains(pause), "\(context): \(card.name)'s Pause \(pause) leaves its card \(frame)")
            cards.append(frame)
            resets.append(try card.windows.map { figure in
                let reset = try #require(probe.frames["\(card.anchorName).reset.\(figure.kind.rawValue)"],
                                         "\(context): \(card.name) \(figure.kind) reset not drawn")
                inside(reset, "\(card.name)'s \(figure.kind) reset")
                return reset
            })
        }
        try capture(view, size: CGSize(width: width, height: 1400), name: name)
        return (cards, resets)
    }

    @Test func theCardsStackAtAnAccessibilitySizeOrANarrowWidthOnly() {
        #expect(PadAccounts.stacked(width: 820, typeSize: .accessibility5))
        #expect(PadAccounts.stacked(width: 1194, typeSize: .accessibility1))
        #expect(PadAccounts.stacked(width: 390, typeSize: .large))
        #expect(!PadAccounts.stacked(width: 820, typeSize: .large))
        #expect(!PadAccounts.stacked(width: 834, typeSize: .xxxLarge))
    }

    /// S-198's case: an iPad Air 11-inch in portrait, 820 pt, at the largest accessibility size.
    /// One column of cards, each window stacked under the last, all inside the page.
    @Test func atTheLargestSizeOn820PointsEveryCardAndPauseLiesInsideThePage() throws {
        let (cards, resets) = try drawn(width: 820, .accessibility5, name: "b49-pad-accounts-820-ax5")
        try #require(cards.count == 2)
        #expect(cards[1].minY >= cards[0].maxY, "the cards share a row: \(cards)")
        #expect(abs(cards[1].minX - cards[0].minX) < 0.5, "the cards are not one column: \(cards)")
        for windows in resets {
            try #require(windows.count == 2)
            #expect(windows[1].minY >= windows[0].maxY, "a card's windows share a row: \(windows)")
        }
    }

    /// B-08's case: 834 pt at the default size keeps two cards side by side, inside the page.
    @Test func atTheDefaultSizeOn834PointsTwoCardsStaySideBySideInsideThePage() throws {
        let (cards, _) = try drawn(width: 834, .large, name: "b49-pad-accounts-834-default")
        try #require(cards.count == 2)
        #expect(abs(cards[1].minY - cards[0].minY) < 0.5 && cards[1].minX >= cards[0].maxX, "\(cards)")
    }

    /// With `CROISQUESSEIN_CAPTURE_DIR` set, writes `view` in light and dark to that folder as
    /// `<name>-light.png` and `<name>-dark.png`, for a pull request's captures. Nothing otherwise.
    private func capture<V: View>(_ view: V, size: CGSize, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["CROISQUESSEIN_CAPTURE_DIR"] else { return }
        for dark in [false, true] {
            let shell = host(view.background(Palette.ground), size: size, dark: dark)
            defer { shell.close() }
            let content = try #require(shell.contentView)
            let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }
}
#endif
