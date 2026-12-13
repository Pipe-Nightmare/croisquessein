import Foundation

/// Tokens a session used, by kind. Adapters fill what their CLI reports; a kind the CLI does not
/// report stays 0.
public struct TokenCounts: Codable, Equatable, Sendable {
    public var input: Int
    public var output: Int
    /// Input tokens written to the prompt cache.
    public var cacheWrite: Int
    /// Input tokens read from the prompt cache.
    public var cacheRead: Int

    public init(input: Int = 0, output: Int = 0, cacheWrite: Int = 0, cacheRead: Int = 0) {
        self.input = input
        self.output = output
        self.cacheWrite = cacheWrite
        self.cacheRead = cacheRead
    }

    public static let zero = TokenCounts()

    /// Every kind added up.
    public var total: Int { input + output + cacheWrite + cacheRead }

    public static func + (lhs: TokenCounts, rhs: TokenCounts) -> TokenCounts {
        TokenCounts(
            input: lhs.input + rhs.input, output: lhs.output + rhs.output,
            cacheWrite: lhs.cacheWrite + rhs.cacheWrite, cacheRead: lhs.cacheRead + rhs.cacheRead
        )
    }
}

/// How the CLI's process ended, as a session reports it: an exit status or the signal that ended
/// it, with everything it wrote to standard error.
public struct SessionExit: Codable, Equatable, Sendable {
    /// The exit status, or nil when a signal ended the process.
    public var status: Int32?
    /// The signal that ended the process, or nil when it exited.
    public var signal: Int32?
    public var stderr: String

    public init(status: Int32? = nil, signal: Int32? = nil, stderr: String = "") {
        self.status = status
        self.signal = signal
        self.stderr = stderr
    }

    public init(_ exit: ProcessExit) {
        switch exit.reason {
        case .exited(let status): self.init(status: status, stderr: exit.stderr)
        case .signalled(let signal): self.init(signal: signal, stderr: exit.stderr)
        }
    }
}

/// An out-of-quota notice a CLI printed: the text as given and, when the text or the event states
/// one, the absolute time the limit resets.
public struct LimitNotice: Codable, Equatable, Sendable {
    public var text: String
    public var resetsAt: Date?

    public init(text: String, resetsAt: Date? = nil) {
        self.text = text
        self.resetsAt = resetsAt
    }
}

/// One thing a headless session did, parsed from its CLI's output (SPEC.md, Adapter interface:
/// messages, tool calls, token counts, exit). Provider-neutral: S-16's Claude Code parser and
/// S-17's Codex parser both produce these.
///
/// A line the parser does not understand is never dropped: it becomes `raw`, in order.
public enum SessionEvent: Equatable, Sendable {
    /// The CLI reported its session: its own id and, when it names one, the model.
    case started(session: String, model: String?)
    /// Text the agent wrote.
    case message(String)
    /// The agent called a tool. `arguments` is the call's input as compact JSON with sorted keys.
    case toolCall(id: String, name: String, arguments: String)
    /// A tool call's result came back; `isError` when the tool reported a failure. `output` is the
    /// text the tool returned, as the CLI reported it, or nil when it reported none (S-21 keeps
    /// the last test command's).
    case toolResult(id: String, isError: Bool, output: String? = nil)
    /// The CLI hit a usage limit.
    case limit(LimitNotice)
    /// The CLI's final result for the run. `isError` is the CLI's own verdict; `text` is its final
    /// reply or failure text, when it gave one.
    case result(isError: Bool, text: String?)
    /// The session's token totals, summed over every model it used. Once per session, before
    /// `exit`.
    case tokens(TokenCounts)
    case usage(AttemptUsage)
    /// A line the parser did not understand, exactly as the CLI printed it.
    case raw(String)
    /// The process ended. Always the last event.
    case exit(SessionExit)
}

extension SessionEvent {
    /// `value` as compact JSON with sorted keys, as a tool call's arguments are kept; `{}` when
    /// there is none.
    static func compactJSON(_ value: Any?) -> String {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Export encoding

extension SessionEvent: Codable {
    /// Each event encodes as one object whose `kind` names the case, so an export reads as a list
    /// of `{"kind": "message", "text": …}` objects.
    private enum CodingKeys: String, CodingKey {
        case kind, session, model, text, id, name, arguments, isError, output, resetsAt, tokens, usage, line, exit
    }

    private enum Kind: String, Codable {
        case started, message, toolCall = "tool call", toolResult = "tool result", limit, result, tokens, usage, raw, exit
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .started(let session, let model):
            try container.encode(Kind.started, forKey: .kind)
            try container.encode(session, forKey: .session)
            try container.encodeIfPresent(model, forKey: .model)
        case .message(let text):
            try container.encode(Kind.message, forKey: .kind)
            try container.encode(text, forKey: .text)
        case .toolCall(let id, let name, let arguments):
            try container.encode(Kind.toolCall, forKey: .kind)
            try container.encode(id, forKey: .id)
            try container.encode(name, forKey: .name)
            try container.encode(arguments, forKey: .arguments)
        case .toolResult(let id, let isError, let output):
            try container.encode(Kind.toolResult, forKey: .kind)
            try container.encode(id, forKey: .id)
            try container.encode(isError, forKey: .isError)
            try container.encodeIfPresent(output, forKey: .output)
        case .limit(let notice):
            try container.encode(Kind.limit, forKey: .kind)
            try container.encode(notice.text, forKey: .text)
            try container.encodeIfPresent(notice.resetsAt, forKey: .resetsAt)
        case .result(let isError, let text):
            try container.encode(Kind.result, forKey: .kind)
            try container.encode(isError, forKey: .isError)
            try container.encodeIfPresent(text, forKey: .text)
        case .usage(let usage):
            try container.encode(Kind.usage, forKey: .kind)
            try container.encode(usage, forKey: .usage)
        case .tokens(let counts):
            try container.encode(Kind.tokens, forKey: .kind)
            try container.encode(counts, forKey: .tokens)
        case .raw(let line):
            try container.encode(Kind.raw, forKey: .kind)
            try container.encode(line, forKey: .line)
        case .exit(let exit):
            try container.encode(Kind.exit, forKey: .kind)
            try container.encode(exit, forKey: .exit)
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .started:
            self = .started(
                session: try container.decode(String.self, forKey: .session),
                model: try container.decodeIfPresent(String.self, forKey: .model))
        case .message:
            self = .message(try container.decode(String.self, forKey: .text))
        case .toolCall:
            self = .toolCall(
                id: try container.decode(String.self, forKey: .id),
                name: try container.decode(String.self, forKey: .name),
                arguments: try container.decode(String.self, forKey: .arguments))
        case .toolResult:
            self = .toolResult(
                id: try container.decode(String.self, forKey: .id),
                isError: try container.decode(Bool.self, forKey: .isError),
                output: try container.decodeIfPresent(String.self, forKey: .output))
        case .limit:
            self = .limit(LimitNotice(
                text: try container.decode(String.self, forKey: .text),
                resetsAt: try container.decodeIfPresent(Date.self, forKey: .resetsAt)))
        case .result:
            self = .result(
                isError: try container.decode(Bool.self, forKey: .isError),
                text: try container.decodeIfPresent(String.self, forKey: .text))
        case .usage:
            self = .usage(try container.decode(AttemptUsage.self, forKey: .usage))
        case .tokens:
            self = .tokens(try container.decode(TokenCounts.self, forKey: .tokens))
        case .raw:
            self = .raw(try container.decode(String.self, forKey: .line))
        case .exit:
            self = .exit(try container.decode(SessionExit.self, forKey: .exit))
        }
    }
}
