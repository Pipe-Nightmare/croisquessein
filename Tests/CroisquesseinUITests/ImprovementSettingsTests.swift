import CroisquesseinKit
import Foundation
import Testing
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Settings → Improvements (S-60), labelled in every locale.
@Suite struct ImprovementSettingsTests {
    typealias Strings = ImprovementSettingsSection.Strings

    @Test func theSectionIsLabelledInEnglishAndShowsTheFactor() throws {
        let english = try localisation("en")
        #expect(Strings.string(Strings.titleKey, bundle: english) == "Improvements")
        #expect(Strings.string(Strings.factorKey, bundle: english) == "Flag factor")
        #expect(ImprovementSettingsSection.factorText(ImprovementSettings().flagFactor) == "2×")
        #expect(ImprovementSettings.flagFactorRange.contains(ImprovementSettings.defaultFlagFactor))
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
