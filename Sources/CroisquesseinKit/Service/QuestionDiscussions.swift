import Foundation

/// One turn of a question's local discussion (S-145): what the person said, which account was
/// asked, the conversation it belongs to and how it ended. A turn never answers the question.
public struct DiscussionTurn: Codable, Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        /// The CLI is still replying.
        case replying
        /// The CLI replied; `reply` holds what it said.
        case replied
        /// The person stopped the reply before it came.
        case cancelled
        /// Nothing was started, and why: no account passed its checks, or none could discuss.
        case refused(String)
        /// The CLI started and ended without a reply, and why.
        case failed(String)
    }

    /// The turn's place in its discussion, from 1.
    public let number: Int
    /// What the person said, as they wrote it.
    public let prompt: String
    /// The account asked, or nil when none was.
    public let provider: Provider?
    /// The CLI's own id for the conversation, once it named one: what a follow-up reopens.
    public var conversation: String?
    /// What the CLI replied, or nil.
    public var reply: String?
    public var state: State
    public let askedAt: Date
    /// When the reply came, was stopped or failed; nil while replying.
    public var endedAt: Date?

    public var id: Int { number }

    public init(
        number: Int, prompt: String, provider: Provider?, conversation: String? = nil, reply: String? = nil,
        state: State, askedAt: Date, endedAt: Date? = nil
    ) {
        self.number = number
        self.prompt = prompt
        self.provider = provider
        self.conversation = conversation
        self.reply = reply
        self.state = state
        self.askedAt = askedAt
        self.endedAt = endedAt
    }

    private enum CodingKeys: String, CodingKey {
        case number, prompt, provider, conversation, reply, state, reason, askedAt, endedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        number = try container.decode(Int.self, forKey: .number)
        prompt = try container.decode(String.self, forKey: .prompt)
        provider = try container.decodeIfPresent(Provider.self, forKey: .provider)
        conversation = try container.decodeIfPresent(String.self, forKey: .conversation)
        reply = try container.decodeIfPresent(String.self, forKey: .reply)
        let reason = try container.decodeIfPresent(String.self, forKey: .reason) ?? ""
        switch try container.decode(String.self, forKey: .state) {
        case "replying": state = .replying
        case "replied": state = .replied
        case "cancelled": state = .cancelled
        case "refused": state = .refused(reason)
        case "failed": state = .failed(reason)
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .state, in: container, debugDescription: "'\(other)' is not a discussion turn's state")
        }
        askedAt = try ISO8601Text.date(container.decode(String.self, forKey: .askedAt), key: .askedAt, in: container)
        endedAt = try container.decodeIfPresent(String.self, forKey: .endedAt).map {
            try ISO8601Text.date($0, key: .endedAt, in: container)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(number, forKey: .number)
        try container.encode(prompt, forKey: .prompt)
        try container.encodeIfPresent(provider, forKey: .provider)
        try container.encodeIfPresent(conversation, forKey: .conversation)
        try container.encodeIfPresent(reply, forKey: .reply)
        switch state {
        case .replying: try container.encode("replying", forKey: .state)
        case .replied: try container.encode("replied", forKey: .state)
        case .cancelled: try container.encode("cancelled", forKey: .state)
        case .refused(let reason):
            try container.encode("refused", forKey: .state)
            try container.encode(reason, forKey: .reason)
        case .failed(let reason):
            try container.encode("failed", forKey: .state)
            try container.encode(reason, forKey: .reason)
        }
        try container.encode(ISO8601Text.text(askedAt), forKey: .askedAt)
        try container.encodeIfPresent(endedAt.map(ISO8601Text.text), forKey: .endedAt)
    }
}

/// A question's local discussion (S-145): every turn said about one request, kept apart from its
/// ruling. It belongs to the request's id, which names the project, so two projects asking a
/// question with the same id hold two discussions and two conversations.
public struct QuestionDiscussion: Codable, Equatable, Sendable, Identifiable {
    /// The CLI conversation a follow-up reopens.
    public struct Conversation: Equatable, Sendable {
        public let provider: Provider
        public let id: String
    }

    /// The Inbox request it is attached to, such as `decision:example/alpha:D-04`.
    public let entry: String
    /// Oldest first.
    public let turns: [DiscussionTurn]

    public init(entry: String, turns: [DiscussionTurn]) {
        self.entry = entry
        self.turns = turns.sorted { $0.number < $1.number }
    }

    public var id: String { entry }

    /// The conversation the latest turn that named one belongs to: the one a follow-up reopens.
    public var conversation: Conversation? {
        for turn in turns.reversed() {
            if let provider = turn.provider, let id = turn.conversation { return Conversation(provider: provider, id: id) }
        }
        return nil
    }

    /// Whether a reply is on its way.
    public var replying: Bool { turns.last?.state == .replying }

    /// How many turns the CLI answered.
    public var replies: Int { turns.filter { $0.state == .replied }.count }
}

/// The service's local discussions (S-145). A turn starts only when the person says something,
/// on an account that passes the same checks dispatch uses, through a CLI that can discuss, in
/// the question's own folder outside every repository and in the CLI's read-only mode. Follow-ups
/// reopen the question's conversation. Nothing here sends a ruling or unblocks work: only the
/// person's own Record answer reaches the decision tool.
actor QuestionDiscussions {
    /// What a turn may run on, read afresh for each turn.
    struct Accounts: Sendable {
        var adapters: [Provider: any AgentAdapter]
        /// Why an account has no adapter, such as its CLI not being found.
        var unavailable: [Provider: String]
        /// The accounts in the order the person set, the first preferred.
        var order: [Provider]
        /// How long a stopped reply is given before it is killed.
        var grace: Duration
    }

    typealias LoadAccounts = @Sendable () async throws -> Accounts
    typealias Eligible = @Sendable (Provider) async -> Eligibility

    private struct Running {
        var session: AgentSession?
        var task: Task<Void, Never>?
        var grace: Duration = StopSettings().grace
        var stopping = false
    }

    private enum Choice {
        case ready(any DiscussionAdapter, grace: Duration)
        case refused(String)
    }

    private let store: Store
    private let clock: any CroisquesseinClock
    private let folder: URL
    private let accounts: LoadAccounts
    private let eligibility: Eligible
    private var running: [String: Running] = [:]

    /// Discussions kept in `store`, each run in its own folder under `folder`.
    init(
        store: Store, clock: any CroisquesseinClock, folder: URL, accounts: @escaping LoadAccounts,
        eligibility: @escaping Eligible
    ) {
        self.store = store
        self.clock = clock
        self.folder = folder
        self.accounts = accounts
        self.eligibility = eligibility
    }

    /// Says `prompt` in `entry`'s discussion. Returns once the turn is recorded: replying, or
    /// refused with why when no account could take it. The reply arrives in the background.
    func discuss(_ prompt: String, entry: InboxItem, decision: OwedDecision?) async throws {
        let said = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { throw InboxActionError.missingPrompt }
        guard running[entry.id] == nil else { throw InboxActionError.discussionUnderway }
        running[entry.id] = Running()
        let earlier: [DiscussionTurn]
        do {
            earlier = try await store.discussionTurns()[entry.id] ?? []
        } catch {
            running[entry.id] = nil
            throw error
        }
        let linked = QuestionDiscussion(entry: entry.id, turns: earlier).conversation
        let number = (earlier.map(\.number).max() ?? 0) + 1
        let adapter: any DiscussionAdapter
        switch await choose(linked) {
        case .refused(let reason):
            let turn = DiscussionTurn(
                number: number, prompt: said, provider: linked?.provider, conversation: linked?.id,
                state: .refused(reason), askedAt: clock.now, endedAt: clock.now)
            defer { running[entry.id] = nil }
            try await store.saveDiscussionTurn(turn, entry: entry.id)
            return
        case .ready(let chosen, let grace):
            adapter = chosen
            running[entry.id]?.grace = grace
        }
        var turn = DiscussionTurn(
            number: number, prompt: said, provider: adapter.provider, conversation: linked?.id, state: .replying,
            askedAt: clock.now)
        do {
            try await store.saveDiscussionTurn(turn, entry: entry.id)
        } catch {
            running[entry.id] = nil
            throw error
        }
        let session: AgentSession
        do {
            let home = folder(for: entry.id)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            session = try adapter.discuss(DiscussionRequest(
                prompt: Self.prompt(said, entry: entry, decision: decision, first: linked == nil),
                conversation: linked?.id, folder: home))
        } catch {
            turn.state = .failed("the CLI could not be started: \(error)")
            turn.endedAt = clock.now
            defer { running[entry.id] = nil }
            try await store.saveDiscussionTurn(turn, entry: entry.id)
            return
        }
        running[entry.id]?.session = session
        running[entry.id]?.task = Task { await self.follow(session, adapter: adapter, turn: turn, entry: entry.id) }
    }

    /// Stops the reply on its way in `entryID`'s discussion, cleanly, and waits for the turn to be
    /// recorded as stopped. Nothing on its way: nothing happens.
    func stop(_ entryID: String) async {
        guard let run = running[entryID], let session = run.session else { return }
        running[entryID]?.stopping = true
        _ = await CleanStop(clock: clock, grace: run.grace).stop(session)
        await run.task?.value
    }

    /// Stops every reply on its way: the service is stopping.
    func stopAll() async {
        for entry in running.keys { await stop(entry) }
    }

    /// Waits until no reply is on its way.
    func settled() async {
        while let task = running.values.lazy.compactMap(\.task).first { await task.value }
    }

    /// The discussions of `entries`. A turn left replying by a service that stopped is recorded as
    /// failed, so it never waits for a reply that cannot come.
    func discussions(for entries: Set<String>) async -> [QuestionDiscussion] {
        guard let all = try? await store.discussionTurns() else { return [] }
        var result: [QuestionDiscussion] = []
        for (entry, turns) in all where entries.contains(entry) {
            var turns = turns
            if let last = turns.indices.last, turns[last].state == .replying, running[entry] == nil {
                turns[last].state = .failed("The reply was lost when the background service stopped.")
                turns[last].endedAt = clock.now
                try? await store.saveDiscussionTurn(turns[last], entry: entry)
            }
            result.append(QuestionDiscussion(entry: entry, turns: turns))
        }
        return result
    }

    /// The account a turn runs on: the linked conversation's own, or else the first in the
    /// person's order whose CLI can discuss and which passes the same checks dispatch uses.
    private func choose(_ linked: QuestionDiscussion.Conversation?) async -> Choice {
        let accounts: Accounts
        do {
            accounts = try await self.accounts()
        } catch {
            return .refused("The account settings could not be read: \(error)")
        }
        if let linked {
            let name = linked.provider.displayName
            guard let adapter = accounts.adapters[linked.provider] as? any DiscussionAdapter else {
                let why = accounts.unavailable[linked.provider] ?? "its CLI cannot hold a discussion"
                return .refused("\(name) cannot reopen this conversation: \(why).")
            }
            let eligible = await eligibility(linked.provider)
            guard eligible.mayTakeWork else { return .refused("\(name) cannot take work now: \(eligible).") }
            return .ready(adapter, grace: accounts.grace)
        }
        var reasons: [String] = []
        for provider in accounts.order {
            let name = provider.displayName
            guard let adapter = accounts.adapters[provider] else {
                reasons.append("\(name): \(accounts.unavailable[provider] ?? "its CLI was not found")")
                continue
            }
            guard let discussing = adapter as? any DiscussionAdapter else {
                reasons.append("\(name): its CLI cannot hold a discussion")
                continue
            }
            let eligible = await eligibility(provider)
            guard eligible.mayTakeWork else {
                reasons.append("\(name): \(eligible)")
                continue
            }
            return .ready(discussing, grace: accounts.grace)
        }
        return .refused("No account can discuss this now. " + reasons.joined(separator: "; ") + ".")
    }

    private func follow(_ session: AgentSession, adapter: any DiscussionAdapter, turn started: DiscussionTurn, entry: String) async {
        var turn = started
        var events: [SessionEvent] = []
        for await event in session.events {
            events.append(event)
            // Kept at once, so even a reply lost later reopens the same conversation.
            if case .started(let id, _) = event, turn.conversation != id {
                turn.conversation = id
                try? await store.saveDiscussionTurn(turn, entry: entry)
            }
        }
        let stopped = running[entry]?.stopping ?? false
        turn.endedAt = clock.now
        switch adapter.classifyExit(events, stopRequested: stopped) {
        case .completed:
            if let reply = Self.reply(in: events) {
                turn.reply = reply
                turn.state = .replied
            } else {
                turn.state = .failed("The CLI finished without saying anything.")
            }
        case .killed:
            turn.state = .cancelled
        case .limitReached:
            turn.state = .failed("\(adapter.provider.displayName) reached its usage limit.")
        case .failed(let reason), .crashed(let reason):
            turn.state = .failed(reason)
        }
        try? await store.saveDiscussionTurn(turn, entry: entry)
        running[entry] = nil
    }

    /// The reply: the CLI's final result, else the last thing it wrote.
    static func reply(in events: [SessionEvent]) -> String? {
        let texts = events.compactMap { event -> String? in
            switch event {
            case .result(false, let text?): text
            default: nil
            }
        } + events.reversed().compactMap { event -> String? in
            if case .message(let text) = event { return text }
            return nil
        }
        return texts.lazy.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    }

    /// What the CLI is told. The first turn sets out the question and that nothing may change; a
    /// follow-up is the person's words in a conversation that already holds the question. Each
    /// starts with fixed words, so the person's text is never read as a command-line option.
    static func prompt(_ said: String, entry: InboxItem, decision: OwedDecision?, first: Bool) -> String {
        guard first else { return "The person says: \(said)" }
        let project = entry.repository ?? decision?.repository ?? "its project"
        var lines = [
            "A person is deciding \(entry.subject) for \(project) and wants to talk it through before recording "
                + "a ruling. Help them think it through: explain the trade-offs and ask what you need to know. "
                + "Do not change any file, run anything that changes anything, or record a ruling: the person "
                + "records the answer themselves.",
            "",
            "Question: \(decision?.title ?? entry.title ?? entry.subject)",
        ]
        if let context = decision?.context { lines.append("Context: \(context)") }
        if !entry.reason.isEmpty { lines.append("Why it is asked: \(entry.reason)") }
        if let cited = decision?.citedBy, !cited.isEmpty {
            lines.append("Work waiting on it: \(cited.joined(separator: ", "))")
        }
        lines += ["", "The person says: \(said)"]
        return lines.joined(separator: "\n")
    }

    /// The question's own folder: named for its request, so another project's question with the
    /// same id never shares it, and the same for every turn.
    private func folder(for entry: String) -> URL {
        let name = entry.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? entry
        return folder.appendingPathComponent(name, isDirectory: true)
    }
}

extension Store {
    /// Every discussion turn kept (S-145), by request, oldest first. A turn this build cannot read
    /// is left out, never fatal.
    func discussionTurns() throws -> [String: [DiscussionTurn]] {
        let rows = try open().query("SELECT entry, record FROM question_discussions ORDER BY entry, turn")
        var turns: [String: [DiscussionTurn]] = [:]
        for row in rows {
            guard case .text(let entry) = row[0], case .text(let text) = row[1],
                  let turn = try? JSONDecoder().decode(DiscussionTurn.self, from: Data(text.utf8)) else { continue }
            turns[entry, default: []].append(turn)
        }
        return turns
    }

    /// Keeps `turn` in `entry`'s discussion, replacing the turn with its number.
    func saveDiscussionTurn(_ turn: DiscussionTurn, entry: String) throws {
        let text = String(decoding: try JSONEncoder().encode(turn), as: UTF8.self)
        try open().query("""
            INSERT INTO question_discussions (entry, turn, record) VALUES (?, ?, ?)
            ON CONFLICT (entry, turn) DO UPDATE SET record = excluded.record
            """, [.text(entry), .integer(Int64(turn.number)), .text(text)])
    }
}
