import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

/// workspace-156 (the Settings fixture) with workspace-155's stored setup: every part of
/// Configuration filled, example/gamma's checkout among them.
private func workspace() throws -> CroisquesseinSnapshot {
    var state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/workspace-156.json")))
    state.config = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/workspace-155.json"))).config
    return state
}

/// The same, after example/gamma's project has gone: its checkout is no longer stored.
private func withoutGamma() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-175.json")))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// `view` in a real AppKit window of `size`, laid out until it settles, reporting to `probe`.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView

    init(_ view: some View, size: CGSize = CGSize(width: 1107, height: 748)) {
        let host = NSHostingView(rootView: AnyView(view.environment(\.layoutProbe, probe)))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        settle()
    }

    func settle() {
        for _ in 0..<6 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func height(_ name: String) -> CGFloat? { probe.frames[name]?.height }
    func close() { shell.close() }
}

/// S-175: Settings keeps the installation's own controls first and links each setting kept
/// elsewhere to its exact section; Configuration finds settings by name without losing what was
/// typed, opens the field a link names and says when it has gone; Back returns to the caller.
@Suite @MainActor struct Polish175Tests {
    // MARK: Settings

    @Test func settingsPutsQuietHoursLoginAndDevicesBeforeCompactRelatedLinks() throws {
        // Notifications (with quiet hours) and the service (with starting at login) come first;
        // connected devices are mounted after them, then the related links.
        #expect(SettingsPart.installation == [.notifications, .service])
        #expect(SettingsPart.related == [.accountRules, .configuration])
        #expect(RelatedSetting.allCases == [.accountLimits, .tools, .workSource, .prompts, .execution, .landing,
                                            .integrations])
        // Account limits open Accounts directly, at Rules.
        #expect(RelatedSetting.accountLimits.route() == SettingRoute(view: "accounts", item: AccountRulesPanel.anchor))
        #expect(RelatedSetting.accountLimits.part == .accountRules)
        let configuration: [RelatedSetting: String] = [
            .tools: ConfigSetupModel.toolsAnchor, .workSource: ConfigSetupModel.workSourceAnchor,
            .prompts: ConfigSetupModel.promptsAnchor, .execution: ConfigGroup.execution.anchor,
            .landing: ConfigGroup.landing.anchor, .integrations: ConfigGroup.integrations.anchor,
        ]
        let setup = ConfigSetupModel(config: try workspace().config)
        for (link, anchor) in configuration {
            let route = link.route()
            #expect(route.view == Navigation.configuration && route.item == anchor && route.label == link.title())
            // Every link names a place Configuration holds.
            if case .vanished = setup.target(anchor) { Issue.record("\(link) names nothing") }
            #expect(setup.target(anchor) != nil, "\(link)")
        }
        // The related links draw as a compact form section in both Settings.
        let form = NSHostingView(rootView: Form { RelatedSettingsSection(follow: { _ in }) }.formStyle(.grouped))
        form.layoutSubtreeIfNeeded()
        #expect(form.fittingSize.height > 0)
        let capture = Shown(InstallationSettingsCapture(state: InstallationCaptureState()), size: CGSize(width: 900, height: 1200))
        defer { capture.close() }
        #expect(capture.host.fittingSize.width > 0)
    }

    @Test func bothSettingsOpenTheSamePlaceAndBackReturnsToEach() throws {
        for fromWindow in [false, true] {
            let navigation = Navigation()
            // The sidebar's Settings, or the Settings window while the main window shows Activity.
            navigation.show(fromWindow ? Navigation.activity : Navigation.settings)
            navigation.follow(RelatedSetting.prompts.route(), link: RelatedSetting.prompts.rawValue,
                              fromSettingsWindow: fromWindow)
            #expect(navigation.view == Navigation.configuration && navigation.item == ConfigSetupModel.promptsAnchor)
            #expect(SettingsReturnLink.shows(in: navigation))
            let caller = try #require(navigation.returnFromRoute())
            #expect(caller.settingsWindow == fromWindow && caller.link == "prompts")
            #expect(navigation.view == (fromWindow ? Navigation.activity : Navigation.settings))
            #expect(navigation.returnedTo == caller && navigation.routeReturn == nil)
            #expect(SettingsReturnLink.title(caller) == "Back to Settings")
            // A second Back has nowhere to go and moves nothing.
            #expect(navigation.returnFromRoute() == nil && navigation.view == caller.view)
        }
        // Account limits: Accounts at Rules, Back to Settings.
        let navigation = Navigation(view: Navigation.settings)
        navigation.follow(RelatedSetting.accountLimits.route(), link: "accountLimits")
        #expect(navigation.view == "accounts" && navigation.item == AccountRulesPanel.anchor)
        #expect(SettingsReturnLink.shows(in: navigation))
        navigation.returnFromRoute()
        #expect(navigation.view == Navigation.settings && navigation.item == nil)
        // Without a route Back takes no room, not even a stack's spacing, as Accounts mounts it.
        let stack = NSHostingView(rootView: VStack(spacing: 18) {
            SettingsReturnLink()
            Color.clear.frame(width: 10, height: 10)
        }.environment(\.navigation, navigation))
        stack.layoutSubtreeIfNeeded()
        #expect(stack.fittingSize.height == 10)
    }

    @Test func leavingAnyOtherWayForgetsTheCallerAndProjectsReturnsToItsRow() {
        let navigation = Navigation(view: Navigation.settings)
        navigation.follow(.workSource, link: "workSource")
        navigation.show(Navigation.metrics)
        #expect(navigation.routeReturn == nil && navigation.returnFromRoute() == nil)
        #expect(navigation.view == Navigation.metrics)
        // An Inbox failed check opening Configuration is not a Settings route either.
        navigation.follow(.workSource, link: "workSource")
        navigation.show(Navigation.configuration, item: Provider.codex.rawValue)
        #expect(!SettingsReturnLink.shows(in: navigation))

        // Projects publishing a prompt link: Back is to Projects at its selected row.
        let projects = Navigation()
        projects.show(Navigation.projects)
        projects.item = "alpha/S-1"
        projects.configSearch = "landing"
        projects.follow(.prompt(.slice, label: "Slice"))
        #expect(projects.item == "prompt.slice" && projects.configSearch.isEmpty)
        let caller = projects.routeReturn?.caller
        #expect(caller.map { SettingsReturnLink.title($0) } == "Back to Projects")
        projects.returnFromRoute()
        #expect(projects.view == Navigation.projects && projects.item == "alpha/S-1")
    }

    // MARK: Routes to a field

    @Test func aLinkNamesTheExactPromptClassOrWorkSourceAndAGoneTargetIsSaidToBeGone() throws {
        let setup = ConfigSetupModel(config: try workspace().config)
        #expect(SettingRoute.prompt(.slice).item == "prompt.slice")
        #expect(setup.target("prompt.slice") == .field("prompt.slice", block: ConfigSetupModel.promptsAnchor))
        #expect(setup.target("prompt.refactor") == .field("prompt.refactor", block: ConfigSetupModel.promptsAnchor))
        #expect(setup.target(ConfigSetupModel.workSourceAnchor) == .block(ConfigSetupModel.workSourceAnchor))
        #expect(setup.target("work.queue") == .field("work.queue", block: ConfigSetupModel.workSourceAnchor))
        #expect(setup.target("checkout.example/gamma") == .field("checkout.example/gamma", block: "config.checkouts"))
        #expect(setup.target(ConfigSetupModel.toolsAnchor) == .area(ConfigSetupModel.toolsAnchor))
        // Older links keep landing: a tool, a group's anchor and Accounts' bare group name.
        #expect(setup.target("codex") == .tool(.codex))
        #expect(ConfigTarget.tool(.codex).anchor(live: false) == ToolHealthSection.anchor(.codex))
        #expect(setup.target(ConfigGroup.landing.anchor) == .group(.landing))
        #expect(setup.target("integrations") == .group(.integrations))
        // A run section's field scrolls to the section where the live editors have no field anchors.
        let runaway = ConfigTarget.field("runaway.leaseCommand", block: "config.run.runaway")
        #expect(setup.target("runaway.leaseCommand") == runaway)
        #expect(runaway.anchor(live: true) == "config.run.runaway" && runaway.anchor(live: false) == "runaway.leaseCommand")
        #expect(runaway.runSection == .runaway && runaway.fieldTarget == "runaway.leaseCommand")
        // Gone: a removed project's checkout, an unknown prompt class, a section that went.
        let gone = ConfigSetupModel(config: try withoutGamma().config)
        #expect(gone.target("checkout.example/gamma") == .vanished("checkout.example/gamma"))
        #expect(setup.target("prompt.unknown") == .vanished("prompt.unknown"))
        #expect(setup.target("config.somethingElse")?.anchor(live: false) == nil)
        // Without a stored setup nothing can be checked, so nothing is called gone.
        #expect(ConfigSetupModel(config: ConfigState()).target("checkout.example/gamma") == nil)
        #expect(setup.target(nil) == nil && setup.target("") == nil)
    }

    @Test func theCaptureRingsTheLinkedFieldOrSaysItHasGone() throws {
        let entry = try #require(ViewCatalog.entry(named: "polish-175"))
        let found = Shown(entry.makeView(try workspace()).environment(\.drawsForCapture, true),
                          size: CGSize(width: 1280, height: 800))
        defer { found.close() }
        #expect(found.probe.frames["route.back"] != nil && found.probe.frames["config.target"] != nil,
                "\(found.probe.frames.keys.sorted())")
        #expect(found.probe.frames["config.vanished"] == nil && found.probe.frames["config.search.none"] == nil)
        #expect((found.height("field.checkout.example/gamma") ?? 0) > 20)
        // Back sits above the title, and nothing is clipped beside the search.
        let back = try #require(found.probe.frames["route.back"])
        let search = try #require(found.probe.frames["config.search"])
        #expect(back.maxY < search.minY)

        let gone = Shown(entry.makeView(try withoutGamma()).environment(\.drawsForCapture, true),
                         size: CGSize(width: 1280, height: 800))
        defer { gone.close() }
        #expect(gone.probe.frames["config.vanished"] != nil && gone.probe.frames["config.search.none"] != nil)
        #expect(gone.probe.frames["config.target"] == nil && gone.probe.frames["config.search.count"] == nil)
    }

    // MARK: Search

    @Test func aSearchFindsSectionsAndFieldsAcrossEveryArea() throws {
        let english = try localisation("en")
        let setup = ConfigSetupModel(config: try workspace().config)
        let entries = setup.entries(bundle: english)
        #expect(Set(entries.map(\.area)) == Set(ConfigArea.allCases))
        // An area's heading finds its fields: every prompt class, and nothing else.
        let prompts = setup.search("prompts", bundle: english)
        #expect(prompts.count == ConfigSetupModel.promptClasses.count)
        #expect(prompts.areas == [.prompts] && prompts.blocks == [ConfigSetupModel.promptsAnchor])
        let landing = setup.search("  LANDING ", bundle: english)
        #expect(landing.areas == [.landing] && landing.count == entries.filter { $0.area == .landing }.count)
        // Every word must match; a section title or a field label is enough.
        let source = setup.search("work queue", bundle: english)
        #expect(source.fields == ["work.queue"] && source.blocks == [ConfigSetupModel.workSourceAnchor])
        let gamma = setup.search("gamma", bundle: english)
        #expect(gamma.fields == ["checkout.example/gamma", "remoteCI.runner.example/gamma"], "\(gamma.fields)")
        #expect(gamma.hides(area: .tools) && !gamma.hides(area: .sources) && !gamma.hides(area: .integrations))
        #expect(setup.search("execution", bundle: english).areas == [.execution])
        #expect(setup.search("tools", bundle: english).areas.contains(.tools))
        // Accents and case do not matter: German "Ausführung" is found as typed without them.
        let german = setup.search("ausfuhrung", bundle: try localisation("de"), locale: Locale(identifier: "de"))
        #expect(german.areas == [.execution], "\(german.areas)")
        // Nothing typed finds everything; something absent finds nothing and hides every block.
        #expect(!setup.search("   ", bundle: english).isActive && !setup.search("", bundle: english).hides(block: "config.prompts"))
        let none = setup.search("zzz", bundle: english)
        #expect(none.foundNothing && none.count == 0 && ConfigArea.allCases.allSatisfy(none.hides(area:)))
    }

    @Test func aSearchCollapsesFieldsWithoutRemovingThemAndClearRestoresThem() throws {
        let navigation = Navigation(view: Navigation.settings)
        navigation.follow(RelatedSetting.prompts.route(), link: "prompts")
        let shown = Shown(ConfigView(snapshot: try workspace()).environment(\.navigation, navigation))
        defer { shown.close() }
        let slice = "shown.prompt.slice", queue = "shown.work.queue"
        #expect((shown.height(slice) ?? 0) > 20 && (shown.height(queue) ?? 0) > 20)
        #expect(shown.probe.frames["config.target"] != nil)

        navigation.configSearch = "zzz"
        shown.settle()
        // Still mounted, so a typed value in either survives, but drawn at no height.
        #expect(shown.height(slice).map { $0 < 1 } == true && shown.height(queue).map { $0 < 1 } == true)
        #expect(shown.probe.frames["config.search.none"] != nil)

        navigation.configSearch = "slice"
        shown.settle()
        #expect((shown.height(slice) ?? 0) > 20 && shown.height(queue).map { $0 < 1 } == true)

        navigation.configSearch = ""
        shown.settle()
        #expect((shown.height(slice) ?? 0) > 20 && (shown.height(queue) ?? 0) > 20)
        // The route stays while searching: Back is still offered.
        #expect(SettingsReturnLink.shows(in: navigation))
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyNewLabelReadsInEachLanguageWithItsCount(locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        let words = Locale(identifier: locale)
        for key in PolishSetupStrings.keys {
            let value = PolishSetupStrings.text(key, bundle: bundle)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
            // French calls Configuration by the English word; everything else is translated. The
            // count is a plural format, compared below once formatted.
            if locale != "en", key != "setup.where.configuration", key != "setup.search.count" {
                #expect(value != PolishSetupStrings.text(key, bundle: english), "\(locale): \(key) \(value)")
            }
        }
        for count in [0, 1, 3] {
            let found = PolishSetupStrings.found(count, bundle: bundle, locale: words)
            #expect(!found.contains("%") && (count == 0 || found.contains("\(count)")), "\(locale) \(found)")
        }
        #expect(PolishSetupStrings.found(0, bundle: bundle, locale: words) != PolishSetupStrings.found(1, bundle: bundle, locale: words))
        if locale != "en" {
            #expect(PolishSetupStrings.found(3, bundle: bundle, locale: words) != PolishSetupStrings.found(3, bundle: english))
        }
        let settings = WorkspaceStrings.text("workspace.settings", bundle: bundle)
        #expect(PolishSetupStrings.back(to: settings, bundle: bundle).contains(settings))
        #expect(PolishSetupStrings.foundNothing("gamma", bundle: bundle).contains("gamma"))
        #expect(PolishSetupStrings.vanished("example/gamma", bundle: bundle).contains("example/gamma"))
        #expect(!PolishSetupStrings.vanished(nil, bundle: bundle).contains("%"))
        // Each link's visible title and spoken name, distinct from the others.
        let titles = RelatedSetting.allCases.map { $0.title(bundle: bundle) }
        #expect(Set(titles).count == titles.count, "\(locale): \(titles)")
        for link in RelatedSetting.allCases {
            let spoken = PolishSetupStrings.open(link.title(bundle: bundle), in: link.place(bundle: bundle), bundle: bundle)
            #expect(spoken.contains(link.title(bundle: bundle)) && spoken.contains(link.place(bundle: bundle)) && !spoken.contains("%"))
        }
        // Configuration is called one thing, never the word for Settings.
        let title = ConfigStrings.string("config.title", bundle: bundle)
        #expect(title == PolishSetupStrings.text("setup.where.configuration", bundle: bundle), "\(locale)")
        #expect(title != settings, "\(locale)")
        #expect(!WorkspaceStrings.text("workspace.config.shortcut.open", bundle: bundle).contains(settings))
        if locale == "en" {
            #expect(PolishSetupStrings.found(0, bundle: bundle) == "No settings match")
            #expect(PolishSetupStrings.found(1, bundle: bundle) == "1 setting matches")
            #expect(PolishSetupStrings.found(3, bundle: bundle) == "3 settings match")
            #expect(title == "Configuration" && SettingsReturnLink.title(
                RouteCaller(view: nil, item: nil, link: nil, settingsWindow: true), bundle: bundle) == "Back to Settings")
        }
    }
}
