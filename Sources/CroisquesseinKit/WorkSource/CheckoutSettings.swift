import Foundation

/// One repository's main checkout, as Settings → Checkouts holds it (S-80): the repository the work source
/// names (`owner/name`) and the folder the user typed. Worktrees are made from that folder; Croisquessein never
/// changes the checkout itself (S-19).
public struct Checkout: Codable, Equatable, Sendable {
    /// The repository, as the queue names it.
    public var repository: String
    /// The folder as typed, a `~/` path kept as typed; empty in a row listed only because the queue names it.
    public var folder: String
    /// Set when the checkout's `origin` names another repository: the folder is stored all the same, since a
    /// mirror or a fork can be right.
    public var warning: String?

    public init(repository: String, folder: String, warning: String? = nil) {
        self.repository = repository
        self.folder = folder
        self.warning = warning
    }

    /// Whether this row has a folder, rather than being listed only because the queue names it.
    public var isSet: Bool { !folder.isEmpty }
}

/// Settings → Checkouts: each repository's main checkout, stored as JSON under `workSource.checkouts` (S-80,
/// D-42). The user types the folder; nothing finds it by matching `origin` URLs.
public struct CheckoutSettings: Codable, Equatable, Sendable {
    public static let settingKey = "workSource.checkouts"

    /// One row per repository, in the order they were first set.
    public var checkouts: [Checkout]

    public init(checkouts: [Checkout] = []) {
        self.checkouts = checkouts
    }

    /// The main checkout of `repository`, a `~/` folder resolved against `home`, or nil when none is set.
    public func folder(for repository: String, home: URL) -> URL? {
        guard let checkout = checkouts.first(where: { $0.repository == repository && $0.isSet }) else { return nil }
        return Self.resolve(checkout.folder, home: home)
    }

    /// `folder(for:home:)` as `Dispatcher`'s resolver.
    public func resolver(home: URL) -> @Sendable (String) -> URL? {
        let settings = self
        return { settings.folder(for: $0, home: home) }
    }

    /// These settings with `checkout` in place of the repository's row, or added at the end.
    public func setting(_ checkout: Checkout) -> CheckoutSettings {
        var next = self
        if let index = next.checkouts.firstIndex(where: { $0.repository == checkout.repository }) {
            next.checkouts[index] = checkout
        } else {
            next.checkouts.append(checkout)
        }
        return next
    }

    /// These settings without `repository`'s row.
    public func removing(_ repository: String) -> CheckoutSettings {
        CheckoutSettings(checkouts: checkouts.filter { $0.repository != repository })
    }

    /// What Settings lists: every stored row, then each repository in `queue` with no row, once, in the queue's
    /// order and with an empty folder, so the user sees what is missing before a drop is refused.
    public func rows(queue repositories: [String]) -> [Checkout] {
        var rows = checkouts
        var listed = Set(checkouts.map(\.repository))
        for repository in repositories where !repository.isEmpty && listed.insert(repository).inserted {
            rows.append(Checkout(repository: repository, folder: ""))
        }
        return rows
    }

    /// `folder` as a file URL: a path starting `~/` (or `~` alone) resolved against `home`.
    public static func resolve(_ folder: String, home: URL) -> URL {
        if folder == "~" { return home }
        if folder.hasPrefix("~/") {
            return home.appendingPathComponent(String(folder.dropFirst(2)), isDirectory: true)
        }
        return URL(fileURLWithPath: folder, isDirectory: true)
    }
}

/// Why a folder was not stored as a repository's checkout.
public enum CheckoutRefusal: Error, Equatable, Sendable, CustomStringConvertible {
    case noRepository
    case notAbsolute(folder: String)
    case missing(folder: String)
    case notAFolder(folder: String)
    case notACheckout(folder: String)
    /// The folder is inside a checkout whose top is `top`.
    case notTheTop(folder: String, top: String)
    /// The folder is a linked worktree; `mainCheckout` is the checkout it belongs to.
    case linkedWorktree(folder: String, mainCheckout: String)

    public var description: String {
        switch self {
        case .noRepository: "no repository is named"
        case .notAbsolute(let folder): "\(folder) is not a full path; start it with / or ~/"
        case .missing(let folder): "\(folder) does not exist"
        case .notAFolder(let folder): "\(folder) is a file, not a folder"
        case .notACheckout(let folder): "\(folder) is not a git checkout"
        case .notTheTop(let folder, let top): "\(folder) is inside the checkout at \(top); give its top folder"
        case .linkedWorktree(let folder, let main):
            "\(folder) is a linked worktree of \(main); give the main checkout"
        }
    }
}

/// Checks a typed folder before it is stored as a repository's checkout (S-80): it must be the top of a main
/// git checkout. Its `origin` is only compared, by its last two path parts with any `.git` removed, to warn.
/// Git only reads; nothing in the folder is changed.
public struct CheckoutValidator: Sendable {
    public let git: Git
    public let home: URL

    public init(git: Git, home: URL) {
        self.git = git
        self.home = home
    }

    /// The row to store for `repository` and `folder`, or why it is refused.
    public func validate(repository: String, folder typed: String) async -> Result<Checkout, CheckoutRefusal> {
        let repository = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !repository.isEmpty else { return .failure(.noRepository) }
        guard typed.hasPrefix("/") || typed == "~" || typed.hasPrefix("~/") else {
            return .failure(.notAbsolute(folder: typed))
        }
        let url = CheckoutSettings.resolve(typed, home: home)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else {
            return .failure(.missing(folder: typed))
        }
        guard isFolder.boolValue else { return .failure(.notAFolder(folder: typed)) }
        let lines: [String]
        do {
            lines = try await git.run(
                ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir"], in: url)
        } catch {
            return .failure(.notACheckout(folder: typed))
        }
        guard lines.count == 3 else { return .failure(.notACheckout(folder: typed)) }
        let top = Self.real(lines[0]), gitDir = Self.real(lines[1]), common = Self.real(lines[2])
        guard top == Self.real(url.path) else { return .failure(.notTheTop(folder: typed, top: top)) }
        guard gitDir == common else {
            let commonURL = URL(fileURLWithPath: common)
            let main = commonURL.lastPathComponent == ".git" ? commonURL.deletingLastPathComponent().path : common
            return .failure(.linkedWorktree(folder: typed, mainCheckout: main))
        }
        var checkout = Checkout(repository: repository, folder: typed)
        let origin = try? await git.run(["config", "--get", "remote.origin.url"], in: url).first
        if let origin, let named = Self.repositoryName(origin), named.lowercased() != repository.lowercased() {
            checkout.warning = "origin names \(named), not \(repository)"
        }
        return .success(checkout)
    }

    /// The last two path parts of a remote URL with any `.git` removed: `owner/name` for
    /// `git@github.com:owner/name.git` and `https://github.com/owner/name`. Nil when it has fewer than two.
    public static func repositoryName(_ remote: String) -> String? {
        var text = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix(".git") { text.removeLast(4) }
        let parts = text.split(whereSeparator: { $0 == "/" || $0 == ":" }).map(String.init)
        guard parts.count >= 2 else { return nil }
        return parts.suffix(2).joined(separator: "/")
    }

    private static func real(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }
}

extension Store {
    /// Settings → Checkouts, or none until the user sets one (S-80).
    public func checkoutSettings() throws -> CheckoutSettings {
        guard let text = try setting(CheckoutSettings.settingKey) else { return CheckoutSettings() }
        return try JSONDecoder().decode(CheckoutSettings.self, from: Data(text.utf8))
    }

    public func setCheckoutSettings(_ settings: CheckoutSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: CheckoutSettings.settingKey)
    }
}
