import Foundation

/// Disjoint token components. Reasoning is a subset of output. Absent means unreported.
struct UsageCounts: Codable, Equatable, Sendable {
    var input: Int?
    var output: Int?
    var cacheWrite: Int?
    var cacheRead: Int?
    var reasoning: Int?
    var calls: Int?
    /// Codex can report inclusive input without breaking out the cached share.
    var inclusiveInput: Int?

    var tokens: TokenCounts {
        TokenCounts(input: input ?? inclusiveInput ?? 0, output: output ?? 0, cacheWrite: cacheWrite ?? 0, cacheRead: cacheRead ?? 0)
    }

    var components: [Int?] { [input, output, cacheWrite, cacheRead, reasoning, calls] }
    var valid: Bool {
        guard (inclusiveInput ?? 0) >= 0, inclusiveInput == nil || (input == nil && cacheRead == nil) else { return false }
        var remaining = Int.max - (inclusiveInput ?? 0)
        for count in components.prefix(4).compactMap({ $0 }) {
            guard count >= 0, count <= remaining else { return false }
            remaining -= count
        }
        return (reasoning ?? 0) >= 0 && (reasoning ?? 0) <= (output ?? Int.max) && (calls ?? 0) >= 0
    }

    /// JSONSerialization bridges true to 1. A malformed sample must never enter the ledger.
    static func read(_ raw: [String: Any], source: AttemptUsage.Source) -> Self? {
        let aggregate = source == .claudeModels
        let codex = source == .codexThread
        var invalid = false
        func count(_ key: String) -> Int? {
            guard let value = raw[key] else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let integer = Int(number.stringValue), integer >= 0 else {
                invalid = true
                return nil
            }
            return integer
        }
        let input = count(aggregate ? "inputTokens" : "input_tokens")
        let read = count(aggregate ? "cacheReadInputTokens" : codex ? "cached_input_tokens" : "cache_read_input_tokens")
        var result = Self(
            input: input, output: count(aggregate ? "outputTokens" : "output_tokens"),
            cacheWrite: count(aggregate ? "cacheCreationInputTokens" : codex ? "cache_write_input_tokens" : "cache_creation_input_tokens"),
            cacheRead: read, reasoning: count(aggregate ? "reasoningOutputTokens" : "reasoning_output_tokens"))
        if codex, let input {
            result.input = read.map { input - $0 }
            if read == nil { result.inclusiveInput = input }
        }
        guard !invalid, result.valid, result.inclusiveInput != nil || result.components.contains(where: { $0 != nil }) else { return nil }
        return result
    }
}

public struct AttemptUsage: Codable, Equatable, Sendable {
    enum Source: String, Codable { case claudeMessages, claudeModels, claudeResult, codexThread }
    struct Observation: Codable, Equatable, Sendable {
        let model: String?
        var counts: UsageCounts
    }

    let source: Source
    let observations: [Observation]
    let calls: Int?
    let uncertain: Bool
    var complete: Bool {
        !uncertain && tokens != nil && observations.allSatisfy {
            $0.model != nil && !$0.counts.components.prefix(4).contains(nil)
        }
    }

    /// Keep the existing token event for the live monitor. Never count these rows a second time.
    var tokens: TokenCounts? { Self.sum(observations) }

    static func sum(_ observations: [Observation]) -> TokenCounts? {
        guard !observations.isEmpty else { return nil }
        var total = TokenCounts.zero
        for observation in observations {
            let counts = observation.counts.tokens
            guard Int.max - total.total >= counts.total else { return nil }
            total = total + counts
        }
        return total
    }

    var events: [SessionEvent] {
        [.usage(self)] + (tokens.map { [.tokens($0)] } ?? [])
    }

    static func model(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text.utf8.count <= 128,
              text.allSatisfy({ $0.isLetter || $0.isNumber || ".-_:/".contains($0) }) else { return nil }
        return text
    }
}

/// One optional external observation per run. The original file is never copied.
struct ParentUsage: Codable, Equatable, Sendable {
    var execution: UUID? = nil
    enum Coverage: String, Codable { case exclusive, includingChildren }
    let run: String
    let coverage: Coverage
    let counts: UsageCounts
    let model: String?

    static func read(_ file: URL, run: String) throws -> Self {
        guard file.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        guard value.run == run, value.execution == nil || value.coverage == .exclusive, value.counts.valid, value.counts.inclusiveInput == nil,
              value.counts.components.contains(where: { $0 != nil }),
              value.model == AttemptUsage.model(value.model) else { throw CocoaError(.coderReadCorrupt) }
        return value
    }
}

/// A projection of immutable attempt receipts, never of session text or the quota ledger.
struct RunUsage: Encodable {
    struct Child: Encodable {
        let execution: UUID
        let provider: Provider
        let usage: AttemptUsage?
        let complete: Bool
    }

    let run: String
    let children: [Child]
    let reportedParent: ParentUsage?
    let unallocated: UsageCounts?

    init(folder: URL, importing file: URL? = nil) throws {
        let name = folder.lastPathComponent
        run = name
        let directory = folder.appendingPathComponent("attempts")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var seen: [UUID: AttemptReceipt] = [:]
        for url in files where url.pathExtension == "json" {
            let receipt = try AttemptReceipt.decode(String(contentsOf: url, encoding: .utf8))
            if let usage = receipt.attemptUsage {
                guard usage.observations.allSatisfy({ $0.counts.valid && $0.model == AttemptUsage.model($0.model) }),
                      (usage.calls ?? 0) >= 0, usage.tokens == receipt.usage else {
                    throw CocoaError(.coderReadCorrupt)
                }
            }
            let execution = receipt.identity.execution
            guard receipt.identity.run == name, seen[execution] == nil || seen[execution] == receipt else {
                throw CocoaError(.coderReadCorrupt)
            }
            seen[execution] = receipt
        }
        guard !seen.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        children = seen.values.map {
            Child(execution: $0.identity.execution, provider: $0.provider, usage: $0.attemptUsage,
                  complete: $0.attemptUsage?.complete == true)
        }.sorted { $0.execution.uuidString < $1.execution.uuidString }

        let destination = folder.appendingPathComponent("parent-usage.json")
        var parent = try FileManager.default.fileExists(atPath: destination.path)
            ? ParentUsage.read(destination, run: name) : nil
        if let file {
            let record = try ParentUsage.read(file, run: name)
            if let parent {
                guard record == parent else { throw CocoaError(.fileWriteFileExists) }
            } else {
                try JSONEncoder().encode(record).write(to: destination, options: .withoutOverwriting)
                parent = record
            }
        }
        reportedParent = parent
        if let parent { unallocated = Self.remainder(of: parent, children: children.map(\.usage)) }
        else { unallocated = nil }
    }

    /// Inclusive observations are comparisons only. Subtract known components once,
    /// leaving unknown or inconsistent remainders absent rather than inventing zero.
    static func remainder(of parent: ParentUsage, children: [AttemptUsage?]) -> UsageCounts {
        guard parent.coverage == .includingChildren else { return parent.counts }
        func subtract(_ key: KeyPath<UsageCounts, Int?>) -> Int? {
            guard var remaining = parent.counts[keyPath: key] else { return nil }
            for child in children {
                guard let usage = child, !usage.uncertain, !usage.observations.isEmpty else { return nil }
                let values = key == \.calls ? [usage.calls] : usage.observations.map { $0.counts[keyPath: key] }
                for value in values {
                    guard let value, value >= 0, value <= remaining else { return nil }
                    remaining -= value
                }
            }
            return remaining
        }
        return UsageCounts(input: subtract(\.input), output: subtract(\.output), cacheWrite: subtract(\.cacheWrite),
                           cacheRead: subtract(\.cacheRead), reasoning: subtract(\.reasoning), calls: subtract(\.calls))
    }
}

extension RunFolder {
    public func usageReport(importing file: URL? = nil) throws -> Data {
        let report = try RunUsage(folder: url, importing: file)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(report)
    }
}
