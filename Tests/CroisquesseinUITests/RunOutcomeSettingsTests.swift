import CroisquesseinKit
import Foundation
import Testing
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Settings → Runs: one field per outcome (S-41) and a separate Merge queues section (S-95).
@Suite struct RunOutcomeSettingsTests {
    typealias Strings = RunOutcomeSettingsSection.Strings
    typealias MergeStrings = MergeQueueSettingsSection.Strings

    @Test func everyOutcomeHasALabelledFieldInEnglish() throws {
        let english = try localisation("en")
        #expect(Strings.string(Strings.titleKey, bundle: english) == "Outcomes")
        #expect(Strings.string(Strings.patternKey(.landed), bundle: english) == "Landed")
        #expect(Strings.keys.count == Outcome.allCases.count + 2)
        #expect(MergeStrings.string("title", bundle: english) == "Merge queues")
        #expect(MergeStrings.string(MergeStrings.issueKey(.wrongKey), bundle: english) == "Identity mismatch")
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyLabelIsTranslated(_ locale: String) throws {
        let bundle = try localisation(locale)
        for key in Strings.keys {
            #expect(Strings.string(key, bundle: bundle) != key, "\(key)")
        }
        for key in MergeStrings.keys {
            #expect(MergeStrings.string(key, bundle: bundle) != MergeStrings.prefix + key, "\(key)")
        }
        for key in ["runSettings.outcomes.mergeQueue", "runSettings.outcomes.mergeQueue.prompt"] {
            #expect(Strings.string(key, bundle: bundle) == key)
        }
    }
}
