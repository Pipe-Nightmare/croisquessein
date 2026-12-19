import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

@Suite struct AppIdentityTests {
    @Test func theNameIsCroisquessein() {
        #expect(AppIdentity.name == "Croisquessein")
    }

    @Test func theWindowTitleComesFromTheName() {
        #expect(AppScenes.windowTitle == AppIdentity.name)
    }

    @Test func theMenuBarLabelComesFromTheName() {
        #expect(AppScenes.menuBarTitle == AppIdentity.name)
    }

    /// The app target composes its scenes from `AppScenes`, never from its own literals.
    @Test func theAppTitlesItsScenesFromAppScenes() throws {
        let source = try String(contentsOf: Repository.url("App/Croisquessein/CroisquesseinApp.swift"), encoding: .utf8)
        #expect(source.contains("Window(AppScenes.windowTitle, id: AppScenes.mainWindowID)"))
        // B-43: a window group opens a new window on every `openWindow`; the main window is single.
        #expect(!source.contains("WindowGroup"))
        #expect(source.contains(/\bMenuBarExtra\s*[({]/))
        #expect(source.contains("Label(AppScenes.menuBarTitle"))
        #expect(!source.contains("\"\(AppIdentity.name)\""))
    }

    /// The built app is called Croisquessein and carries the package version.
    @Test func theProjectBuildsCroisquesseinAtThePackageVersion() throws {
        let project = try String(
            contentsOf: Repository.url("App/Croisquessein.xcodeproj/project.pbxproj"), encoding: .utf8)
        let versions = project.matches(of: /MARKETING_VERSION = ([^;]+);/).map { String($0.1) }
        #expect(!versions.isEmpty)
        #expect(versions.allSatisfy { $0 == AppIdentity.version }, "\(versions)")
        #expect(project.contains("path = \(AppIdentity.name).app;"))
    }
}
