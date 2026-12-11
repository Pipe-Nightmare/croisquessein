import CroisquesseinKit
import Foundation
import Testing
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Settings → Runs → Outcomes (S-41): one field per outcome and the merge queue command, labelled
/// in every locale.
@Suite struct RunOutcomeSettingsTests {
    typealias Strings = RunOutcomeSettingsSection.Strings

    @Test func everyOutcomeHasALabelledFieldInEnglish() throws {
        let english = try localisation("en")
        #expect(Strings.string(Strings.titleKey, bundle: english) == "Outcomes")
        #expect(Strings.string(Strings.patternKey(.landed), bundle: english) == "Landed")
        #expect(Strings.string(Strings.mergeQueueKey, bundle: english) == "Merge queue command")
        #expect(Strings.keys.count == Outcome.allCases.count + 4)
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
