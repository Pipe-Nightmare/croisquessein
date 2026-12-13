import Foundation

/// A run's plain-file record (SPEC.md, Work model → Decision log: "written as plain files, so a
/// crashed run can be resumed by hand"). One folder per run under the runs folder (Settings →
/// Runs), and in it one folder per session:
///
/// ```
/// <runs folder>/<run>/<item>/<started>-<account>/
///     session.json     the whole SessionRecord, as the store holds it
///     receipt.md       the receipt, verbatim
///     diffstat.txt     the diffstat from the worktree's base
///     tail.jsonl       the stream's last lines, one per line
///     last-output.txt  the last test or build command's output
/// ```
///
/// `<started>` is the session's start, `20261210T120000Z`. A file with nothing to hold is written
/// empty, so every session folder has all five; `session.json` tells "none" from empty.
///
/// An unattended run (S-42) also writes, beside the item folders, `ledger.jsonl`: one line per item
/// it took, with its accounts, brief, sessions, hand-offs and outcome, then one line for the stop. Each item's
/// briefs are `<item>/brief-<n>.md` (S-34) and its receipts each session folder's `receipt.md`, so
/// a crashed run can be read and resumed by hand.
public struct RunFolder: Sendable {
    /// The run's folder.
    public let url: URL

    public static let sessionFile = "session.json"
    public static let receiptFile = "receipt.md"
    public static let diffstatFile = "diffstat.txt"
    public static let tailFile = "tail.jsonl"
    public static let lastOutputFile = "last-output.txt"
    /// Every file a session folder holds, in the order they are written.
    public static let sessionFiles = [sessionFile, receiptFile, diffstatFile, tailFile, lastOutputFile]

    public init(url: URL) {
        self.url = url
    }

    private func briefFolder(item: String) throws -> URL {
        guard item.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*\z"#, options: .regularExpression) != nil else {
            throw BriefRefusal.unsafePath(item)
        }
        let folder = url.appendingPathComponent(item, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard folder.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().appendingPathComponent(item).path
        else { throw BriefRefusal.unsafePath(item) }
        return folder
    }

    func newEvidenceFolder(item: String) throws -> URL {
        let folder = try briefFolder(item: item)
            .appendingPathComponent("evidence-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    /// Lease counts are per repository. A different repository may already have filed this number.
    public func writeBrief(_ brief: String, item: String, number: Int) throws -> URL {
        let folder = try briefFolder(item: item)
        var index = number
        while true {
            let file = folder.appendingPathComponent("brief-\(index).md")
            do {
                try Data(brief.utf8).write(to: file, options: .withoutOverwriting)
                return file
            } catch CocoaError.fileWriteFileExists {
                index += 1
            }
        }
    }

    /// The folder of a run started at `startedAt`, inside `root`: `run-20261210T120000Z`.
    public init(root: URL, startedAt: Date) {
        url = root.appendingPathComponent("run-" + Self.stamp(startedAt), isDirectory: true)
    }

    /// `date` in UTC as `yyyyMMdd'T'HHmmss'Z'`, so folder names sort by time on any machine.
    public static func stamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d%02d%02dT%02d%02d%02dZ", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0,
            parts.minute ?? 0, parts.second ?? 0)
    }

    /// Writes `record`'s files to a new session folder and returns the record with `folder` set,
    /// as `session.json` holds it. A second session of the same item, account and second gets
    /// `-2`, `-3` and so on, so nothing is overwritten.
    public func write(_ record: SessionRecord) throws -> SessionRecord {
        guard record.item.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else {
            throw WorktreeError.badItem(record.item)
        }
        let manager = FileManager.default
        let itemFolder = url.appendingPathComponent(record.item, isDirectory: true)
        try manager.createDirectory(at: itemFolder, withIntermediateDirectories: true)
        let base = "\(Self.stamp(record.startedAt))-\(record.account.rawValue)"
        var folder = itemFolder.appendingPathComponent(base, isDirectory: true)
        var counter = 1
        while true {
            do {
                try manager.createDirectory(at: folder, withIntermediateDirectories: false)
                break
            } catch CocoaError.fileWriteFileExists {
                counter += 1
                folder = itemFolder.appendingPathComponent("\(base)-\(counter)", isDirectory: true)
            }
        }
        return try write(record, in: folder)
    }

    func writeRecovery(_ record: SessionRecord, leaseID: Int64) throws -> SessionRecord {
        guard record.item.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else {
            throw WorktreeError.badItem(record.item)
        }
        let folder = url.appendingPathComponent(record.item, isDirectory: true)
            .appendingPathComponent("recovered-\(leaseID)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try write(record, in: folder)
    }

    private func write(_ record: SessionRecord, in folder: URL) throws -> SessionRecord {
        var written = record
        written.folder = folder.path
        let files: [(String, Data)] = [
            (Self.sessionFile, try written.encoded()),
            (Self.receiptFile, Data((written.receipt ?? "").utf8)),
            (Self.diffstatFile, Data(Self.terminated(written.diffstat).utf8)),
            (Self.tailFile, Data(written.tail.map { $0 + "\n" }.joined().utf8)),
            (Self.lastOutputFile, Data((written.lastOutput?.output ?? "").utf8)),
        ]
        for (name, data) in files {
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
        }
        return written
    }

    /// The record a session folder's `session.json` holds.
    public static func read(sessionFolder: URL) throws -> SessionRecord {
        try SessionRecord.decoded(Data(contentsOf: sessionFolder.appendingPathComponent(sessionFile)))
    }

    /// `text` ending in one newline, or empty when it is.
    private static func terminated(_ text: String) -> String {
        text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
    }

    // MARK: - The run's ledger (S-42)

    public static let ledgerFile = "ledger.jsonl"

    /// The run's ledger file.
    public var ledger: URL { url.appendingPathComponent(Self.ledgerFile) }

    /// Appends `entry` to the run's ledger as one JSON line, creating the folder and file as needed.
    public func append(_ entry: RunLedgerEntry) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let line = try encoder.encode(entry) + Data("\n".utf8)
        if FileManager.default.fileExists(atPath: ledger.path) {
            let handle = try FileHandle(forWritingTo: ledger)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: ledger, options: .atomic)
        }
    }

    /// Every entry of the run folder's ledger, in the order written; none when it has no ledger.
    public static func ledger(runFolder: URL) throws -> [RunLedgerEntry] {
        let file = runFolder.appendingPathComponent(ledgerFile)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            .map { try decoder.decode(RunLedgerEntry.self, from: Data($0.utf8)) }
    }
}

/// One line of an unattended run's ledger (S-42): an item the run took and what became of it, or,
/// with no item, the run's stop. Paths are relative to the run folder.
public struct RunLedgerEntry: Codable, Equatable, Sendable {
    public var at: Date
    /// The item, or nil for the line that records the stop.
    public var item: String?
    /// The item's place in the run, from 1.
    public var number: Int?
    /// Each account the item ran on, in order: the dispatch's, then each hand-off's.
    public var accounts: [Provider]
    /// The brief as filed, `<item>/brief-<n>.md`.
    public var brief: String?
    /// Each session's folder, `<item>/<started>-<account>`, whose `receipt.md` is its receipt.
    public var sessions: [String]
    /// The last session's exit class name, such as `completed`.
    public var exit: String?
    /// Each hand-off the resume policy made, as its decision reads (S-50).
    public var resumes: [String]
    /// Each step taken on the outcome, its dependents' included, as each reads (S-41).
    public var outcomes: [String]
    /// The step taken on the outcome (S-41), a resume decision's kind (S-50), or `refused` or `waiting`.
    public var step: String
    public var reason: String

    public init(
        at: Date, item: String?, number: Int? = nil, accounts: [Provider] = [], brief: String? = nil,
        sessions: [String] = [], exit: String? = nil, resumes: [String] = [], outcomes: [String] = [], step: String,
        reason: String
    ) {
        self.at = at
        self.item = item
        self.number = number
        self.accounts = accounts
        self.brief = brief
        self.sessions = sessions
        self.exit = exit
        self.resumes = resumes
        self.outcomes = outcomes
        self.step = step
        self.reason = reason
    }
}
