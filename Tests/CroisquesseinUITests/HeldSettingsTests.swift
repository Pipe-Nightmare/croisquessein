import CroisquesseinKit
import Foundation
import Testing
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Settings → Held results (S-73), and the held outcome's field in Settings → Runs → Outcomes,
/// labelled in every locale.
@Suite struct HeldSettingsTests {
    typealias Strings = HeldSettingsSection.Strings

    @Test func theSectionAndTheHeldOutcomeAreLabelledInEnglish() throws {
        let english = try localisation("en")
        #expect(Strings.string(Strings.titleKey, bundle: english) == "Held results")
        #expect(Strings.string(Strings.instructionKey, bundle: english) == "Brief instruction")
        #expect(Strings.string(Strings.patternsKey, bundle: english) == "Tracker files")
        #expect(RunOutcomeSettingsSection.Strings.string(
            RunOutcomeSettingsSection.Strings.patternKey(.held), bundle: english) == "Held")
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
