#if canImport(AppKit)
import AppKit
import CroisquesseinRemote
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinRemoteUI

/// Every locale the account cards ship in.
private let locales = ["en", "es", "de", "fr", "ja"]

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

/// B-08: a two-unit reset on a tablet account card reads whole, wrapping rather than cut.
@MainActor @Suite struct AccountResetTests {
    private let studio = StudioIdentity(version: StudioClient.version, name: "Fixture Studio")
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private func localisation(_ locale: String) throws -> AccountCardLocalisation {
        let path = try #require(AccountCapacityStrings.resources.path(forResource: locale, ofType: "lproj"))
        return AccountCardLocalisation(bundle: try #require(Bundle(path: path)), locale: Locale(identifier: locale))
    }

    /// Both accounts with both windows known, each reset two units away: 1 hour 5 minutes and
    /// 3 days 4 hours, as S-104's frame showed them cut.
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

    /// The height `text` needs, wrapped at `width`, as a reset draws it.
    private func needed(_ text: String, width: CGFloat) -> CGFloat {
        NSHostingView(rootView: Text(verbatim: text).typeStyle(.body).frame(width: width)
            .fixedSize(horizontal: false, vertical: true)).fittingSize.height
    }

    /// `text` on one line, as a reset draws it.
    private func oneLine(_ text: String) -> CGSize {
        NSHostingView(rootView: Text(verbatim: text).typeStyle(.body).fixedSize()).fittingSize
    }

    /// Checks each reset `probe` saw is drawn at the height its whole text needs at its width,
    /// inside `width`, and returns the resets that had to wrap.
    private func checkWhole(_ probe: LayoutProbe, _ localised: AccountCardLocalisation, width: CGFloat,
                            context: String) throws -> [String] {
        var wrapped: [String] = []
        for card in RemoteAccountsViewModel(remote: accounts()).cards {
            for figure in card.windows {
                let text = AccountCapacityStrings.reset(figure, now: now, bundle: localised.bundle,
                                                        locale: localised.locale)
                #expect(text.hasSuffix("…") == false && !text.contains("%@"), "\(context): \(text)")
                let name = "\(card.anchorName).reset.\(figure.kind.rawValue)"
                let frame = try #require(probe.frames[name], "\(context): \(name) not drawn")
                let whole = needed(text, width: frame.width)
                #expect(frame.height >= whole - 1, "\(context): \"\(text)\" drawn \(frame.height) pt of \(whole)")
                #expect(frame.minX >= 0 && frame.maxX <= width + 0.5, "\(context): \"\(text)\" spans \(frame)")
                if oneLine(text).width > frame.width + 1 {
                    #expect(frame.height > oneLine(text).height + 1, "\(context): \"\(text)\" kept to one line")
                    wrapped.append(text)
                }
            }
        }
        return wrapped
    }

    /// The tablet's Accounts tab at 834 pt, two cards side by side, two windows to a card: every
    /// reset reads whole in every locale, and the long ones take a second line.
    @Test func everyTwoUnitResetReadsWholeOnTheTabletInEveryLocale() throws {
        var wrapped: [String: [String]] = [:]
        for locale in locales {
            let localised = try localisation(locale)
            let probe = LayoutProbe()
            let size = CGSize(width: 834, height: 1194)
            let view = PadAccounts(accounts: accounts(), updated: now, stale: false, refresh: {})
                .environment(\.accountCardLocalisation, localised).environment(\.layoutProbe, probe)
            let shell = host(view, size: size)
            defer { shell.close() }
            wrapped[locale] = try checkWhole(probe, localised, width: size.width, context: "\(locale), 834 pt")
            try capture(view, size: size, name: "b08-pad-accounts-834-\(locale)")
        }
        // The case under repair is drawn: at 834 pt two-unit resets need a second line.
        #expect(wrapped.values.contains { !$0.isEmpty }, "no reset needed to wrap: \(wrapped)")
    }

    /// The same cards where the text is far wider than its column, as the tablet's largest
    /// Dynamic Type sets it (53 pt body against these cards' 13 pt on the Mac): stacked windows
    /// at a quarter of a half-width card. Every reset still reads whole.
    @Test func everyResetReadsWholeWhenTheTextOutgrowsItsColumn() throws {
        for locale in locales {
            let localised = try localisation(locale)
            let probe = LayoutProbe()
            let size = CGSize(width: 120, height: 2400)
            let list = RemoteAccountsList(model: RemoteAccountsViewModel(remote: accounts()), compact: true)
                .environment(\.accountCardLocalisation, localised).environment(\.layoutProbe, probe)
                .frame(width: size.width).fixedSize(horizontal: false, vertical: true)
            let shell = host(list, size: size)
            defer { shell.close() }
            let wrapped = try checkWhole(probe, localised, width: size.width, context: "\(locale), 120 pt")
            #expect(wrapped.count == 4, "\(locale): \(wrapped)")
        }
    }

    /// With `CROISQUESSEIN_CAPTURE_DIR` set, writes `view` in light and dark to that folder as
    /// `<name>-light.png` and `<name>-dark.png`, for a pull request's captures. Nothing otherwise.
    private func capture<V: View>(_ view: V, size: CGSize, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["CROISQUESSEIN_CAPTURE_DIR"] else { return }
        for dark in [false, true] {
            // On the app's ground, which the scene draws behind the tab.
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
