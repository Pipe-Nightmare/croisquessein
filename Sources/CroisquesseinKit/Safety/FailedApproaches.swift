import Foundation

/// Compare completed attempts, not events from a running session. Use Git tree
/// identities so that changing a commit message alone cannot reset the comparison.
struct FailedApproach: Equatable, Sendable {
    static let reason = "repeated failed approach"
    let execution: UUID
    let action: String
    let check: String
    let diagnostic: String
    let tree: String
    let log: String

    init?(execution: UUID, receipt: String?, output: CapturedOutput?, tree: String?, folder: String?) {
        guard let output, output.isError, let tree, !tree.isEmpty, let folder, !folder.isEmpty else { return nil }
        func normalized(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let command = normalized(output.command)
        let lines = output.output.split(whereSeparator: \.isNewline)
            .map { normalized(String($0)) }.filter { !$0.isEmpty }
        let failure = lines.first { $0.localizedCaseInsensitiveContains("error:") }
            ?? lines.first { $0.localizedCaseInsensitiveContains("failed") }
            ?? lines.last
        guard !command.isEmpty, let failure else { return nil }
        // A worker may identify the attempted fix separately from the check.
        // Do not treat incidental changes to the rest of its prose as progress.
        let approach = receipt?.split(whereSeparator: \.isNewline)
            .first { $0.hasPrefix("Approach:") }.map { normalized(String($0.dropFirst("Approach:".count))) }
        self.execution = execution
        action = approach.flatMap { $0.isEmpty ? nil : $0 } ?? command
        check = command
        diagnostic = failure
        self.tree = tree
        log = URL(fileURLWithPath: folder).appendingPathComponent(RunFolder.lastOutputFile).path
    }

    func repeats(_ prior: Self) -> Bool {
        execution != prior.execution && action == prior.action && check == prior.check
            && diagnostic == prior.diagnostic && tree == prior.tree
    }
}

extension Store {
    /// At most the last two reported outcomes. A limit or a pending
    /// verification is not an outcome. Never bridge an intervening success.
    func failedAttempts(for item: QueueItem) throws -> [(AttemptReceipt, SessionRecord)] {
        let rows = try open().query("""
            SELECT a.record, s.record FROM attempts a JOIN sessions s ON a.session_id = s.id
            WHERE a.repository = ? AND a.item = ? AND json_extract(a.record, '$.reportedOutcome') IS NOT NULL
            ORDER BY a.session_id DESC LIMIT 2
            """, [.text(item.repository), .text(item.id)])
        var failures: [(AttemptReceipt, SessionRecord)] = []
        for row in rows {
            guard case .text(let receipt) = row[0], case .text(let session) = row[1] else { break }
            let attempt = try AttemptReceipt.decode(receipt)
            guard attempt.reportedOutcome == .failed else { break }
            failures.append((attempt, try SessionRecord.decoded(Data(session.utf8))))
        }
        return failures
    }
}

extension FailedApproach {
    /// Resolve only captured checkpoints in the verified checkout. A missing
    /// checkpoint, command or diagnostic cannot establish a repeat.
    static func history(
        for item: QueueItem, store: Store, git: Git, worktree: URL
    ) async throws -> [Self] {
        var result: [Self] = []
        for (attempt, session) in try await store.failedAttempts(for: item) {
            guard session.exit == .completed, session.runaway == nil, session.lastOutput?.isError == true,
                  let tip = session.snapshot ?? session.checkpointHead, !tip.isEmpty, tip.allSatisfy(\.isHexDigit),
                  let tree = try? await git.run(["rev-parse", "--verify", "\(tip)^{tree}"], in: worktree).first,
                  let failure = Self(execution: attempt.identity.execution, receipt: session.receipt,
                                     output: session.lastOutput, tree: tree, folder: session.folder) else { break }
            result.append(failure)
        }
        return result
    }
}
