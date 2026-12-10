import Foundation

/// Where Codex reads its rules and skills, resolved to absolute paths.
public struct CodexTargetPaths: Sendable, Equatable {
    public let rulesFile: URL
    public let skillsFolder: URL

    public init(rulesFile: URL, skillsFolder: URL) {
        self.rulesFile = rulesFile.standardizedFileURL
        self.skillsFolder = skillsFolder.standardizedFileURL
    }
}

/// Why a target was left alone.
public enum RenderRefusal: String, Sendable, Equatable, CustomStringConvertible {
    /// A file or link at the rules path without Croisquessein's header.
    case notWrittenByCroisquessein = "not written by Croisquessein"
    /// A real file or folder where a skill's link belongs.
    case notALink = "not a link made by Croisquessein"

    public var description: String { rawValue }
}

/// What one render did to one path.
public enum RenderAction: Sendable, Equatable {
    case written
    case linked(to: URL)
    case unlinked
    case refused(RenderRefusal)
    case failed(String)
}

public struct RenderEntry: Sendable, Equatable {
    public let path: URL
    public let action: RenderAction

    public init(path: URL, action: RenderAction) {
        self.path = path
        self.action = action
    }
}

/// One tool's render: every path touched or refused, and whether the tool is configured. A tool
/// whose rules file was refused or failed is unconfigured and gets no work.
public struct RenderReport: Sendable, Equatable {
    public let tool: String
    public let entries: [RenderEntry]
    public let configured: Bool
    /// What the render found beyond each path's action, in the order found.
    public let notes: [RenderNote]

    public init(tool: String, entries: [RenderEntry], configured: Bool, notes: [RenderNote] = []) {
        self.tool = tool
        self.entries = entries
        self.configured = configured
        self.notes = notes
    }
}

/// A finding a render reports besides what it did to each path.
public enum RenderNote: Sendable, Equatable {
    /// The rules were written and the tool's canary must pass before it gets work (S-13).
    case canaryDue
    /// The source's rules file does not import the canary file; `line` is the exact line to add.
    case importMissing(rulesFile: URL, line: String)
    /// The canary file is inside the source's git repository and git does not ignore it, so every
    /// canary rotation leaves the source with an uncommitted change.
    case canaryFileNotIgnored(URL)
}

/// Renders the source for Codex: the generated `AGENTS.md` and one link per skill
/// (SPEC.md, "Render targets").
///
/// It never overwrites a target it did not write. A rules file without Croisquessein's header, or a
/// link at the rules path (such as the reference setup's link script makes), is left untouched,
/// reported "not written by Croisquessein", and the tool is unconfigured. A real file or folder in a
/// skill's place is left and reported. A link into the source's skills folder whose skill is gone
/// is removed; any other link is left alone.
public struct CodexRenderTarget: Sendable {
    public static let tool = "Codex"

    public let paths: CodexTargetPaths
    public let writer: AtomicWrite

    public init(paths: CodexTargetPaths, writer: AtomicWrite = AtomicWrite()) {
        self.paths = paths
        self.writer = writer
    }

    /// `settings`' Codex paths, resolved against `home`.
    public init(settings: ConfigSettings, home: URL, writer: AtomicWrite = AtomicWrite()) {
        self.init(paths: settings.codexTarget(home: home), writer: writer)
    }

    public func render(source: ConfigSource, canary: CanaryValue, commit: String?) -> RenderReport {
        let contents: String
        let skills: [SourceSkill]
        do {
            try source.checkFolder()
            contents = RulesRenderer.render(
                sharedRules: try source.sharedRules(),
                override: try source.codexOverride(),
                canary: canary,
                sourcePath: source.folder.path,
                commit: commit
            )
            skills = try source.skills()
        } catch {
            return RenderReport(
                tool: Self.tool,
                entries: [RenderEntry(path: paths.rulesFile, action: .failed(String(describing: error)))],
                configured: false
            )
        }
        let rules = renderRules(Data(contents.utf8))
        let links = renderSkills(skills, source: source)
        return RenderReport(tool: Self.tool, entries: [rules] + links, configured: rules.action == .written)
    }

    private func renderRules(_ data: Data) -> RenderEntry {
        let url = paths.rulesFile
        switch Entry.at(url) {
        case .link, .folder:
            return RenderEntry(path: url, action: .refused(.notWrittenByCroisquessein))
        case .file:
            guard let existing = FileManager.default.contents(atPath: url.path), RulesRenderer.isGenerated(existing)
            else { return RenderEntry(path: url, action: .refused(.notWrittenByCroisquessein)) }
        case .missing:
            break
        }
        do {
            try writer.write(data, to: url)
            return RenderEntry(path: url, action: .written)
        } catch {
            return RenderEntry(path: url, action: .failed(String(describing: error)))
        }
    }

    private func renderSkills(_ skills: [SourceSkill], source: ConfigSource) -> [RenderEntry] {
        var entries: [RenderEntry] = []
        let names = Set(skills.map(\.name))
        for skill in skills {
            let url = paths.skillsFolder.appendingPathComponent(skill.name)
            switch Entry.at(url) {
            case .file, .folder:
                entries.append(RenderEntry(path: url, action: .refused(.notALink)))
                continue
            case .link(let destination) where destination.path == skill.folder.path:
                entries.append(RenderEntry(path: url, action: .linked(to: skill.folder)))
                continue
            case .link, .missing:
                break
            }
            do {
                try writer.link(url, to: skill.folder)
                entries.append(RenderEntry(path: url, action: .linked(to: skill.folder)))
            } catch {
                entries.append(RenderEntry(path: url, action: .failed(String(describing: error))))
            }
        }
        // A link into the source's skills folder whose skill is no longer there.
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: paths.skillsFolder.path)) ?? []
        for name in existing.sorted() where !names.contains(name) {
            let url = paths.skillsFolder.appendingPathComponent(name)
            guard case .link(let destination) = Entry.at(url), Self.isInside(destination, source.skillsURL) else {
                continue
            }
            do {
                try FileManager.default.removeItem(at: url)
                entries.append(RenderEntry(path: url, action: .unlinked))
            } catch {
                entries.append(RenderEntry(path: url, action: .failed(String(describing: error))))
            }
        }
        return entries
    }

    private static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let candidates = [(url.path, folder.path), (url.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)]
        return candidates.contains { path, root in path.hasPrefix(root.hasSuffix("/") ? root : root + "/") }
    }
}

/// What is at a path, without following a link. Shared by the render targets.
enum Entry {
    case missing
    case file
    case folder
    case link(URL)

    static func at(_ url: URL) -> Entry {
        let manager = FileManager.default
        guard let type = (try? manager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType else {
            return .missing
        }
        switch type {
        case .typeSymbolicLink:
            let raw = (try? manager.destinationOfSymbolicLink(atPath: url.path)) ?? ""
            let destination = raw.hasPrefix("/")
                ? URL(fileURLWithPath: raw)
                : url.deletingLastPathComponent().appendingPathComponent(raw)
            return .link(destination.standardizedFileURL)
        case .typeDirectory:
            return .folder
        default:
            return .file
        }
    }
}
