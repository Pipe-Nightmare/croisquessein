# Croisquessein — Issues

Open local defects (`B-NN`) and housekeeping (`H-NN`) only. IDs are permanent and never reused.
Standards violations belong in [FIX-BACKLOG.md](FIX-BACKLOG.md); planned product work belongs
in [ROADMAP.md](ROADMAP.md). A repeated issue in another repo is a standards promotion
candidate, not a second local copy. Remove completed rows; git is the record.
Priority: P1 loses data or blocks required delivery; P2 correctness/reproducibility; P3 hygiene.

## Bugs

| ID | Sev | Evidence and next action |
|---|---|---|
| B-01 | P2 | Lane AGENTS. `ClaudeRenderTargetTests.noFileInTheSourceFolderChangesDuringARender` (S-12) failed twice in S-10's full `./test/run.sh` under machine load, passes alone and on CI. Make it independent of load and of concurrent suites (its own temporary folder, no wall-clock window), and show it passing in a full run. |

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
| H-01 | P3 | Lane AGENTS. `docs/ADAPTERS.md` (Processes and time) says nothing calls `Process` directly, but `ConfigSource.commit()` (`Config/ConfigSource.swift`, S-11) and the `git check-ignore` call in `Config/ClaudeRenderTarget.swift` (S-12) do. Route both through S-09's `ProcessRunner` so tests can use `FakeProcessRunner`, and keep the docs line true. |
