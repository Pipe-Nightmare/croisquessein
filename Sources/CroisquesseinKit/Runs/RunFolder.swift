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
/// empty, so every session folder has all five; `session.json` tells "none" from empty. S-42 adds
/// the run's ledger and briefs beside the item folders.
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
}
