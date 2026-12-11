import CroisquesseinKit
import Foundation
import Testing
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Settings → Account rules (S-28): its labels name the account and the percentage in every locale.
@Suite struct AccountRulesSettingsTests {
    typealias Strings = AccountRulesSettingsSection.Strings

    @Test func theLabelsNameTheAccountAndTheReserveInEnglish() throws {
        let english = try localisation("en")
        #expect(Strings.reserve(.codex, 70, bundle: english) == "Codex reserve: 70%")
        #expect(Strings.pacing(.claudeCode, bundle: english) == "Pace Claude Code’s weekly usage")
        #expect(Strings.string(Strings.titleKey, bundle: english) == "Account rules")
        #expect(Strings.capacityGuess(.codex, .fiveHour, bundle: english) == "Codex five-hour capacity guess, in tokens")
        #expect(Strings.capacityGuess(.claudeCode, .weekly, bundle: english) == "Claude Code weekly capacity guess, in tokens")
    }

    @Test(arguments: ["es", "de", "fr", "ja"])
    func theCapacityGuessLabelsKeepTheAccount(_ locale: String) throws {
        let bundle = try localisation(locale)
        for window in UsageWindowKind.allCases {
            #expect(Strings.capacityGuess(.codex, window, bundle: bundle).contains("Codex"))
        }
    }

    @Test(arguments: ["es", "de", "fr", "ja"])
    func everyLabelIsTranslatedAndKeepsTheAccountAndPercentage(_ locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        let reserve = Strings.reserve(.codex, 70, bundle: bundle)
        #expect(reserve.contains("Codex") && reserve.contains("70") && reserve.contains("%"), "\(reserve)")
        #expect(Strings.pacing(.codex, bundle: bundle).contains("Codex"))
        for key in Strings.keys {
            let value = Strings.string(key, bundle: bundle)
            #expect(value != key && value != Strings.string(key, bundle: english), "\(key)")
        }
    }
}
