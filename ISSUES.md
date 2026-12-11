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
| B-02 | P2 | Lane LOOP. Waits on S-75. S-42's brief puts every outcome and stop of an unattended run in the decision log, but `Decision.Kind` (`Dispatch/DecisionLog.swift`, DISPATCH's) has no kind for them and S-75 was changing that file, so S-42 records each item's hand-offs and outcome, and the stop, in the run folder's `ledger.jsonl` and the store's `runs` and `run_items` only ([D-48](DECISIONS.md)). Once S-75 has landed, add `outcome`, `resume` and `stop` kinds and have `UnattendedRun` log each with its reason, the stop under the run's name; show them in `RunLoopTests`. |

## Housekeeping

| ID | Sev | Evidence and next action |
|---|---|---|
