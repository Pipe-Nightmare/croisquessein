import CroisquesseinTestSupport
import Foundation
import Testing

/// Seen only in the running app: `ImageRenderer` draws no toolbar and no `Form`, so this reads the
/// source that fixes it. The live observation is in the pull request.
@Suite struct ConfigWidthTests {
    static func source(_ path: String) throws -> String {
        try String(contentsOf: Repository.url(path), encoding: .utf8)
    }

    /// B-45: each Configuration editor form takes the page's width. A columns form otherwise asks
    /// for its unwrapped width and pushes the whole page past both window edges.
    @Test func configurationFormsTakeThePageWidth() throws {
        let groups = try Self.source("Sources/CroisquesseinUI/Config/ConfigRunGroups.swift")
        let form = try #require(groups.range(of: ".formStyle(.columns)"))
        let next = groups[form.upperBound...].split(separator: "\n").lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("//") }
        #expect(next == ".frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)")
    }
}
