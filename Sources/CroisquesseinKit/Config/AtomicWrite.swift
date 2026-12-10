import Darwin
import Foundation

/// A failed step of an atomic write. The target is left as it was.
public struct AtomicWriteError: Error, Equatable, CustomStringConvertible {
    public let path: String
    public let step: String
    public let code: Int32

    public init(path: String, step: String, code: Int32) {
        self.path = path
        self.step = step
        self.code = code
    }

    public var description: String {
        "\(step) failed for \(path): \(String(cString: strerror(code)))"
    }
}

/// Writes a file or a symbolic link atomically: first a temporary entry in the target's own folder,
/// then a rename over the target (SPEC.md, "Push on change" step 2). A reader sees the old entry or
/// the new one, never half of either. If any step fails, the temporary entry is removed and the
/// target keeps its previous contents.
public struct AtomicWrite: Sendable {
    /// The rename step, `rename(2)` by default. A test injects a failing one.
    public var rename: @Sendable (_ from: URL, _ to: URL) throws -> Void

    public init(rename: @escaping @Sendable (_ from: URL, _ to: URL) throws -> Void = AtomicWrite.systemRename) {
        self.rename = rename
    }

    /// `rename(2)`, which replaces the destination in one step on the same volume.
    public static let systemRename: @Sendable (URL, URL) throws -> Void = { from, to in
        guard Darwin.rename(from.path, to.path) == 0 else {
            throw AtomicWriteError(path: to.path, step: "rename", code: errno)
        }
    }

    /// Writes `data` to `url`, creating the folder if needed.
    public func write(_ data: Data, to url: URL) throws {
        let temporary = try temporaryURL(beside: url)
        do {
            try data.write(to: temporary, options: [.withoutOverwriting])
            try rename(temporary, url)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// Points a symbolic link at `url` to `destination`, replacing any link already there.
    public func link(_ url: URL, to destination: URL) throws {
        let temporary = try temporaryURL(beside: url)
        guard symlink(destination.path, temporary.path) == 0 else {
            throw AtomicWriteError(path: url.path, step: "symlink", code: errno)
        }
        do {
            try rename(temporary, url)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    private func temporaryURL(beside url: URL) throws -> URL {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(".\(url.lastPathComponent).croisquessein-\(UUID().uuidString).tmp")
    }
}
