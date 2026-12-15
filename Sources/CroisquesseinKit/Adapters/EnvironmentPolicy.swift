import Foundation
/// Settings → Environment: the variable names and paths the user adds to each adapter's
/// allowlist (SPEC.md, Safety → Environment). Kept as typed, so the fields edit freely; the
/// policy reads them with `EnvironmentPolicy.variableNames(in:)` and `EnvironmentPolicy.paths(in:home:)`.
public struct EnvironmentSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under, as JSON.
    public static let settingKey = "environment.settings"
    /// Variable names for Claude Code, separated by spaces, commas or new lines.
    public var claudeCodeVariables: String
    /// Paths Claude Code may use besides its worktree, one per line; `~` is the home folder.
    public var claudeCodePaths: String
    public var codexVariables: String
    public var codexPaths: String
    public init(
        claudeCodeVariables: String = "", claudeCodePaths: String = "", codexVariables: String = "",
        codexPaths: String = ""
    ) {
        self.claudeCodeVariables = claudeCodeVariables
        self.claudeCodePaths = claudeCodePaths
        self.codexVariables = codexVariables
        self.codexPaths = codexPaths
    }
    /// The variable names and paths added for `provider`, as typed.
    public func additions(for provider: Provider) -> (variables: String, paths: String) {
        switch provider {
        case .claudeCode: (claudeCodeVariables, claudeCodePaths)
        case .codex: (codexVariables, codexPaths)
        }
    }
    private enum CodingKeys: String, CodingKey {
        case claudeCodeVariables, claudeCodePaths, codexVariables, codexPaths
    }
    /// Each field is optional, so a stored value missing one keeps its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        claudeCodeVariables = try container.decodeIfPresent(String.self, forKey: .claudeCodeVariables) ?? ""
        claudeCodePaths = try container.decodeIfPresent(String.self, forKey: .claudeCodePaths) ?? ""
        codexVariables = try container.decodeIfPresent(String.self, forKey: .codexVariables) ?? ""
        codexPaths = try container.decodeIfPresent(String.self, forKey: .codexPaths) ?? ""
    }
}
/// What a session's CLI may see (SPEC.md, Safety → Environment): an explicit allowlist of
/// environment variable names, and the paths besides its worktree it may use, each opened with
/// the CLI's own directory permission option. Everything else in Croisquessein's environment is
/// left out, and no path is opened wholesale.
///
/// The CLI keeps its normal config folder, so `HOME` (and `CLAUDE_CONFIG_DIR` or `CODEX_HOME`
/// when the user sets one) passes through: the CLI signs in, and finds its hooks and skills,
/// there. Croisquessein never reads, copies or stores a provider token: the defaults name no
/// provider token, and `refusedVariables` are left out even when the user adds them.
public struct EnvironmentPolicy: Equatable, Sendable {
    public let provider: Provider
    /// The names passed through when set, sorted and without repeats.
    public let variables: [String]
    /// Absolute paths opened besides the worktree, in the order given and without repeats.
    public let paths: [String]
    /// The names every adapter passes: what a shell, `git` and the CLI need to run as the user,
    /// and the SSH agent's socket (`SSH_AUTH_SOCK`), so a session can push over SSH without the
    /// user adding it in Settings first (Greg's D-30 ruling, 2026-12-15). The socket lets `git`
    /// ask the agent to sign; it is not a provider token and holds no key.
    public static let commonVariables = [
        "HOME", "LANG", "LC_ALL", "LC_CTYPE", "LOGNAME", "PATH", "SHELL", "SSH_AUTH_SOCK", "TMPDIR", "USER",
    ]
    /// Provider tokens, never passed, even when added in Settings. Claude Code's: `ANTHROPIC_API_KEY`,
    /// `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_AWS_API_KEY`, `CLAUDE_CODE_OAUTH_TOKEN` and
    /// `CLAUDE_CODE_OAUTH_REFRESH_TOKEN` (https://code.claude.com/docs/en/env-vars, read
    /// 2026-12-10). Codex's: `OPENAI_API_KEY` and `CODEX_API_KEY`
    /// (https://learn.chatgpt.com/docs/non-interactive-mode, "Use API key auth", read 2026-12-10).
    public static let refusedVariables: Set<String> = [
        "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_AWS_API_KEY", "CLAUDE_CODE_OAUTH_REFRESH_TOKEN",
        "CLAUDE_CODE_OAUTH_TOKEN", "CODEX_API_KEY", "OPENAI_API_KEY",
    ]
    /// The adapter's own names on top of `commonVariables`: where its CLI keeps its config, when
    /// the user moved it.
    public static func defaultVariables(for provider: Provider) -> [String] {
        switch provider {
        case .claudeCode: commonVariables + ["CLAUDE_CONFIG_DIR"]
        case .codex: commonVariables + ["CODEX_HOME"]
        }
    }
    /// `provider`'s defaults plus `variables` and `paths`. Names that are not valid variable names
    /// or are in `refusedVariables` are dropped; paths that are not absolute are dropped.
    public init(provider: Provider, variables: [String] = [], paths: [String] = []) {
        self.provider = provider
        let names = Set(Self.defaultVariables(for: provider) + variables).filter {
            Self.isVariableName($0) && !Self.refusedVariables.contains($0)
        }
        self.variables = names.sorted()
        var seen = Set<String>()
        self.paths = paths.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
    }
    /// The policy Settings → Environment gives `provider`: its defaults plus the user's additions,
    /// with `~` in a path standing for `home`.
    public init(provider: Provider, settings: EnvironmentSettings, home: String = NSHomeDirectory()) {
        let added = settings.additions(for: provider)
        self.init(
            provider: provider, variables: Self.variableNames(in: added.variables),
            paths: Self.paths(in: added.paths, home: home))
    }
    /// This policy with `names` allowed too.
    public func allowing(_ names: [String]) -> EnvironmentPolicy {
        EnvironmentPolicy(provider: provider, variables: variables + names, paths: paths)
    }
    /// The child's whole environment: the allowlisted names `source` sets, and nothing else.
    public func environment(from source: [String: String]) -> [String: String] {
        source.filter { variables.contains($0.key) }
    }
    /// Each path as the CLI's directory permission argument. Both CLIs take `--add-dir <path>`,
    /// repeated: Claude Code's "Add additional working directories for Claude to read and edit
    /// files" (https://code.claude.com/docs/en/cli-reference, read 2026-12-10), and Codex's
    /// workspace root added beside the working directory
    /// (https://learn.chatgpt.com/docs/non-interactive-mode, read 2026-12-10).
    public func directoryArguments() -> [String] {
        paths.flatMap { ["--add-dir", $0] }
    }
    /// The names in `text`, split on spaces, commas and new lines.
    public static func variableNames(in text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
    }
    /// The paths in `text`, one per line, trimmed, with a leading `~` standing for `home`.
    public static func paths(in text: String, home: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let path = line.trimmingCharacters(in: .whitespaces)
            if path.isEmpty { return nil }
            if path == "~" { return home }
            if path.hasPrefix("~/") { return home + path.dropFirst() }
            return path
        }
    }
    /// A POSIX variable name: a letter or underscore, then letters, digits and underscores.
    static func isVariableName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, first == "_" || (first.isASCII && first.properties.isAlphabetic)
        else { return false }
        return name.unicodeScalars.allSatisfy { $0 == "_" || ($0.isASCII && $0.properties.isAlphabetic) || ("0"..."9").contains($0) }
    }
}
// MARK: - Store
extension Store {
    /// Settings → Environment, or no additions until the user sets it.
    public func environmentSettings() throws -> EnvironmentSettings {
        guard let text = try setting(EnvironmentSettings.settingKey) else { return EnvironmentSettings() }
        return try JSONDecoder().decode(EnvironmentSettings.self, from: Data(text.utf8))
    }
    public func setEnvironmentSettings(_ settings: EnvironmentSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(
            String(decoding: try encoder.encode(settings), as: UTF8.self), for: EnvironmentSettings.settingKey)
    }
}
