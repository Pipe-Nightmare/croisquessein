import Foundation
import Testing
@testable import CroisquesseinUI
import CroisquesseinKit

@Suite struct PullRequestSettingsTests {
    @Test(arguments: ["en", "de", "es", "fr", "ja"])
    func fixtureAndInboxHaveLocalizedLabels(_ locale: String) throws {
        let bundle = try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
        typealias Strings = PullRequestSettingsSection.Strings
        for key in [
            Strings.title, Strings.command, Strings.updateCommand, Strings.updateLimit,
            Strings.placeholder, Strings.footer, Strings.updateHelp,
        ] {
            #expect(Strings.string(key, bundle: bundle) != key)
        }
        #expect(InboxItem.Kind.awaitingMerge.word(bundle: bundle) != "inbox.kind.awaitingMerge")
    }
}
