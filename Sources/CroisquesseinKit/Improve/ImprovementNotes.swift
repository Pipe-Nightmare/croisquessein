import Foundation

/// The worker's receipt format and the instruction that asks for it.
public struct ImprovementNoteSettings: Codable, Equatable, Sendable {
    public static let defaultInstruction = "End your receipt with a `## {heading}` section. `None` is the expected answer. "
        + "Report only friction you met on this item, at most {limit} notes. Start each note with "
        + "`- {category}: …`, choosing from {categories}. Follow it with `{observation}:`, `{evidence}:` "
        + "(a figure, file:line, or command and exit code), `{proposal}:` and `{target}:` "
        + "(a path, rule, skill or command), each on its own line."

    public var instruction = Self.defaultInstruction
    public var limit = 2
    public var heading = "Improvements"
    public var category = "Category"
    public var observation = "Observation"
    public var evidence = "Evidence"
    public var proposal = "Proposal"
    public var target = "Target"

    public init() {}

    var briefInstruction: String {
        BriefWriter.fill(
            instruction.trimmingCharacters(in: .whitespacesAndNewlines),
            values: [
                "{heading}": heading, "{limit}": String(max(0, limit)), "{category}": category,
                "{categories}": ImprovementCategory.allCases.map(\.rawValue).joined(separator: ", "),
                "{observation}": observation, "{evidence}": evidence, "{proposal}": proposal, "{target}": target,
            ])
    }
}

/// One note's original field text. Validation folds the category's case without changing its spelling here.
public struct ImprovementNote: Codable, Equatable, Sendable {
    public var category = ""
    public var observation = ""
    public var evidence = ""
    public var proposal = ""
    public var target = ""
}

/// The interpreted improvement section of one session's receipt. Every rejection keeps the note's
/// content and its position in the receipt, counted from one.
public struct ImprovementNotes: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case notes, none, missing
    }

    public struct Rejection: Codable, Equatable, Sendable {
        public enum Reason: String, Codable, Sendable {
            case noEvidence = "no evidence"
            case noTarget = "no target"
            case unknownCategory = "unknown category"
            case overLimit = "over limit"
        }

        public var number: Int
        public var reason: Reason
        public var note: ImprovementNote
    }

    public var state: State
    public var notes: [ImprovementNote] = []
    public var rejections: [Rejection] = []

    public static func parse(_ receipt: String?, settings: ImprovementNoteSettings = ImprovementNoteSettings())
        -> ImprovementNotes
    {
        let lines = (receipt ?? "").split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let title = settings.heading.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, let start = lines.firstIndex(where: {
            ExitCapture.heading(String($0))?.text.compare(title, options: .caseInsensitive) == .orderedSame
        }), let level = ExitCapture.heading(String(lines[start]))?.level else {
            return ImprovementNotes(state: .missing)
        }
        let section = lines.dropFirst(start + 1).prefix {
            (ExitCapture.heading(String($0))?.level ?? Int.max) > level
        }
        if section.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            .compare("None", options: .caseInsensitive) == .orderedSame {
            return ImprovementNotes(state: .none)
        }

        let labels: [(String, WritableKeyPath<ImprovementNote, String>)] = [
            (settings.category, \.category), (settings.observation, \.observation),
            (settings.evidence, \.evidence), (settings.proposal, \.proposal), (settings.target, \.target),
        ]
        var result = ImprovementNotes(state: .notes)
        for (index, note) in fields(in: section, labels: labels).enumerated() {
            let reason: Rejection.Reason? = if note.evidence.isEmpty {
                .noEvidence
            } else if note.target.isEmpty {
                .noTarget
            } else if ImprovementCategory(rawValue: note.category.lowercased()) == nil {
                .unknownCategory
            } else if result.notes.count >= settings.limit {
                .overLimit
            } else {
                nil
            }
            if let reason {
                result.rejections.append(Rejection(number: index + 1, reason: reason, note: note))
            } else {
                result.notes.append(note)
            }
        }
        return result
    }

    private static func fields(
        in section: ArraySlice<Substring>, labels: [(String, WritableKeyPath<ImprovementNote, String>)]
    ) -> [ImprovementNote] {
        var notes: [ImprovementNote] = []
        var field: WritableKeyPath<ImprovementNote, String>?
        for line in section {
            let startsNote = ["- ", "* ", "+ "].contains { line.hasPrefix($0) }
            if startsNote {
                notes.append(ImprovementNote())
                field = nil
            }
            let content = (startsNote ? line.dropFirst(2) : line[...]).trimmingCharacters(in: .whitespaces)
            let parts = content.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let label = (parts.first ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "*_").union(.whitespaces))
            if parts.count == 2, let (_, key) = labels.first(where: {
                !$0.0.isEmpty && $0.0.compare(label, options: .caseInsensitive) == .orderedSame
            }) {
                if notes.isEmpty { notes.append(ImprovementNote()) }
                var value = parts[1]
                // Markdown may emphasize either the label alone or the label and colon.
                if parts[0].hasPrefix("**"), !parts[0].hasSuffix("**"), value.hasPrefix("**") {
                    value = value.dropFirst(2)
                }
                notes[notes.count - 1][keyPath: key] = value.trimmingCharacters(in: .whitespaces)
                field = key
            } else if let field {
                notes[notes.count - 1][keyPath: field] += "\n" + String(line)
            }
        }
        for index in notes.indices {
            for (_, key) in labels {
                let value = notes[index][keyPath: key]
                notes[index][keyPath: key] = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return notes
    }
}

extension Store {
    /// A stored session's notes and rejections, nil for sessions captured before S-61.
    public func improvementNotes(sessionID: Int64) throws -> ImprovementNotes? {
        let rows = try open().query(
            "SELECT record FROM improvement_notes WHERE session_id = ?", [.integer(sessionID)])
        guard case .text(let record) = rows.first?.first else { return nil }
        return try JSONDecoder().decode(ImprovementNotes.self, from: Data(record.utf8))
    }
}
