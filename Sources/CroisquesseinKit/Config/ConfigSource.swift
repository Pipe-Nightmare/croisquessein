import Foundation

/// The settings that name the user's config source and where Claude Code and Codex read from.
/// Croisquessein never invents a source: the user picks the folder, and within it the shared rules
/// file, each tool's override and the skills folder (SPEC.md, "Central config").
///
/// Relative source paths resolve inside `sourceFolder`. Target paths may start with `~/`, which
/// resolves against the home folder the renderer is given, never the process's own home, so a test
/// can point every target into a temporary folder.
public struct ConfigSettings: Codable, Sendable, Equatable {
    /// The source folder, or nil until the user sets one.
    public var sourceFolder: String?
    /// The shared rules file inside the source.
    public var sharedRulesFile: String
    /// Codex's override file inside the source, or nil for none.
    public var codexOverrideFile: String?
    /// The skills folder inside the source: one subfolder per skill.
    public var skillsFolder: String
    /// Where Codex reads its global rules: `$CODEX_HOME/AGENTS.md`, `~/.codex/AGENTS.md` by default.
    public var codexRulesFile: String
    /// Where Codex reads user skills. Current Codex reads `~/.agents/skills/` and still reads the
    /// deprecated `~/.codex/skills/` (D-13 in DECISIONS.md).
    public var codexSkillsFolder: String
    /// The generated file holding Claude Code's canary, which the source's `CLAUDE.md` imports
    /// (D-14 in DECISIONS.md). Claude Code reads its rules in place, so this is the only file
    /// Croisquessein writes for it.
    public var claudeCanaryFile: String
    /// How long the source must go without a change before it is rendered, in seconds (SPEC.md,
    /// "Push on change"). An edit inside this time starts the wait again.
    public var settleSeconds: Double

    public static let defaultSharedRulesFile = "AGENTS.md"
    public static let defaultSkillsFolder = "skills"
    public static let defaultCodexRulesFile = "~/.codex/AGENTS.md"
    public static let defaultCodexSkillsFolder = "~/.agents/skills"
    public static let defaultClaudeCanaryFile = "~/.claude/croisquessein-canary.md"
    public static let defaultSettleSeconds: Double = 60

    public init(
        sourceFolder: String? = nil,
        sharedRulesFile: String = ConfigSettings.defaultSharedRulesFile,
        codexOverrideFile: String? = nil,
        skillsFolder: String = ConfigSettings.defaultSkillsFolder,
        codexRulesFile: String = ConfigSettings.defaultCodexRulesFile,
        codexSkillsFolder: String = ConfigSettings.defaultCodexSkillsFolder,
        claudeCanaryFile: String = ConfigSettings.defaultClaudeCanaryFile,
        settleSeconds: Double = ConfigSettings.defaultSettleSeconds
    ) {
        self.sourceFolder = sourceFolder
        self.sharedRulesFile = sharedRulesFile
        self.codexOverrideFile = codexOverrideFile
        self.skillsFolder = skillsFolder
        self.codexRulesFile = codexRulesFile
        self.codexSkillsFolder = codexSkillsFolder
        self.claudeCanaryFile = claudeCanaryFile
        self.settleSeconds = settleSeconds
    }

    /// Settings stored before a field existed (S-09 stores them under `config.settings`) decode
    /// with that field's default, so adding a setting never loses the ones already saved.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            sourceFolder: try container.decodeIfPresent(String.self, forKey: .sourceFolder),
            sharedRulesFile: try container.decodeIfPresent(String.self, forKey: .sharedRulesFile)
                ?? Self.defaultSharedRulesFile,
            codexOverrideFile: try container.decodeIfPresent(String.self, forKey: .codexOverrideFile),
            skillsFolder: try container.decodeIfPresent(String.self, forKey: .skillsFolder) ?? Self.defaultSkillsFolder,
            codexRulesFile: try container.decodeIfPresent(String.self, forKey: .codexRulesFile)
                ?? Self.defaultCodexRulesFile,
            codexSkillsFolder: try container.decodeIfPresent(String.self, forKey: .codexSkillsFolder)
                ?? Self.defaultCodexSkillsFolder,
            claudeCanaryFile: try container.decodeIfPresent(String.self, forKey: .claudeCanaryFile)
                ?? Self.defaultClaudeCanaryFile,
            settleSeconds: try container.decodeIfPresent(Double.self, forKey: .settleSeconds)
                ?? Self.defaultSettleSeconds
        )
    }

    /// The source these settings name, or nil when no folder is set.
    public func source() -> ConfigSource? {
        guard let folder = sourceFolder, !folder.isEmpty else { return nil }
        return ConfigSource(
            folder: URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true),
            sharedRulesFile: sharedRulesFile,
            codexOverrideFile: codexOverrideFile,
            skillsFolder: skillsFolder
        )
    }

    /// Codex's target paths, resolved against `home`.
    public func codexTarget(home: URL) -> CodexTargetPaths {
        CodexTargetPaths(
            rulesFile: Self.resolve(codexRulesFile, home: home, isDirectory: false),
            skillsFolder: Self.resolve(codexSkillsFolder, home: home, isDirectory: true)
        )
    }

    /// Claude Code's target, resolved against `home`, with the import line the source's
    /// `CLAUDE.md` needs.
    public func claudeTarget(home: URL) -> ClaudeTargetPaths {
        ClaudeTargetPaths(
            canaryFile: Self.resolve(claudeCanaryFile, home: home, isDirectory: false),
            home: home,
            importLine: ClaudeImports.line(for: claudeCanaryFile)
        )
    }

    /// `~/x` and a bare relative `x` resolve under `home`; an absolute path stays as it is.
    static func resolve(_ path: String, home: URL, isDirectory: Bool) -> URL {
        if path == "~" { return home }
        if path.hasPrefix("~/") {
            return home.appendingPathComponent(String(path.dropFirst(2)), isDirectory: isDirectory)
        }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path, isDirectory: isDirectory) }
        return home.appendingPathComponent(path, isDirectory: isDirectory)
    }
}

/// One skill in the source: a folder under the skills folder.
public struct SourceSkill: Sendable, Equatable {
    public let name: String
    public let folder: URL
}

/// A problem reading the source. Rendering stops before any target is touched.
public enum ConfigSourceError: Error, Equatable, CustomStringConvertible {
    case folderMissing(String)
    case sharedRulesMissing(String)
    case overrideMissing(String)
    case unreadable(String)

    public var description: String {
        switch self {
        case .folderMissing(let path): "source folder not found: \(path)"
        case .sharedRulesMissing(let path): "shared rules file not found: \(path)"
        case .overrideMissing(let path): "override file not found: \(path)"
        case .unreadable(let path): "cannot read \(path)"
        }
    }
}

/// The user's config source, read only. Nothing here writes to the source folder.
public struct ConfigSource: Sendable, Equatable {
    public let folder: URL
    public let sharedRulesFile: String
    public let codexOverrideFile: String?
    public let skillsFolder: String

    /// Claude Code's own rules file in the source. Claude Code reads `AGENTS.md` only where a
    /// folder has no `CLAUDE.md`, so the source keeps a `CLAUDE.md` that imports `AGENTS.md`.
    public static let claudeRulesFile = "CLAUDE.md"

    public init(
        folder: URL,
        sharedRulesFile: String = ConfigSettings.defaultSharedRulesFile,
        codexOverrideFile: String? = nil,
        skillsFolder: String = ConfigSettings.defaultSkillsFolder
    ) {
        self.folder = folder.standardizedFileURL
        self.sharedRulesFile = sharedRulesFile
        self.codexOverrideFile = codexOverrideFile.flatMap { $0.isEmpty ? nil : $0 }
        self.skillsFolder = skillsFolder
    }

    public var skillsURL: URL { folder.appendingPathComponent(skillsFolder, isDirectory: true).standardizedFileURL }

    /// The shared rules text.
    public func sharedRules() throws -> String {
        try read(folder.appendingPathComponent(sharedRulesFile), missing: ConfigSourceError.sharedRulesMissing)
    }

    /// Codex's override text, or nil when none is set.
    public func codexOverride() throws -> String? {
        guard let name = codexOverrideFile else { return nil }
        return try read(folder.appendingPathComponent(name), missing: ConfigSourceError.overrideMissing)
    }

    /// Claude Code's rules file in the source.
    public var claudeRulesURL: URL { folder.appendingPathComponent(Self.claudeRulesFile).standardizedFileURL }

    /// Claude Code's rules text, or nil when the source has no `CLAUDE.md`.
    public func claudeRules() throws -> String? {
        guard FileManager.default.fileExists(atPath: claudeRulesURL.path) else { return nil }
        return try read(claudeRulesURL, missing: ConfigSourceError.unreadable)
    }

    /// Every skill folder in the skills folder, by name. A missing skills folder means no skills.
    public func skills() throws -> [SourceSkill] {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: skillsURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return []
        }
        let entries = try manager.contentsOfDirectory(
            at: skillsURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )
        return entries
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { SourceSkill(name: $0.lastPathComponent, folder: $0.standardizedFileURL) }
            .sorted { $0.name < $1.name }
    }

    /// The source's `HEAD` commit, or nil when the folder is not in a git repository.
    public func commit() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder.path, "rev-parse", "--verify", "--quiet", "HEAD"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    func checkFolder() throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw ConfigSourceError.folderMissing(folder.path) }
    }

    private func read(_ url: URL, missing: (String) -> ConfigSourceError) throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { throw missing(url.path) }
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw ConfigSourceError.unreadable(url.path)
        }
        return String(decoding: data, as: UTF8.self)
    }
}
