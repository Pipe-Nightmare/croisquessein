import CroisquesseinKit
import Foundation
import Testing
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Settings → Runs → Resuming (S-50): the wait limit and the hand-off limit, labelled in every locale.
@Suite struct RunResumeSettingsTests {
    typealias Strings = RunResumeSettingsSection.Strings

    @Test func theFieldsAreLabelledInEnglish() throws {
        let english = try localisation("en")
        #expect(Strings.string(Strings.titleKey, bundle: english) == "Resuming")
        #expect(Strings.string(Strings.handoffLimitKey, bundle: english) == "Hand-off limit")
    }

    @Test(arguments: ["es", "de", "fr", "ja"])
    func everyLabelIsTranslated(_ locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        for key in Strings.keys {
            let value = Strings.string(key, bundle: bundle)
            #expect(value != key && value != Strings.string(key, bundle: english), "\(key)")
        }
    }
}
