import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Settings → Checkouts (S-80): labelled in every locale, and the model keeps a refused folder's reason without
/// reading the service as unavailable.
@Suite @MainActor struct CheckoutSettingsSectionTests {
    typealias Strings = CheckoutSettingsSection.Strings

    @Test func theSectionIsLabelledInEnglish() throws {
        let english = try localisation("en")
        #expect(Strings.string(Strings.titleKey, bundle: english) == "Checkouts")
        #expect(Strings.refused("x does not exist", bundle: english) == "Not stored: x does not exist")
        #expect(Strings.warning("origin names a/b, not c/d", bundle: english)
            == "Stored, with a warning: origin names a/b, not c/d")
    }

    @Test(arguments: ["es", "de", "fr", "ja"])
    func everyLabelIsTranslated(_ locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        for key in Strings.keys {
            let value = Strings.string(key, bundle: bundle)
            #expect(value != key && value != Strings.string(key, bundle: english), "\(key)")
        }
        #expect(Strings.refused("why", bundle: bundle).contains("why"))
        #expect(Strings.warning("why", bundle: bundle).contains("why"))
    }

    @Test func aRefusedFolderKeepsItsReasonAndAStoredOneClearsIt() async throws {
        let store = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-checkouts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: store) }
        let repo = try await TempRepo.make()
        try await repo.git.run(["remote", "set-url", "origin", "https://github.com/example/alpha.git"], in: repo.clone)
        let service = RunService(folder: store, clock: ManualClock(), home: repo.folder, checkoutGit: repo.git)
        let model = MenuBarModel(client: ServiceClient(connector: InProcessServiceConnector(service: service)),
                                 defaultCLISearchPath: CLISearchPath(folders: []))
        await model.reload()
        let missing = repo.folder.appendingPathComponent("nowhere").path
        await model.setCheckout(repository: "example/alpha", folder: missing).value
        #expect(model.checkoutRefusals == ["example/alpha": "\(missing) does not exist"])
        #expect(model.checkouts == [])
        guard case .running = model.service else {
            Issue.record("a refusal read as the service being unavailable")
            return
        }
        await model.setCheckout(repository: "example/alpha", folder: repo.clone.path).value
        #expect(model.checkoutRefusals == [:])
        #expect(model.checkouts == [Checkout(repository: "example/alpha", folder: repo.clone.path)])
        await service.stop()
    }
}
