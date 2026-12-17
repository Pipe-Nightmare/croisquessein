# WORKSPACE

## Workspace redesign

One worker owns the [native redesign](../WORKSPACE.md) across SwiftUI, local service adapters,
fixtures and shared client presentation. Follow the [lane rules](../../LANES.md#concurrency).
Select v1.4.0 and take the first eligible [record](../slices/v1.4.0/) in numeric order.
Land each change before taking its successor except within the [Sessions pilot](#sessions-pilot). Recheck open branches and shared files before each claim.

Leave S-128 and S-129 with their installed proof owners. Coordinate overlapping Board, service,
capture and device work before editing. [B-22](../issues/B-22.md) belongs to REMOTE-HOST.
Consume its safe reason when available. Never infer a canary wait from a generic refusal.
Keep the six parked records out of this lane.

## Sessions pilot

[Follow multiple workers](../slices/v1.4.0/S-147.md) and [review a run at each gate](../slices/v1.4.0/S-148.md)
share the Sessions view, captures and strings for one run. This is the only
[listed pair](../landing-pairs.json) under [D-18](../decisions/D-18.md).

1. Check fresh master and live claims. Both must be open, in scope, unclaimed and in
   WORKSPACE. S-146 must have landed, S-147 must be next and eligible and only S-147
   may block S-148. Claim both together under S-147 with one owner and one branch.
   There is no independent early start on S-148.
2. Implement S-147 first. Verify its brief and keep a separate commit before starting
   S-148. Implement S-148 and recheck the shared view. Keep both tracker rows, filtered
   tests, walkthroughs, localization and accessibility checks, light and dark captures
   and outcomes separately identifiable. Record any unobserved behaviour.
3. Run the full local gate once on the final tree. Open one pull request ending in
   `(S-147, S-148)` with both sets of evidence. Confirm the required GitHub test and
   squash merge on master for both before taking S-149.
4. Use separate landings in order if the conditions fail, either brief cannot pass
   independently, review becomes unwieldy, or the change would introduce a migration,
   permission change or destructive control. Preserve work already done. Land the
   verified first change alone, then refresh before taking the second.
