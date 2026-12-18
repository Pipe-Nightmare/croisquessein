# Everyday usability and polish · delivery notes

Select **v1.5.0** explicitly. Read the [lane rules](../LANES.md#concurrency), the selected
[records](slices/v1.5.0/) and their linked design sections. The [landing rules](../CLAUDE.md#landing)
control branch and pull request scope. This guide changes no required check.

## Keep two independent paths moving

Start with Change host (S-164) and visible project selections (S-167) when both are
free. Work on the remote client can continue while GitHub checks the local queue.
If those paths collide, check the window or configuration lane for independent work.
Select up to two ready assignments. A queued dependency is still open.

- Compare the actual files and behaviours before claiming. Include tests, translations,
  fixtures, routes, capture registrations and work in earlier versions. Apply the
  [hub rule](../LANES.md#hub-files) only to independent additions. A shared behaviour,
  existing string edit or owner handoff waits for the landed base. Reserve real pointer
  use separately. Never run competing native walkthroughs.
- Keep one tracking conversation. Give each assignment a fresh worker, the exact base
  and records, relevant members and suites, demonstration inputs, evidence path and
  one pertinent finding from the last receipt. Read the full assigned briefs. Leave
  unrelated records, logs and images out of the handoff.
- While a pull request runs, prepare the next dependent handoff read-only. When the
  merge is verified, fetch, compare the draft and recheck scope, dependencies, ownership
  and any live rulings. A preview reserves nothing. For example, in an owned checkout
  with a fresh run directory and the prior receipt path set:

```sh
python3 ~/.claude/scripts/slice-handoff.py preview --repo "$PWD" --version v1.5.0 S-165 \
  --previous-receipt "$RECEIPT" > "$RUN/S-165-draft.json"
# After S-164 merges and origin/master is refreshed
python3 ~/.claude/scripts/slice-handoff.py preview --repo "$PWD" --version v1.5.0 S-165 \
  --previous-receipt "$RECEIPT" --recheck "$RUN/S-165-draft.json" > "$RUN/S-165-current.json"
```

Without the maintainer helper, compare the records, base and open dependencies by hand.
Use a single status watcher for each pull request. Save its output and wake on a changed
result. Keep the original build ticket through contention.

## Spend checks on the behaviour that changed

1. Run the relevant named tests while iterating. After a failure rerun the smallest
   failing case first. Capture only the states under repair during iteration. Inspect
   all required light and dark pairs on the final candidate, including accessibility,
   navigation and translations. Use the same unchanged app product for consecutive
   walkthroughs where possible. Preserve original images for the pull request.
2. Follow [scoped coverage](WORKSPACE.md#scoped-coverage) from a clean committed
   candidate. Select existing suites for **all** changed and borrowed units. Give only
   genuinely new suites to `--new-suite`. Plan the common suite set before the first
   checkpoint so an identical after-result can supply the next baseline. Let
   `test/workspace_coverage.py` validate the tree, suite set, settings and toolchain.
   Remeasure on a miss. Keep app, simulator and device evidence distinct. Zero tests or
   missing data cannot prove behaviour.
3. Use an isolated host for connection changes. Confirm Cancel, Escape and failed
   replacement leave the active review intact. Check real window bounds before and
   after navigation. A still image cannot establish a working return path.
4. Run the full local gate on the final implementation candidate, then require the
   protected GitHub test and confirm the squash commit on fetched master. On repair,
   keep the failure and rerun affected checks and the required final gate.

## Short receipt

Keep one line per item with ID, base → checkpoint, changed members, actual test counts,
coverage delta, observed interactions, limitations and evidence paths. Record shared
rechecks, gate, pull request and merge proof once. Preserve failed attempts.
Pass the next worker only the relevant trap and receipt path.

For comparisons record first assignment, pull request opening and merge times, retries,
worker and coordinator model calls and tokens by category when available. Deduplicate
by message ID, count repairs and shared waits once, and divide by verified landed
slices. Compare similar work on the same client. Keep cache reads separate from fresh
input, cache writes and output. Missing figures stay unknown.

## Proposed pairs · inactive

These are candidates for a separate change to [D-18](decisions/D-18.md).
Use single pull requests for v1.5.0 unless that change is approved and both the
landing instructions and machine-readable pair list on master are updated.

If activated, keep Change host (S-164) independent. It touches the live connection. In multi-slice runs,
try the project selection and search pair first. Record the comparison in the run ledger
before using any other pair. If evidence is missing, the trial costs more time or tokens
per landed item than comparable singles, or extra repairs erase the gain, keep singles.
Use matching client, scope and counting rules. No pair is required to finish the plan.

| Order | Shared work | Separate proof |
|---|---|---|
| S-167 → S-168 | Queue selection and search | Visible target, then filtered search recovery |
| S-165 → S-166 | Remote board | One search and review path, then compact and large type |
| S-169 → S-170 | Project detail | Return trail, then readable detail |
| S-171 → S-172 | Start review | Actual blocker, then precise scope |
| S-175 → S-176 | Configuration | Route to field, then compare overrides |
| S-178 → S-179 | History | Results grouped by item, then the timeline for each attempt |
| S-184 → S-185 | Project totals | Lane and release counts, then Overview links |

Check [Landing](../CLAUDE.md#landing) and the [pair list](landing-pairs.json) on fetched master.
No other neighbours qualify. Check both are open, in scope, within the remaining item
bound and free. The first must be next and ready. Only the first may still block the
second. Reserve both records, lanes and all touched files together. Use a single
fresh capable worker and one owned branch named for the first. Include both IDs in
the preview and its recheck. Fall back to singles on uncertainty, overlapping work,
a migration, a permission change, a destructive control or an unwieldy review.

1. Complete the first, including its tracker record, tests, coverage and demonstration.
   Commit it independently. Start the second from this checkpoint and measure against
   that commit. Keep a separate commit and evidence for the second.
2. Recheck both on the final tree. Run the full local gate once on that candidate.
   Require GitHub `test` and include both proof sets in the pull request.
   Count both separately only after verifying the shared squash commit on fetched master.
3. If the second blocks, preserve the work and evidence. Use a fresh owned checkout
   of the first checkpoint, verify it stands alone, run its gates and land only the first.
   Refresh before resuming the second. Never mark incomplete work landed.
