import Darwin
import Foundation

/// User-set commands for the queue, owed decisions and sending rulings from the inbox.
/// Each uses `/bin/sh -c`; empty means the command is unset.
public struct WorkSourceSettings: Codable, Equatable, Sendable {
    public var queueCommand: String
    public var decisionsCommand: String
    public var decisionToolCommand: String

    public init(queueCommand: String = "", decisionsCommand: String = "", decisionToolCommand: String = "") {
        self.queueCommand = queueCommand
        self.decisionsCommand = decisionsCommand
        self.decisionToolCommand = decisionToolCommand
    }

    /// The `settings` key the work source is stored under.
    public static let settingKey = "workSource.settings"

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        queueCommand = try container.decodeIfPresent(String.self, forKey: .queueCommand) ?? ""
        decisionsCommand = try container.decodeIfPresent(String.self, forKey: .decisionsCommand) ?? ""
        decisionToolCommand = try container.decodeIfPresent(String.self, forKey: .decisionToolCommand) ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case queueCommand, decisionsCommand, decisionToolCommand
    }
}

extension Store {
    /// Settings → Work source, or neither command set until the user sets one.
    public func workSourceSettings() throws -> WorkSourceSettings {
        guard let text = try setting(WorkSourceSettings.settingKey) else { return WorkSourceSettings() }
        return try JSONDecoder().decode(WorkSourceSettings.self, from: Data(text.utf8))
    }

    public func setWorkSourceSettings(_ settings: WorkSourceSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: WorkSourceSettings.settingKey)
    }
}

/// Runs one user-set work-source command through a `ProcessRunner`, with a time limit on the
/// injected clock, and hands back everything it printed or why it gave nothing.
public struct WorkSourceCommand: Sendable {
    /// How long a command may run before its process group is killed.
    public static let timeLimit: Duration = .seconds(60)

    private let runner: any ProcessRunner
    private let clock: any CroisquesseinClock
    private let home: URL

    public init(runner: any ProcessRunner, clock: any CroisquesseinClock, home: URL) {
        self.runner = runner
        self.clock = clock
        self.home = home
    }

    /// The request for `command`: `/bin/sh -c <command>` in the home folder, with `PATH` (the
    /// standard CLI folders, then the system's) and `HOME`, and nothing else.
    public func request(_ command: String, arguments: [String] = [], standardInput: Data? = nil) -> ProcessRequest {
        let path = CLISearchPath.standard.urls(home: home).map(\.path) + CLILocator.systemPath
        return ProcessRequest(
            executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", command] + arguments,
            environment: ["PATH": path.joined(separator: ":"), "HOME": home.path], workingDirectory: home,
            standardInput: standardInput)
    }

    /// Standard output as one text, or why the command gave none.
    public func run(
        _ command: String, arguments: [String] = [], standardInput: Data? = nil
    ) async -> Result<String, CommandFailure.Problem> {
        let process: RunningProcess
        do { process = try runner.start(request(command, arguments: arguments, standardInput: standardInput)) } catch {
            return .failure(.couldNotStart(String(describing: error)))
        }
        let clock = clock
        let outcome = await withTaskGroup(of: ProcessResult?.self) { group in
            group.addTask {
                var lines: [String] = []
                for await line in process.lines { lines.append(line) }
                return ProcessResult(lines: lines, exit: await process.exit())
            }
            group.addTask {
                try? await clock.sleep(for: Self.timeLimit)
                return nil
            }
            let first = await group.next() ?? nil
            if first == nil { process.signal(SIGKILL) }
            group.cancelAll()
            return first
        }
        guard let outcome else { return .failure(.timedOut) }
        switch outcome.exit.reason {
        case .signalled(let signal): return .failure(.signalled(signal))
        case .exited(let status) where status != 0:
            return .failure(.exited(status, stderr: outcome.exit.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
        case .exited: return .success(outcome.lines.joined(separator: "\n"))
        }
    }
}

/// The ranked queue the work-source command printed: the usable rows in rank order, and the
/// refused ones with why.
public struct QueueReading: Equatable, Sendable {
    public var items: [QueueItem]
    public var refused: [Refusal]
    /// The slice version the command names as current, or nil when it names none (S-40).
    public var currentVersion: String?
    public var maintainerRows: [GateRow] = []
    /// The lanes the command declares (S-135), or nil when it sends no `lanes`.
    public var lanes: [DeclaredLane]?
    /// Lane entries refused, with why; the rest are kept.
    public var refusedLanes: [Refusal] = []
    /// The release records the command sends (S-136), or nil when it sends no `releases`.
    public var releases: [ReleaseRecord]?
    /// Release entries refused, with why; the rest are kept.
    public var refusedReleases: [Refusal] = []
}

/// The work-source adapter: runs the queue command and reads its JSON (`docs/ADAPTERS.md#work-source`).
public struct WorkSourceAdapter: Sendable {
    /// The newest output format this build reads.
    public static let currentFormat = 1

    private let command: WorkSourceCommand

    public init(command: WorkSourceCommand) {
        self.command = command
    }

    public func read(_ commandLine: String) async -> Result<QueueReading, CommandFailure.Problem> {
        await command.run(commandLine).flatMap(Self.parse)
    }

    /// Reads the queue command's output. A row that cannot be used is refused and the rest kept;
    /// output that is not a queue at all is unreadable.
    public static func parse(_ output: String) -> Result<QueueReading, CommandFailure.Problem> {
        struct Document: Decodable {
            let format: Int
            let currentVersion: String?
            let items: [RowSlot<QueueItem>]
            let maintainerRows: [GateRow]?
            let lanes: LaneList?
            let releases: ReleaseList?
        }
        return decodeDocument(Document.self, from: output, format: \.format).map { document in
            let (items, refused) = RowSlot.split(document.items)
            let current = document.currentVersion?.trimmingCharacters(in: .whitespaces)
            return QueueReading(
                items: QueueItem.ranked(items), refused: refused, currentVersion: current?.isEmpty == false ? current : nil,
                maintainerRows: document.maintainerRows ?? [], lanes: document.lanes?.lanes,
                refusedLanes: document.lanes?.refused ?? [], releases: document.releases?.releases,
                refusedReleases: document.releases?.refused ?? [])
        }
    }
}

/// The optional `lanes` list (S-135), read so that no lane entry can cost the queue: an entry
/// that cannot be used is refused with why and the rest kept, and a `lanes` that is not a list
/// declares nothing. Either way every row still reads.
struct LaneList: Decodable, Sendable {
    /// The usable entries, in the command's order; nil when `lanes` is not a list.
    let lanes: [DeclaredLane]?
    let refused: [Refusal]

    /// One entry, read on its own. Null reads as nothing, so it is refused rather than fatal.
    private struct Slot: Decodable {
        let result: Result<DeclaredLane, Refusal>

        init(from decoder: any Decoder) throws {
            let index = decoder.codingPath.last?.intValue ?? 0
            do {
                result = .success(try DeclaredLane(from: decoder))
            } catch let error as DecodingError {
                let lane = (try? decoder.container(keyedBy: LaneKey.self)).flatMap { try? $0.decode(String.self, forKey: .lane) }
                result = .failure(Refusal(index: index, id: lane, reason: RowSlot<QueueItem>.reason(error, below: decoder.codingPath.count)))
            }
        }
    }

    private enum LaneKey: String, CodingKey { case lane }

    init(from decoder: any Decoder) throws {
        let slots: [Slot?]
        do {
            slots = try decoder.singleValueContainer().decode([Slot?].self)
        } catch {
            lanes = nil
            refused = [Refusal(index: 0, id: nil, reason: "'lanes' is not a list")]
            return
        }
        var lanes: [DeclaredLane] = []
        var refused: [Refusal] = []
        var seen: Set<[String]> = []
        for (index, slot) in slots.enumerated() {
            switch slot?.result {
            case nil:
                refused.append(Refusal(index: index, id: nil, reason: "is null, expected a lane"))
            case .failure(let refusal)?:
                refused.append(refusal)
            case .success(let lane)? where !seen.insert([lane.repository, lane.lane]).inserted:
                refused.append(Refusal(index: index, id: lane.lane, reason: "repeats an earlier lane in \(lane.repository)"))
            case .success(let lane)?:
                lanes.append(lane)
            }
        }
        self.lanes = lanes
        self.refused = refused
    }
}

/// The optional `releases` list (S-136), read like `lanes`: an entry that cannot be used is
/// refused with why and the rest kept, a repeated repository and version is refused, and a
/// `releases` that is not a list records nothing. No release entry ever costs a row.
struct ReleaseList: Decodable, Sendable {
    /// The usable records, in the command's order; nil when `releases` is not a list.
    let releases: [ReleaseRecord]?
    let refused: [Refusal]

    private struct Slot: Decodable {
        let result: Result<ReleaseRecord, Refusal>

        init(from decoder: any Decoder) throws {
            let index = decoder.codingPath.last?.intValue ?? 0
            do {
                result = .success(try ReleaseRecord(from: decoder))
            } catch let error as DecodingError {
                let version = (try? decoder.container(keyedBy: VersionKey.self)).flatMap { try? $0.decode(String.self, forKey: .version) }
                result = .failure(Refusal(index: index, id: version, reason: RowSlot<QueueItem>.reason(error, below: decoder.codingPath.count)))
            }
        }
    }

    private enum VersionKey: String, CodingKey { case version }

    init(from decoder: any Decoder) throws {
        let slots: [Slot?]
        do {
            slots = try decoder.singleValueContainer().decode([Slot?].self)
        } catch {
            releases = nil
            refused = [Refusal(index: 0, id: nil, reason: "'releases' is not a list")]
            return
        }
        var releases: [ReleaseRecord] = []
        var refused: [Refusal] = []
        var seen: Set<[String]> = []
        for (index, slot) in slots.enumerated() {
            switch slot?.result {
            case nil:
                refused.append(Refusal(index: index, id: nil, reason: "is null, expected a release"))
            case .failure(let refusal)?:
                refused.append(refusal)
            case .success(let release)? where !seen.insert([release.repository, release.version]).inserted:
                refused.append(Refusal(index: index, id: release.version, reason: "repeats an earlier release in \(release.repository)"))
            case .success(let release)?:
                releases.append(release)
            }
        }
        self.releases = releases
        self.refused = refused
    }
}

/// Decodes a command's whole output, refusing a newer format than this build reads.
func decodeDocument<Document: Decodable>(
    _ type: Document.Type, from output: String, format: KeyPath<Document, Int>
) -> Result<Document, CommandFailure.Problem> {
    let document: Document
    do {
        document = try JSONDecoder().decode(Document.self, from: Data(output.utf8))
    } catch let DecodingError.dataCorrupted(context) where context.codingPath.isEmpty {
        // The text Foundation gives varies by release; the prefix does not.
        return .failure(.unreadable("not JSON: " + RowSlot<QueueItem>.reason(.dataCorrupted(context), below: 0)))
    } catch let error as DecodingError {
        return .failure(.unreadable(RowSlot<QueueItem>.reason(error, below: 0)))
    } catch {
        return .failure(.unreadable(String(describing: error)))
    }
    let found = document[keyPath: format]
    guard found <= WorkSourceAdapter.currentFormat else {
        return .failure(.unreadable("format \(found) is newer than the \(WorkSourceAdapter.currentFormat) this build reads"))
    }
    return .success(document)
}

/// One row of a command's list, read on its own so a bad row is refused without losing the others.
struct RowSlot<Row: Decodable & Identifiable & Sendable>: Decodable, Sendable where Row.ID == String {
    let result: Result<Row, Refusal>

    private enum IDKey: String, CodingKey { case id }

    init(from decoder: any Decoder) throws {
        let index = decoder.codingPath.last?.intValue ?? 0
        do {
            result = .success(try Row(from: decoder))
        } catch let error as DecodingError {
            let id = (try? decoder.container(keyedBy: IDKey.self)).flatMap { try? $0.decode(String.self, forKey: .id) }
            let named = id.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            result = .failure(Refusal(index: index, id: named, reason: Self.reason(error, below: decoder.codingPath.count)))
        }
    }

    /// The usable rows, and the refused ones. A row repeating an earlier row's key is refused. The
    /// key is the id by default: for the queue the id is the key, so a display number shared across
    /// projects (S-131) never relaxes this. A list whose ids repeat across projects, as decisions'
    /// do (B-29), passes its own `key` and the `repeated` reason for a row it refuses.
    static func split(
        _ slots: [RowSlot], key: (Row) -> [String] = { [$0.id] },
        repeated: (Row) -> String = { _ in "repeats an earlier row's id" }
    ) -> ([Row], [Refusal]) {
        var rows: [Row] = []
        var refused: [Refusal] = []
        var seen: Set<[String]> = []
        for (index, slot) in slots.enumerated() {
            switch slot.result {
            case .success(let row) where seen.contains(key(row)):
                refused.append(Refusal(index: index, id: row.id, reason: repeated(row)))
            case .success(let row):
                seen.insert(key(row))
                rows.append(row)
            case .failure(let refusal):
                refused.append(refusal)
            }
        }
        return (rows, refused)
    }

    /// Why decoding failed, naming the field relative to the row (`'class' is missing`).
    static func reason(_ error: DecodingError, below depth: Int) -> String {
        func path(_ keys: [any CodingKey]) -> String {
            var text = ""
            for key in keys.dropFirst(depth) {
                if let index = key.intValue { text += "[\(index)]" } else { text += text.isEmpty ? key.stringValue : ".\(key.stringValue)" }
            }
            return text
        }
        func field(_ keys: [any CodingKey], _ rest: String) -> String {
            let name = path(keys)
            return name.isEmpty ? rest : "'\(name)' \(rest)"
        }
        switch error {
        case let .keyNotFound(key, context):
            return field(context.codingPath + [key], "is missing")
        case let .typeMismatch(type, context):
            return field(context.codingPath, path(context.codingPath).isEmpty ? "is not an object" : "is not a \(type)")
        case let .valueNotFound(type, context):
            return field(context.codingPath, "is null, expected a \(type)")
        case let .dataCorrupted(context):
            let underlying = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return field(context.codingPath, underlying ?? context.debugDescription)
        @unknown default:
            return String(describing: error)
        }
    }
}

/// The work source: runs the queue and decisions commands, and keeps the last good answer of
/// each when a later run fails, marked stale with its age. The loop calls `itemBoundary()` after
/// every item, so the queue is re-derived each time (SPEC.md, Work source).
public actor WorkSource {
    public private(set) var state: QueueState
    private var settings: WorkSourceSettings
    private let queue: WorkSourceAdapter
    private let decisions: DecisionsAdapter
    private let clock: any CroisquesseinClock

    public init(
        settings: WorkSourceSettings, runner: any ProcessRunner = SystemProcessRunner(),
        clock: any CroisquesseinClock = SystemClock(), home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        let command = WorkSourceCommand(runner: runner, clock: clock, home: home)
        self.settings = settings
        self.clock = clock
        queue = WorkSourceAdapter(command: command)
        decisions = DecisionsAdapter(command: command)
        state = QueueState()
        state.queueRead.isSet = Self.isSet(settings.queueCommand)
        state.decisionsRead.isSet = Self.isSet(settings.decisionsCommand)
    }

    /// Takes new settings. A command that changes is read afresh, so its old answer is dropped.
    public func update(_ settings: WorkSourceSettings) {
        if settings.queueCommand != self.settings.queueCommand {
            state.items = []
            state.refusedItems = []
            state.maintainerRows = []
            state.lanes = nil
            state.refusedLanes = []
            state.releases = nil
            state.refusedReleases = []
            state.currentVersion = nil
            state.order = nil
            state.queueRead = CommandRead(isSet: Self.isSet(settings.queueCommand))
        }
        if settings.decisionsCommand != self.settings.decisionsCommand {
            state.decisions = []
            state.refusedDecisions = []
            state.decisionsRead = CommandRead(isSet: Self.isSet(settings.decisionsCommand))
        }
        self.settings = settings
    }

    /// An item boundary: an item has ended, so the queue and decisions are read again.
    @discardableResult
    public func itemBoundary() async -> QueueState {
        await refresh()
    }

    /// Runs each set command once. A failure keeps the last good answer and records why.
    @discardableResult
    public func refresh() async -> QueueState {
        if Self.isSet(settings.queueCommand) {
            let result = await queue.read(settings.queueCommand)
            switch result {
            case .success(let reading):
                state.items = reading.items
                state.refusedItems = reading.refused
                state.currentVersion = reading.currentVersion
                state.maintainerRows = reading.maintainerRows
                state.lanes = reading.lanes
                state.refusedLanes = reading.refusedLanes
                state.releases = reading.releases
                state.refusedReleases = reading.refusedReleases
                state.queueRead = CommandRead(isSet: true, readAt: clock.now)
            case .failure(let problem):
                state.queueRead.failure = CommandFailure(at: clock.now, problem: problem)
            }
        }
        if Self.isSet(settings.decisionsCommand) {
            let result = await decisions.read(settings.decisionsCommand)
            switch result {
            case .success(let reading):
                state.decisions = reading.decisions
                state.refusedDecisions = reading.refused
                state.decisionsRead = CommandRead(isSet: true, readAt: clock.now)
            case .failure(let problem):
                state.decisionsRead.failure = CommandFailure(at: clock.now, problem: problem)
            }
        }
        if state.queueRead.readAt != nil {
            state.order = order()
        }
        return state
    }

    /// D-17: only the queue command can remove a declared wait. The decisions command supplies
    /// the gate's owed list, even when the two commands briefly see different remote revisions.
    private func order() -> OrderDecision {
        let rows = state.items
        let rowsByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.repository) })
        let parked = Dictionary(
            state.maintainerRows.compactMap { row -> (String, String)? in
                guard rowsByID[row.id] == row.repository else { return nil }
                return (row.id, row.nextAction ?? "the maintainer owns the next action")
            }, uniquingKeysWith: { first, _ in first })
        return Order.decide(rows, currentVersion: state.currentVersion, parked: parked)
    }

    /// Checks a dispatch of `id` against the order over the last good queue. A departure from the
    /// order is logged in `state.departures` with `reason`, and returned; the order's own next row
    /// returns nil. A decision owed, or an id the queue does not hold, is refused and nothing is logged.
    @discardableResult
    public func dispatch(_ id: String, reason: String = OrderDeparture.byHand) throws(DispatchRefusal) -> OrderDeparture? {
        let order = state.order ?? Order.decide(state.items, currentVersion: state.currentVersion)
        let departure = try order.departure(dispatching: id, in: state.items, reason: reason, at: clock.now)
        if let departure { recordDeparture(departure) }
        return departure
    }

    func recordDeparture(_ departure: OrderDeparture) {
        state.departures.append(departure)
    }

    private static func isSet(_ command: String) -> Bool {
        !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
