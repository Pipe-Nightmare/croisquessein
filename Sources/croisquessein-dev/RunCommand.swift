// `croisquessein-dev run`: run a scenario against the fake CLIs and export what happened. See
// docs/ADAPTERS.md, Claude Code sessions.
import CroisquesseinKit
import CroisquesseinUI
import Foundation

enum RunCommand {
    static let summary = "Run a scenario against the fake CLIs and export its events and exit"
    static let usage = """
        usage: croisquessein-dev run --scenario <file> --export <file>
          --scenario  a scenario file, such as Tests/Fixtures/scenarios/claude-complete.json
          --export    where to write the export as JSON (its folder is created)
        Prints one line per session (account, item and exit class), per worktree step and, after
        canary steps, per tool (configured, unconfigured with its reason, or due), per clean stop
        (its steps, exit class and whether the sibling survived), and per snapshot attempt, then
        each snapshot ref's git log, one line per captured session, one per hand-off, one per drop and
        one per Dispatch, then the decision log and the best account now, one line per step taken on an
        outcome and each repair item, one per resume decision, and for an unattended run one per item
        taken, its stop and the run folder's files. A scenario with `capture`, `drop` or `unattended`
        steps writes its run folder to `runs/` beside the export. Exits 0
        when the scenario ran, 1 when it could not, 64 on a usage error.
        """

    static func run(_ arguments: [String]) -> Int32 {
        var options: [String: String] = [:]
        var remaining = arguments[...]
        while let flag = remaining.popFirst() {
            guard ["--scenario", "--export"].contains(flag), let value = remaining.popFirst() else {
                return fail("unexpected argument '\(flag)'", status: 64)
            }
            options[flag] = value
        }
        guard let scenario = options["--scenario"] else { return fail("--scenario is required", status: 64) }
        guard let export = options["--export"] else { return fail("--export is required", status: 64) }
        let scenarioFile = absolute(scenario)
        let exportFile = absolute(export)

        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            do {
                outcome.export = try await ScenarioRunner().run(
                    scenarioAt: scenarioFile, runsFolder: exportFile.deletingLastPathComponent().appendingPathComponent("runs"),
                    renderMorningSummary: { summary, zone in MorningSummaryText.body(summary, timeZone: zone) })
            } catch {
                outcome.error = "\(error)"
            }
            done.signal()
        }
        done.wait()

        guard let result = outcome.export else { return fail(outcome.error ?? "the scenario did not run", status: 1) }
        do {
            try FileManager.default.createDirectory(
                at: exportFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ScenarioRunner.encode(result).write(to: exportFile, options: .atomic)
        } catch {
            return fail("cannot write \(exportFile.path): \(error)", status: 1)
        }
        for session in result.sessions {
            // A hand-off (S-22) runs another account's CLI, so each session is named by its own.
            let cli = URL(fileURLWithPath: session.executable).lastPathComponent
            let account = Provider.allCases.first { $0.executableName == cli } ?? result.account
            print("\(account?.displayName ?? "") \(session.item): \(session.exit.name)")
        }
        for step in result.worktrees ?? [] {
            let state = step.worktreeExists ? "worktree at \(step.path ?? "")" : "worktree gone"
            let branch = step.branchExists ? "branch \(step.branch) kept" : "no branch \(step.branch)"
            let base = step.baseCommit.map { " from \($0.prefix(12))" } ?? ""
            print("\(step.step): \(step.removal.map { "\($0), " } ?? "")\(state), \(branch)\(base)")
        }
        for stop in result.stops ?? [] {
            let steps = stop.report.steps.map { step in
                step.step == "verification stop" ? "verification stop (\(step.detail ?? ""))" : step.step
            }
            let sibling = stop.siblingAlive.map { $0 ? "; sibling still running" : "; sibling ended" } ?? ""
            print("stop \(stop.item): \(steps.joined(separator: ", ")); \(stop.exit.name)\(sibling)")
        }
        for snapshot in result.snapshots ?? [] {
            let outcome = snapshot.commit.map { "snapshot \($0.prefix(12)) (\(snapshot.files.count) files)" } ?? "unchanged"
            print("\(snapshot.step): \(snapshot.reason.rawValue) \(snapshot.item), \(outcome)")
        }
        for (item, log) in (result.snapshotLogs ?? [:]).sorted(by: { $0.key < $1.key }) {
            print("git log \(Snapshotter.ref(for: item)):")
            log.forEach { print("  \($0)") }
        }
        for capture in result.captures ?? [] {
            let record = capture.stored
            let output = record.lastOutput.map { "last output of \($0.command)" } ?? "no test output"
            print(
                "capture \(record.item): \(record.exit.name), \(record.tail.count) tail lines, \(output), "
                    + "\(record.tokens.total) tokens, run folder runs/\(capture.folder)")
        }
        for handoff in result.handoffs ?? [] {
            let bundle = handoff.bundle
            let source = bundle.snapshot.map { "snapshot \($0.prefix(12))" } ?? "its branch"
            print(
                "\(handoff.step) \(bundle.item): hand-off \(handoff.count), \(bundle.from.displayName) "
                    + "(\(bundle.exitReason)) to \(bundle.to.displayName) from \(source), bundle runs/\(handoff.bundleFile)")
        }
        for drop in result.drops ?? [] {
            if drop.outcome == "started" {
                print(
                    "\(drop.step): started in \(drop.worktree ?? "") on \(drop.branch ?? ""), "
                        + "brief runs/\(drop.briefFile ?? "")")
            } else {
                print("\(drop.step): refused (\(drop.refusals.joined(separator: "; ")))")
            }
        }
        for dispatch in result.dispatches ?? [] {
            let detail = dispatch.refusals.isEmpty
                ? (dispatch.account.map { " on \($0.displayName)" } ?? "") : " (\(dispatch.refusals.joined(separator: "; ")))"
            print("\(dispatch.step): \(dispatch.outcome)\(detail)")
        }
        for decision in result.decisions ?? [] {
            print("decision: \(decision.line)")
        }
        if result.dispatches != nil {
            print("best account now: \(result.bestAccount?.displayName ?? "none")")
        }
        for outcome in result.outcomes ?? [] {
            let receipt = outcome.receipt.map { " (\($0))" } ?? ""
            print("outcome \(outcome.item)\(receipt): \(outcome.outcome) → \(outcome.next): \(outcome.reason)")
        }
        for repair in result.repairs ?? [] {
            print("repair item \(repair.id): branch \(repair.branch), blocker \(repair.blocker)")
        }
        for resume in result.resumes ?? [] {
            let kept = resume.decision.kind == .park
                ? "; worktree \(resume.worktreeExists ? "kept" : "gone"), branch \(resume.branchExists ? "kept" : "gone"), "
                    + "snapshot \(resume.snapshot.map { String($0.prefix(12)) } ?? "none")"
                : ""
            print("resume at \(resume.clock.formatted(.iso8601)) after \(resume.handoffsBefore) hand-offs: \(resume.decision)\(kept)")
        }
        for run in result.unattended ?? [] {
            for item in run.items {
                print(
                    "\(run.step) item \(item.number) \(item.item) on "
                        + item.accounts.map(\.displayName).joined(separator: " then ")
                        + " at \(item.at.formatted(.iso8601)): \(item.step) (\(item.reason)), brief \(item.brief)")
            }
            for digest in run.digests ?? [] {
                for candidate in digest.improvementCandidates ?? [] {
                    print("milestone after \(digest.taken) items: \(candidate.fingerprint.key) (sightings: \(candidate.sightingCount))")
                }
            }
            print("\(run.step) stopped at \(run.stop.at.formatted(.iso8601)): \(run.stop.reason)")
            print("\(run.step) run folder: \(run.files.joined(separator: ", "))")
        }
        for tool in result.config?.tools ?? [] {
            print("\(tool.provider.displayName): \(tool.status.rawValue)\(tool.reason.map { " (\($0))" } ?? "")")
        }
        print("exported \(exportFile.path)")
        return 0
    }

    /// The scenario's result, handed from the task back to the waiting command.
    private final class Outcome: @unchecked Sendable {
        var export: ScenarioExport?
        var error: String?
    }

    private static func absolute(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded) }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(expanded).standardizedFileURL
    }

    private static func fail(_ message: String, status: Int32) -> Int32 {
        let tail = status == 64 ? "\n\n\(usage)" : ""
        FileHandle.standardError.write(Data("croisquessein-dev run: \(message)\(tail)\n".utf8))
        return status
    }
}
