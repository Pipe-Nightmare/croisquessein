import Foundation
import os

/// A private file holding one enrollment code, left beside a client app so it can be enrolled with
/// nobody at the device (H-03). The client takes it once, when it restores at launch, and enrolls
/// with it exactly as with a pasted code: the same validation, the same authenticated connect, the
/// same secure storage. The file is removed as soon as it is found, whatever it holds, so a code is
/// read at most once and never left behind. Its contents are never logged.
public struct CodeDrop: Sendable {
    /// The folder inside Application Support: the app's name, as `AppIdentity.name`.
    public static let folderName = "Croisquessein"
    public static let fileName = "enrollment-code"
    /// Beside the drop: the outcome of the last code taken (a status word, no secret).
    public static let resultName = "enrollment-result"
    /// A code is about 270 characters; anything far longer is not one.
    public static let largest = 4096

    /// What a look at the drop found.
    public enum Taken: Equatable, Sendable, CustomStringConvertible {
        /// No file: nothing to do.
        case none
        /// A code, taken and removed. Validation is `Enrollment(code:)`'s, as for a pasted one.
        case code(String)
        /// A file that is not a private, readable code the size of one. Removed when it could be, never used.
        case refused

        public var description: String {
            switch self {
            case .none: "none"
            case .code: "code(<private>)"
            case .refused: "refused"
            }
        }
    }

    public let file: URL
    /// The file must belong to this user and be readable by nobody else (mode 0600 or tighter). On
    /// macOS any process of the user could write a folder in Application Support, so a code that
    /// others could read is refused; on iOS the app's container is already private to the app.
    public let requirePrivate: Bool

    public init(file: URL, requirePrivate: Bool) {
        self.file = file
        self.requirePrivate = requirePrivate
    }

    /// This app's drop: `<Application Support>/Croisquessein/enrollment-code`. On the Mac that is
    /// `~/Library/Application Support/Croisquessein`; on the iPad, the same path inside the app's
    /// data container, where `xcrun devicectl device copy to --domain-type appDataContainer` puts it.
    public static func client(fileManager: FileManager = .default) -> CodeDrop {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let file = support.appendingPathComponent(folderName, isDirectory: true).appendingPathComponent(fileName)
        #if os(macOS)
        return CodeDrop(file: file, requirePrivate: true)
        #else
        return CodeDrop(file: file, requirePrivate: false)
        #endif
    }

    /// Where the outcome of a taken code is written, beside the drop.
    public var result: URL { file.deletingLastPathComponent().appendingPathComponent(Self.resultName) }

    /// Takes the code, if one was dropped, and removes the file. A file that cannot be removed is
    /// never used, so no code is read twice.
    public func take() -> Taken {
        // Never follow a link, and never block on a pipe left in its place.
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            let error = errno
            if error == ENOENT || error == ENOTDIR { return .none }
            Self.log.error("refused the enrollment code file: it could not be opened (\(error, privacy: .public))")
            _ = remove()
            return .refused
        }
        let contents = read(descriptor)
        close(descriptor)
        guard remove() else {
            Self.log.error("refused the enrollment code file: it could not be removed")
            return .refused
        }
        switch contents {
        case .success(let code):
            Self.log.notice("took an enrollment code file")
            return .code(code)
        case .failure(let reason):
            Self.log.error("refused the enrollment code file: \(reason.rawValue, privacy: .public)")
            return .refused
        }
    }

    /// Records what became of a taken code, for whoever dropped it to read back remotely.
    public func record(_ outcome: String) {
        try? Data((outcome + "\n").utf8).write(to: result, options: .atomic)
    }

    private enum Refusal: String, Error {
        case notAFile = "it is not a regular file"
        case notPrivate = "it is not owned by this user with mode 0600"
        case tooLarge = "it is larger than any code"
        case unreadable = "it could not be read"
        case empty = "it is empty"
    }

    private func read(_ descriptor: Int32) -> Result<String, Refusal> {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return .failure(.unreadable) }
        guard info.st_mode & S_IFMT == S_IFREG else { return .failure(.notAFile) }
        if requirePrivate, info.st_uid != geteuid() || info.st_mode & 0o077 != 0 { return .failure(.notPrivate) }
        guard info.st_size <= Self.largest else { return .failure(.tooLarge) }
        var bytes = [UInt8](repeating: 0, count: Self.largest + 1)
        var count = 0
        while count < bytes.count {
            let got = bytes[count...].withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if got < 0, errno == EINTR { continue }
            guard got >= 0 else { return .failure(.unreadable) }
            if got == 0 { break }
            count += got
        }
        guard count <= Self.largest else { return .failure(.tooLarge) }
        let code = String(decoding: bytes[..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return code.isEmpty ? .failure(.empty) : .success(code)
    }

    /// Removes the drop itself (a link, never its target). True once nothing is left at the path.
    private func remove() -> Bool {
        unlink(file.path) == 0 || errno == ENOENT
    }

    private static let log = Logger(subsystem: "com.pipe-nightmare.croisquessein", category: "remote-code")
}
