import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

/// The five locales every user-facing string carries.
let requiredLocales = ["en", "es", "de", "fr", "ja"]

/// One key that lacks a value in one locale.
struct MissingValue: Equatable, CustomStringConvertible {
    let table: String
    let key: String
    let locale: String
    var description: String { "\(table): '\(key)' has no \(locale) value" }
}

/// Every key in a string catalog that lacks a value in one of `requiredLocales`. A value is a
/// non-empty `stringUnit`, or variations (plural, device) whose every case has one.
func missingValues(in catalog: URL) throws -> [MissingValue] {
    let data = try Data(contentsOf: catalog)
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let strings = root["strings"] as? [String: Any] ?? [:]
    let table = catalog.lastPathComponent
    var missing: [MissingValue] = []
    for key in strings.keys.sorted() {
        let entry = strings[key] as? [String: Any] ?? [:]
        let localizations = entry["localizations"] as? [String: Any] ?? [:]
        for locale in requiredLocales where !hasValue(localizations[locale]) {
            missing.append(MissingValue(table: table, key: key, locale: locale))
        }
    }
    return missing
}

private func hasValue(_ node: Any?) -> Bool {
    guard let node = node as? [String: Any] else { return false }
    if let unit = node["stringUnit"] as? [String: Any] {
        return !((unit["value"] as? String) ?? "").isEmpty
    }
    if let variations = node["variations"] as? [String: Any], !variations.isEmpty {
        return variations.values.allSatisfy { kind in
            guard let cases = kind as? [String: Any], !cases.isEmpty else { return false }
            return cases.values.allSatisfy(hasValue)
        }
    }
    return false
}

@Suite struct LocalisationTests {
    static let tablesFolder = Repository.url("Sources/CroisquesseinUI/Resources")

    static func tables() throws -> [URL] {
        try [tablesFolder, Repository.url("Sources/CroisquesseinRemoteUI/Resources")].flatMap {
            try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
        }
            .filter { $0.pathExtension == "xcstrings" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @Test func everyKeyInEveryTableHasAllFiveLocales() throws {
        let tables = try Self.tables()
        #expect(tables.map(\.lastPathComponent).contains("App.xcstrings"))
        for table in tables {
            let missing = try missingValues(in: table)
            #expect(missing.isEmpty, "\(missing)")
        }
    }

    @Test func aTableMissingJapaneseForOneKeyFailsNamingTheKey() throws {
        let missing = try missingValues(in: Repository.fixture("strings/missing-ja.xcstrings"))
        #expect(missing == [MissingValue(table: "missing-ja.xcstrings", key: "fixture.missingJapanese", locale: "ja")])
        #expect(missing.first?.description.contains("fixture.missingJapanese") == true)
    }

    @Test func emptyWindowStringResolvesFromThePackageBundleInEnglish() throws {
        let english = try #require(Bundle.module.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(EmptyWindow.Strings.noWorkSource(bundle: english) == "No work source set yet")
    }

    @Test(arguments: [
        ("es", "Aún no hay ninguna fuente de trabajo"),
        ("de", "Noch keine Arbeitsquelle festgelegt"),
        ("fr", "Aucune source de travail définie"),
        ("ja", "作業ソースはまだ設定されていません"),
    ])
    func emptyWindowStringResolvesInEachLocale(locale: String, expected: String) throws {
        let folder = try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(EmptyWindow.Strings.noWorkSource(bundle: folder) == expected)
    }

    @Test func defaultLookupUsesThePackageBundleNotTheKey() {
        let value = EmptyWindow.Strings.noWorkSource()
        #expect(value != EmptyWindow.Strings.noWorkSourceKey)
        #expect(!value.isEmpty)
    }
}
