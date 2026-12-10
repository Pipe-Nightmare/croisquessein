# Croisquessein — Issues

Open local defects (`B-NN`) and housekeeping (`H-NN`) only. IDs are permanent and never reused.
Standards violations belong in [FIX-BACKLOG.md](FIX-BACKLOG.md); planned product work belongs
in [ROADMAP.md](ROADMAP.md). A repeated issue in another repo is a standards promotion
candidate, not a second local copy. Remove completed rows; git is the record.
Priority: P1 loses data or blocks required delivery; P2 correctness/reproducibility; P3 hygiene.
Each row's evidence starts with its lane, `Lane <NAME>.`, as [LANES.md](LANES.md#issues) assigns it.

## Bugs

| ID | Sev | Evidence and next action |
|---|---|---|

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
| H-01 | P3 | Lane CONFIG. `docs/ADAPTERS.md` (Processes and time) says nothing calls `Process` directly, but `ConfigSource.commit()` (`Config/ConfigSource.swift`, S-11) and the `git check-ignore` call in `Config/ClaudeRenderTarget.swift` (S-12) do. Route both through S-09's `ProcessRunner` so tests can use `FakeProcessRunner`, and keep the docs line true. |
