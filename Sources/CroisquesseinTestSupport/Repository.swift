import Foundation

/// Paths inside the repository checkout, for tests that read fixtures or source files.
public enum Repository {
    /// The checkout's root folder, found from this file's own path
    /// (`Sources/CroisquesseinTestSupport/Repository.swift`).
    public static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // CroisquesseinTestSupport
        .deletingLastPathComponent() // Sources
        .deletingLastPathComponent()

    /// A file or folder under the root, e.g. `url("Sources/CroisquesseinUI/Resources")`.
    public static func url(_ relativePath: String) -> URL {
        root.appendingPathComponent(relativePath)
    }

    /// A file or folder under `Tests/Fixtures`.
    public static func fixture(_ relativePath: String) -> URL {
        url("Tests/Fixtures").appendingPathComponent(relativePath)
    }
}
