import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let mixedState = Repository.fixture("state/config-mixed.json")
private let english = Locale(identifier: "en")

private func snapshot(_ url: URL = mixedState) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

/// Counts each engine action it is asked for.
private actor CountingActions: ConfigActions {
    private(set) var rerenders = 0
    private(set) var canaryRuns = 0

    func rerender() async { rerenders += 1 }
    func rerunCanaries() async { canaryRuns += 1 }
}

/// A commit reader that never runs git.
private struct FixedCommit: SourceCommitReader {
    func commit(of folder: URL) async -> SourceCommit? { SourceCommit(sha: "0123abcd", dirty: false) }
}

@Suite struct ConfigViewModelTests {
    // MARK: Fail visible

    @Test func anUnconfiguredCodexCarriesTheAttentionRoleItsSymbolAndItsWordAndSortsFirst() throws {
        let model = ConfigViewModel(config: try snapshot().config, now: try snapshot().now)
        #expect(model.tools.map(\.provider) == [.codex, .claudeCode])
        let codex = try #require(model.tools.first)
        #expect(codex.status == .unconfigured)
        #expect(codex.needsAttention)
        #expect(codex.status.mark.role == StatusRole.attention.role)
        #expect(codex.status.mark.symbol == StatusRole.attention.symbol)
        #expect(codex.status.mark.word(bundle: try localisation("en")) == "Unconfigured")
        #expect(codex.getsNoWork)
        // Only the unconfigured tool is drawn in the attention role.
        let claude = try #require(model.tool(.claudeCode))
        #expect(!claude.needsAttention)
        #expect(claude.status == .due)
        #expect(claude.status.mark.role != StatusRole.attention.role)
    }

    @Test func toolsKeepProviderOrderWithinAStatus() {
        let config = ConfigState(tools: [
            ToolConfig(provider: .claudeCode, status: .unconfigured, reason: "the canary failed", lastRun: date("2026-12-10T14:00:00Z")),
            ToolConfig(provider: .codex, status: .unconfigured, reason: "the canary failed", lastRun: date("2026-12-10T14:00:00Z")),
        ])
        #expect(ConfigViewModel(config: config).tools.map(\.provider) == [.claudeCode, .codex])
    }

    // MARK: Render state

    @Test func aRefusedTargetShowsNotWrittenByCroisquesseinAndTheTargetPath() throws {
        let codex = try #require(ConfigViewModel(config: try snapshot().config).tool(.codex))
        #expect(codex.render == .refused(path: "/Users/example/.codex/AGENTS.md", refusal: .notWrittenByCroisquessein))
        #expect(codex.render.text(bundle: try localisation("en"), locale: english) == "Refused: not written by Croisquessein")
        #expect(codex.render.detail == "/Users/example/.codex/AGENTS.md")
        #expect(codex.render.mark.role == StatusRole.attention.role)
        // The render line already says why; the reason is not repeated above it.
        #expect(codex.reason == nil)
        // The canary is due once a render writes the target.
        #expect(codex.canary.state == .due)
    }

    @Test func eachRenderReasonIsReadAsARefusalOrAFailure() {
        func target(_ reason: String?, written: Bool = false) -> TargetState {
            TargetState(renderedAt: date("2026-12-10T14:00:00Z"), written: written, reason: reason, readsInPlace: false)
        }
        #expect(ConfigRenderLine.parse(nil) == .notRendered)
        #expect(ConfigRenderLine.parse(target(nil, written: true)) == .written)
        #expect(ConfigRenderLine.parse(target("not rendered: /h/.agents/skills/x is not a link made by Croisquessein"))
                == .refused(path: "/h/.agents/skills/x", refusal: .notALink))
        #expect(ConfigRenderLine.parse(target("not rendered: permission denied")) == .failed("permission denied"))
        #expect(ConfigRenderLine.parse(target("/s/CLAUDE.md does not import the canary file; add @x"))
                == .failed("/s/CLAUDE.md does not import the canary file; add @x"))
        #expect(ConfigRenderLine.parse(target(nil)) == .failed("not rendered"))
        #expect(ConfigRenderLine.parse(target("not rendered: ")) == .failed("not rendered"))
        #expect(ConfigRenderLine.failed("disk full").detail == "disk full")
        #expect(ConfigRenderLine.failed("disk full").mark.role == StatusRole.failed.role)
        #expect(ConfigRenderLine.written.detail == nil)
    }

    @Test func claudeCodeSaysItReadsItsRulesInPlace() throws {
        let model = ConfigViewModel(config: try snapshot().config)
        #expect(model.tool(.claudeCode)?.readsInPlace == true)
        #expect(model.tool(.codex)?.readsInPlace == false)
        #expect(model.tool(.claudeCode)?.render == .written)
    }

    // MARK: Canary

    @Test func aDueCanaryShowsItsNextAllowedTimeFromTheSnapshotsNow() throws {
        let state = try snapshot()
        let en = try localisation("en")
        func next(_ now: Date?) -> String? {
            ConfigViewModel(config: state.config, now: now).tool(.claudeCode)?.canary.nextAllowedText(bundle: en, locale: english)
        }
        // The fixture's now is 15:00 and the canary ran at 14:40, so the next may start at 15:10.
        #expect(next(state.now) == "Next run allowed in 10 minutes")
        #expect(next(date("2026-12-10T15:05:00Z")) == "Next run allowed in 5 minutes")
        #expect(next(date("2026-12-10T15:09:30Z")) == "Next run allowed in 1 minute")
        #expect(next(date("2026-12-10T15:10:00Z")) == "Can run now")
        // Without a now, the latest recorded moment (the render at 14:48) stands in, never the clock.
        #expect(next(nil) == "Next run allowed in 22 minutes")
        let claude = try #require(ConfigViewModel(config: state.config, now: state.now).tool(.claudeCode))
        #expect(claude.canary.state == .due)
        #expect(claude.canary.lastRunText(bundle: en, locale: english) == "Last run 20 minutes ago")
        #expect(ConfigViewModel(config: state.config, now: state.now).tool(.codex)?.canary
            .nextAllowedText(bundle: en, locale: english) == "Can run now")
    }

    @Test func aPassedCanaryIsConfiguredAndAFailedOneKeepsItsReason() {
        let ran = date("2026-12-10T14:00:00Z")
        let written = TargetState(renderedAt: ran, written: true, readsInPlace: false)
        let config = ConfigState(tools: [
            ToolConfig(provider: .claudeCode, status: .configured, lastRun: ran, nextAllowed: ran.addingTimeInterval(1800), target: written),
            ToolConfig(provider: .codex, status: .unconfigured, reason: "answered 'old-value'", lastRun: ran,
                       nextAllowed: ran.addingTimeInterval(1800), target: written),
        ])
        let model = ConfigViewModel(config: config, now: ran.addingTimeInterval(600))
        let claude = model.tool(.claudeCode)
        #expect(claude?.status == .configured)
        #expect(claude?.canary.state == .passed)
        #expect(claude?.canary.mark.role == StatusRole.landed.role)
        #expect(claude?.getsNoWork == false)
        let codex = model.tool(.codex)
        #expect(codex?.canary.state == .failed)
        #expect(codex?.reason == "answered 'old-value'")
        #expect(codex?.canary.mark.symbol == StatusRole.failed.symbol)
        #expect(model.tools.first?.provider == .codex)
    }

    @Test func beforeAnyRenderBothToolsReadNotRenderedAndTheSourceIsAbsent() throws {
        let model = ConfigViewModel(config: CroisquesseinSnapshot.empty.config)
        #expect(model.source == nil)
        #expect(model.tools.map(\.provider) == [.claudeCode, .codex])
        for row in model.tools {
            #expect(row.status == .notRendered)
            #expect(row.render == .notRendered)
            #expect(row.canary.state == .notRun)
            #expect(row.canary.lastRunText() == nil && row.canary.nextAllowedText() == nil)
        }
        // A canary rendered but never run is due, and not yet run.
        let rendered = ConfigViewModel(config: ConfigState(tools: [ToolConfig(provider: .codex, status: .due)]))
        #expect(rendered.tool(.codex)?.status == .due)
        #expect(rendered.tool(.codex)?.canary.state == .notRun)
    }

    // MARK: Source

    @Test func theSourceShowsItsPathCommitAndWhetherItWasClean() throws {
        let en = try localisation("en")
        let model = ConfigViewModel(config: try snapshot().config, now: try snapshot().now)
        let source = try #require(model.source)
        #expect(source.path == "/Users/example/claude-config")
        #expect(source.commit == "4f2c9e1a7b3d5c60e8f1a2b3c4d5e6f708192a3b")
        #expect(source.state == .clean)
        #expect(source.mark.word(bundle: en) == "Clean")
        #expect(ConfigStrings.rendered(age: source.age, bundle: en, locale: english) == "Rendered 12 minutes ago")
        #expect(ConfigStrings.rendered(age: 59, bundle: en, locale: english) == "Rendered just now")

        func row(_ commit: SourceCommit?) -> ConfigSourceRow? {
            ConfigViewModel(config: ConfigState(render: RenderRecord(
                source: "/s", renderedAt: date("2026-12-10T14:00:00Z"), commit: commit))).source
        }
        #expect(row(SourceCommit(sha: "abc", dirty: true))?.state == .dirty)
        #expect(row(SourceCommit(sha: "abc", dirty: true))?.mark.word(bundle: en) == "Uncommitted changes")
        #expect(row(nil)?.state == .notGit)
        #expect(row(nil)?.commit == nil)
        #expect(row(nil)?.mark.word(bundle: en) == "Not in a git repository")
        // A render with no now: its own time stands in, so its age is 0.
        #expect(row(nil)?.age == 0)
    }

    // MARK: Actions

    @Test func reRenderAndReRunCanariesEachCallTheirEngineActionOnce() async {
        let actions = CountingActions()
        await ConfigAction.rerender.perform(with: actions)
        #expect(await actions.rerenders == 1)
        #expect(await actions.canaryRuns == 0)
        await ConfigAction.rerunCanaries.perform(with: actions)
        #expect(await actions.rerenders == 1)
        #expect(await actions.canaryRuns == 1)
        #expect(ConfigAction.allCases.map { ConfigStrings.string($0.titleKey) } == ["Re-render", "Re-run canaries"])
    }

    @Test(.timeLimit(.minutes(1)))
    func theEngineActionsRenderThePipelineOnceAndAskEachToolsCanaryOnce() async throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("croisquessein-configview-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source", isDirectory: true)
        let home = folder.appendingPathComponent("home", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        try manager.copyItem(at: Repository.fixture("source"), to: source)
        let store = try Store(folder: folder.appendingPathComponent("store", isDirectory: true))
        let clock = ManualClock(now: date("2026-12-10T12:00:00Z"))
        let pipeline = ConfigPipeline(
            settings: ConfigSettings(sourceFolder: source.path), home: home, store: store, clock: clock,
            events: FakeFileEvents(), commits: FixedCommit())
        let checker = CanaryChecker(store: store, clock: clock, adapters: [], scratch: folder)
        let actions = ConfigEngineActions(pipeline: pipeline, checker: checker)

        await actions.rerender()
        #expect(await pipeline.renders.count == 1)
        var written: [Provider] = []
        for provider in Provider.allCases where try await store.canaryRecord(provider).expected != nil {
            written.append(provider)
        }
        #expect(!written.isEmpty)

        await actions.rerunCanaries()
        for provider in written {
            // No CLI is given, so each canary runs once and fails naming the missing CLI.
            let last = try #require(try await store.canaryRecord(provider).last)
            #expect(last.ranAt == clock.now)
            #expect(last.reason?.contains("was not found") == true)
        }
        // Inside 30 minutes a second press launches nothing new.
        clock.advance(by: .seconds(60))
        await actions.rerunCanaries()
        for provider in written {
            #expect(try await store.canaryRecord(provider).last?.ranAt == date("2026-12-10T12:00:00Z"))
        }
        // With no engine parts, both do nothing.
        let none = ConfigEngineActions(pipeline: nil, checker: nil)
        await none.rerender()
        await none.rerunCanaries()
        await store.close()
    }

    // MARK: Strings

    @Test func everyConfigStringHasAllFiveLocales() throws {
        let table = Repository.url("Sources/CroisquesseinUI/Resources/Config.xcstrings")
        #expect(try missingValues(in: table).isEmpty)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: table)) as? [String: Any])
        let keys = try #require(root["strings"] as? [String: Any]).keys.sorted()
        #expect(keys.count > 20)
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            for key in keys {
                let value = ConfigStrings.string(key, bundle: bundle)
                #expect(value != key && !value.isEmpty, "\(locale): \(key)")
            }
            let words = [ConfigToolStatus.unconfigured, .due, .configured, .notRendered].map { $0.mark.word(bundle: bundle) }
            #expect(Set(words).count == words.count, "\(locale): \(words)")
            #expect(ConfigStrings.refusal(.notWrittenByCroisquessein, bundle: bundle).contains("Croisquessein"), "\(locale)")
        }
    }

    @Test(arguments: [
        ("de", "Abgelehnt: nicht von Croisquessein geschrieben"),
        ("es", "Rechazado: no escrito por Croisquessein"),
        ("fr", "Refusé : non écrit par Croisquessein"),
        ("ja", "拒否：Croisquessein が書いたものではありません"),
    ])
    func theRefusedLineReadsInEachLocale(locale: String, expected: String) throws {
        let line = ConfigRenderLine.refused(path: "/p", refusal: .notWrittenByCroisquessein)
        #expect(line.text(bundle: try localisation(locale), locale: Locale(identifier: locale)) == expected)
    }
}

/// The Config view as captured: the catalog entry, and the pixels its roles draw.
@MainActor @Suite struct ConfigCaptureTests {
    private func count(_ color: HexColor, in bitmap: CaptureBitmap) -> Int {
        var total = 0
        for i in stride(from: 0, to: bitmap.pixels.count, by: 4)
        where bitmap.pixels[i] == color.red && bitmap.pixels[i + 1] == color.green && bitmap.pixels[i + 2] == color.blue
            && bitmap.pixels[i + 3] == 255 {
            total += 1
        }
        return total
    }

    @Test func theConfigViewIsAMainViewInTheCatalog() throws {
        let entry = try #require(ViewCatalog.entry(named: "config"))
        guard case .sidebar(let title, let symbol) = entry.placement else {
            Issue.record("the Config view is a main view")
            return
        }
        #expect(title() == "Configuration")
        #expect(symbol == "slider.horizontal.3")
        #expect(ViewCatalog.mainViews.map(\.name).contains("config"))
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func theMixedCaptureDrawsCodexInTheAttentionRoleOnTheGround(appearance: CaptureAppearance) throws {
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let bitmap = try #require(Capture.render(view: "config", snapshot: try snapshot(), appearance: appearance))
        // Codex's stripe and ring, its symbol and the refused line's symbol.
        #expect(count(StatusRole.attention.role.value(in: scheme), in: bitmap) > 2000, "\(appearance)")
        // Both account hues mark their tools; Claude Code's due canary and the clean source draw their roles.
        for role in [Palette.accountClaudeCode, Palette.accountCodex, StatusRole.waiting.role, StatusRole.landed.role] {
            #expect(count(role.value(in: scheme), in: bitmap) > 100, "\(role) in \(appearance)")
        }
        // The buttons are drawn on raised, and the panels on surface.
        #expect(count(Palette.raised.value(in: scheme), in: bitmap) > 5000)
        #expect(count(Palette.surface.value(in: scheme), in: bitmap) > 100_000)
        let corner = bitmap.rgba(x: 4, y: bitmap.height - 4)
        let ground = Palette.ground.value(in: scheme)
        #expect(Int((corner.r * 255).rounded()) == Int(ground.red) && Int((corner.b * 255).rounded()) == Int(ground.blue))
    }

    @Test func theEmptyStateCapturesWithNoAttention() throws {
        let bitmap = try #require(Capture.render(view: "config", snapshot: .empty, appearance: .light))
        #expect(count(StatusRole.attention.role.value(in: .light), in: bitmap) == 0)
        #expect(count(Palette.surface.value(in: .light), in: bitmap) > 10_000)
    }

    @Test func theSameStateCapturedTwiceIsPixelIdentical() throws {
        let state = try snapshot()
        let first = Capture.render(view: "config", snapshot: state, appearance: .dark)
        let second = Capture.render(view: "config", snapshot: state, appearance: .dark)
        #expect(first != nil && first == second)
    }
}
