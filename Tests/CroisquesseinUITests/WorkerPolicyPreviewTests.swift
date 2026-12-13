import CroisquesseinKit
import Foundation
import Testing
@testable import CroisquesseinUI

@Suite struct WorkerPolicyPreviewTests {
    @Test(arguments: requiredLocales)
    func labelsAndCountsIncludeMissingCapabilities(_ language: String) throws {
        let bundle = try #require(Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        let keys = ["title", "now", "before", "after", "fallback", "invalid", "automatic"]
            + WorkerPolicy.Reason.allCases.map(\.rawValue)
        for key in keys {
            #expect(WorkerStrings.text(key, bundle: bundle) != key)
        }
        let text = WorkerStrings.count(12, bundle: bundle, locale: Locale(identifier: language))
        #expect(text.contains("12") && !text.contains("%@"))
    }
}

extension WorkerPolicyPreviewTests {
    @MainActor @Test func missingAndRefusedChoicesHaveDistinctPreviews() throws {
        var previews = Set<Data>()
        for name in ["worker-policy", "worker-policy-missing", "worker-policy-warning", "worker-policy-excluded"] {
            let image = try #require(Capture.render(view: name, snapshot: .empty, appearance: .light,
                                                    size: CGSize(width: 560, height: 660)))
            previews.insert(Data(image.pixels))
        }
        #expect(previews.count == 4)
    }
}
