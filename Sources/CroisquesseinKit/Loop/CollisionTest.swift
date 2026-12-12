import Foundation

/// The queue's path and landing claims are the proof that two items can run together.
enum CollisionTest {
    static func reason(_ waiting: QueueItem, against active: QueueItem) -> String? {
        if waiting.placement == .lastAlone || active.placement == .lastAlone {
            return "one item is marked to run alone"
        }
        guard let waitingPaths = paths(waiting), let activePaths = paths(active) else {
            return "one item has no usable owned paths"
        }
        let landing = waiting.landing.trimmingCharacters(in: .whitespacesAndNewlines)
        let otherLanding = active.landing.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !landing.isEmpty, !otherLanding.isEmpty else {
            return "one item has no landing claim"
        }
        if landing == otherLanding { return "shared landing \(landing)" }
        for path in waitingPaths {
            if let other = activePaths.first(where: {
                // A repo-relative path and a machine-absolute path can name the same file.
                path.absolute != $0.absolute || path.components.starts(with: $0.components)
                    || $0.components.starts(with: path.components)
            }) {
                return "overlapping owned paths \(path.claim) and \(other.claim)"
            }
        }
        return nil
    }

    static func hasPaths(_ item: QueueItem) -> Bool { paths(item) != nil }

    private struct Path {
        let claim: String
        let absolute: Bool
        let components: [String]
    }

    private static func paths(_ item: QueueItem) -> [Path]? {
        guard !item.ownedPaths.isEmpty else { return nil }
        var paths: [Path] = []
        for claim in item.ownedPaths {
            guard !claim.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !claim.hasPrefix("~")
            else { return nil }
            var path = claim
            let absolute = path.hasPrefix("/")
            if path.hasSuffix("/**") { path.removeLast(3) }
            let components = path.split(separator: "/").filter { $0 != "." }
            // Only literal files and directory prefixes are proved. Other globs and parent traversal
            // cannot safely be compared by components. Fold case for case-insensitive filesystems.
            guard components.allSatisfy({ $0 != ".." && $0.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[]\\")) == nil })
            else { return nil }
            paths.append(Path(
                claim: claim, absolute: absolute,
                components: components.map { $0.precomposedStringWithCanonicalMapping.lowercased() }))
        }
        return paths
    }
}
