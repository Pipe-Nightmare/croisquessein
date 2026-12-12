import Foundation

/// The same friction can be reported from different sessions, worktrees and lines of a file.
public struct ImprovementFingerprint: Codable, Hashable, Sendable {
    public let category: ImprovementCategory
    public let target: String

    public var key: String { "\(category.rawValue)|\(target)" }

    public init?(category: ImprovementCategory, target: String, worktree: String, checkout: String? = nil) {
        var target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        // Do not interpret command arguments as a path or drop a port embedded in a command.
        if !target.contains(where: \.isWhitespace) || target.hasPrefix("/") || target.hasPrefix("./") {
            target = target.replacingOccurrences(of: #":[0-9]+$"#, with: "", options: .regularExpression)
        }
        for root in [worktree, checkout ?? ""] where !root.isEmpty {
            let prefix = root.replacingOccurrences(of: #"/+$"#, with: "", options: .regularExpression) + "/"
            if target.hasPrefix(prefix) {
                target.removeFirst(prefix.count)
                break
            }
            if target == prefix.dropLast() {
                target = "."
                break
            }
        }
        while target.hasPrefix("./") { target.removeFirst(2) }
        while target.count > 1 && target.hasSuffix("/") { target.removeLast() }
        guard !target.isEmpty else { return nil }
        self.category = category
        self.target = target.lowercased()
    }
}
