import Foundation

/// Settings → Prompts: the prompt template for each class of item (SPEC.md, Work model → Order).
/// A template is the worker brief with placeholders the item fills; the reference setup's slice
/// template would run `/do-slice {id}`. Stored as JSON under `dispatch.prompts` in the `settings`
/// table. A class with no template, or a blank one, gets no brief, so its items are never
/// dispatched on a guessed prompt.
public struct PromptSettings: Codable, Equatable, Sendable {
    /// The `settings` key the templates are stored under.
    public static let settingKey = "dispatch.prompts"

    /// The placeholders a template may hold, each replaced by the item's field; an unset optional
    /// field (`{brief}`, `{skill}`) becomes empty, and `{tier}` reads `tier 2` or `untiered`.
    public static let placeholders = [
        "{id}", "{title}", "{repository}", "{class}", "{version}", "{lane}", "{tier}", "{landing}", "{brief}",
        "{skill}",
    ]

    /// The template for each class, by class. A class absent here has none.
    public var templates: [QueueItem.ItemClass: String]

    public init(templates: [QueueItem.ItemClass: String] = [:]) {
        self.templates = templates
    }

    /// `itemClass`'s template, or nil when it has none or only white space.
    public func template(for itemClass: QueueItem.ItemClass) -> String? {
        guard let template = templates[itemClass], !template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return template
    }

    public subscript(itemClass: QueueItem.ItemClass) -> String {
        get { templates[itemClass] ?? "" }
        set { templates[itemClass] = newValue.isEmpty ? nil : newValue }
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ itemClass: QueueItem.ItemClass) { stringValue = itemClass.settingName }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Keyed by class name, `{"slice": "...", "chore": "..."}`; an unknown name is ignored.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        var templates: [QueueItem.ItemClass: String] = [:]
        for itemClass in QueueItem.ItemClass.allCases {
            if let template = try container.decodeIfPresent(String.self, forKey: Key(itemClass)) {
                templates[itemClass] = template
            }
        }
        self.templates = templates
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for itemClass in QueueItem.ItemClass.allCases {
            if let template = templates[itemClass] { try container.encode(template, forKey: Key(itemClass)) }
        }
    }
}

extension QueueItem.ItemClass {
    /// The class's name in settings and the decision log: `decisionOwed`, `urgentDefect`, `slice`,
    /// `feature`, `standardsViolation`, `chore`, `coverageGap`, `refactor`.
    public var settingName: String {
        switch self {
        case .decisionOwed: "decisionOwed"
        case .urgentDefect: "urgentDefect"
        case .slice: "slice"
        case .feature: "feature"
        case .standardsViolation: "standardsViolation"
        case .chore: "chore"
        case .coverageGap: "coverageGap"
        case .refactor: "refactor"
        }
    }
}

/// Why no brief could be written for an item.
public enum BriefRefusal: Error, Equatable, Sendable, CustomStringConvertible {
    /// The item's class has no prompt template in Settings → Prompts.
    case noTemplate(QueueItem.ItemClass)
    case unsafePath(String)
    case changedCheckout
    case changedBase
    case changedScope

    public var description: String {
        switch self {
        case .unsafePath(let path): "unsafe worker path: \(path)"
        case .changedCheckout: "the checkout or branch no longer matches the reserved item"
        case .changedScope: "the base changed and the refreshed queue cannot confirm the same eligible scope"
        case .changedBase: "the base changed, select the item again from the refreshed queue"
        case .noTemplate(let itemClass): "no prompt template for class \(itemClass.settingName)"
        }
    }
}

/// Writes an item's worker brief (SPEC.md, Work model → Unattended dispatch): its class's prompt
/// template filled with the item, then the previous receipt's traps for the same repository,
/// unedited (S-21 keeps them), any repair evidence (S-97), the held instruction (S-73), the
/// improvement instruction (S-61), and last the outcome line the session must end with (B-16).
public struct BriefWriter: Sendable {
    public let settings: PromptSettings
    /// Settings → Held results: the instruction to commit a tracker-only change and stop with
    /// outcome held (S-73). Empty adds nothing.
    public let held: HeldSettings

    public let improvementNotes: ImprovementNoteSettings

    /// Settings → Runs' outcome patterns, which the brief's last section asks the session to end
    /// its final message with (B-16). Nil adds nothing; a dispatch always passes the store's.
    public let outcomes: OutcomeSettings?

    public init(
        settings: PromptSettings, held: HeldSettings = HeldSettings(instruction: ""),
        improvementNotes: ImprovementNoteSettings = ImprovementNoteSettings(), outcomes: OutcomeSettings? = nil
    ) {
        self.settings = settings
        self.held = held
        self.improvementNotes = improvementNotes
        self.outcomes = outcomes
    }

    /// The brief for `item`: its class's template with every placeholder filled, then, when
    /// `traps` holds any, a blank line and the traps exactly as the receipt had them, followed by
    /// any repair, held and improvement instructions. A class with no template is refused.
    public func brief(for item: QueueItem, traps: String, repair: RepairItem? = nil) throws(BriefRefusal) -> String {
        guard let template = settings.template(for: item.itemClass) else { throw .noTemplate(item.itemClass) }
        return render(template, for: item, traps: traps, repair: repair, prepared: nil)
    }

    /// Use the preflighted template once. Never substitute into the checkout, traps or repair text.
    func render(
        _ template: String, for item: QueueItem, traps: String, repair: RepairItem?, prepared: PreparedWork?,
        implementing: Bool = false
    ) -> String {
        var brief = Self.fill(template, with: item)
        let parts = [prepared?.instructions(for: item) ?? "", traps, repair.map(Self.repairSection) ?? "",
                     held.briefInstruction ?? "",
                     implementing ? Self.implement : improvementNotes.briefInstruction,
                     outcomes?.briefInstruction(implementing: implementing) ?? ""]
        for part in parts where !part.isEmpty {
            brief = (brief.hasSuffix("\n") ? brief : brief + "\n") + "\n" + part
        }
        return brief
    }

    static let implement = """

        ## Implement
        Complete scoped checks, demonstration, coverage, tracker decisions, commit and refresh the base.
        Stop before the full gate and push. Only when all judgment is settled, return exactly
        ready-for-verification. Otherwise report the blocker.
        """

    static func finish(_ candidate: StagePlan.Candidate, ticket: GateTicket) -> String {
        """
        ## Finish only
        Checkout: \(candidate.worktree.path)
        Branch: \(candidate.worktree.branch) at \(candidate.commit), tree \(candidate.tree)
        Passed gate: \(ticket.id) (\(ticket.key.command))
        Request the authorized push of \(candidate.commit) to origin refs/heads/master once.
        No edits, conflict resolution, hook bypass, gate rerun or retry. Stop on any discrepancy.
        """
    }

    private static func repairSection(_ repair: RepairItem) -> String {
        var lines = ["## Repair", "", "- Branch: \(repair.branch)", "- Blocker: \(repair.blocker)"]
        if let tests = repair.failingTests, !tests.isEmpty {
            lines.append("- Failing tests: \(tests.joined(separator: ", "))")
        }
        lines.append("- Log: " + (repair.log.isEmpty ? "not published by the queue" : repair.log))
        lines.append("")
        lines.append("Repair this branch in its existing worktree and follow the repository's landing procedure. "
            + "For a merge queue, enqueue it again and report outcome queued.")
        return lines.joined(separator: "\n")
    }

    /// `template` with each placeholder replaced by `item`'s field, in one pass, so a field whose
    /// text looks like a placeholder is never filled again.
    static func fill(_ template: String, with item: QueueItem) -> String {
        fill(template, values: [
            "{id}": item.id, "{title}": item.title, "{repository}": item.repository,
            "{class}": item.itemClass.settingName, "{version}": item.version, "{lane}": item.lane,
            "{tier}": item.tier.description, "{landing}": item.landing, "{brief}": item.brief ?? "",
            "{skill}": item.skill ?? "",
        ])
    }

    static func fill(_ template: String, values: [String: String]) -> String {
        var result = ""
        var rest = template[...]
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            let tail = rest[open...]
            if let close = tail.firstIndex(of: "}"), let value = values[String(tail[...close])] {
                result += value
                rest = tail[tail.index(after: close)...]
            } else {
                result.append("{")
                rest = tail.dropFirst()
            }
        }
        return result + rest
    }
}

// MARK: - Store

extension Store {
    /// Settings → Prompts, or no template at all until the user sets one.
    public func promptSettings() throws -> PromptSettings {
        guard let text = try setting(PromptSettings.settingKey) else { return PromptSettings() }
        return try JSONDecoder().decode(PromptSettings.self, from: Data(text.utf8))
    }

    public func setPromptSettings(_ settings: PromptSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: PromptSettings.settingKey)
    }

    /// The traps of the newest receipt left by a session in one of `repository`'s worktrees (its
    /// main checkout's path, as `WorktreeRecord.repository` holds it), verbatim; empty when no
    /// session there left a receipt, or its receipt had no traps.
    public func previousTraps(repository: String) throws -> String {
        let folders = Set(try worktrees().filter { $0.repository == repository }.map(\.path))
        guard !folders.isEmpty else { return "" }
        return try sessions().last { folders.contains($0.worktree) && $0.receipt != nil }?.traps ?? ""
    }
}
