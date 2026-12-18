# Everyday usability and polish

A person should know which item an action affects, what prevents a start and how
to get back. Keep the [workspace](WORKSPACE.md) journeys and one editor per setting.
The [slice records](slices/v1.5.0/) carry the individual checks. Use the
[delivery notes](SLICE-CHECKS.md) to prepare independent work and reuse evidence.

## Rules across views

- Keep project plus stable queue key separate from the display ID. A followed
  prerequisite names the origin and target. A result link names an execution.
  A hidden selection may be remembered but cannot keep offering actions.
- Count queue state from actual records. Only claim work can start when the current
  preview verifies it. Treat missing information as unknown. Show the next remedy
  beside its reason. Preserve the final start check and bounded run scope.
- Change host opens a chooser over the active connection. Keep refreshing that host.
  Failed validation stays recoverable in the chooser. Cancel returns to the same
  place. A successful switch invalidates the old generation and private state
  before displaying new data. Never transfer open actions to another host.
  Keep [remote permissions](../SPEC.md#remote-actions) and trust checks unchanged.
- Prioritise readable type, status, complete titles and the next action. Align
  headings, rows and buttons, keep secondary actions legible and group technical
  details behind disclosure. Let controls wrap before text clips. Use meaningful
  centered empty states and recent relevant history only where it exists.

## Evidence

Use the [isolated harness](WORKSPACE.md#verification) and the named fixture as a
seed. Keep variants local to each suite. Use the lane’s catalogue for new strings.
Reuse existing views for [paired captures](DEVELOPMENT.md#captures). If a new
state is needed the slice also owns `Tests/Fixtures/state/polish-NNN.json` and
one `polish-NNN` registration in `Sources/CroisquesseinUI/Capture/ViewCatalog.swift`
with NNN replaced by its number. Follow [hub rules](../LANES.md#hub-files).
Attach sanitized light and dark pairs for every designed state under D-25.

Exercise the actual controls as well. The schemes have no native UI test plan.
Run the brief’s filtered Swift Testing suite under the build lease. Launch the
built Mac app with the [isolated configuration](DEVELOPMENT.md#runtime-state)
from the [workspace walkthrough](WORKSPACE.md#walkthrough) and use the
[iPad scheme](DEVELOPMENT.md#running-the-ipad-board) for client work. Use only
disposable hosts, identities and fixture commands. Serialize pointer and device use.
Keep the [code gate](../CLAUDE.md#verification). Record live observations apart
from model tests and captures. A fixture reconnect cannot prove real polling.
Missing device, VoiceOver or native observations stay explicit and unverified.

For each change run the affected steps. For S-186 repeat the complete journey.

1. On Mac test fresh and restored launch. Switch Sessions and Decisions twice at
   1280×800. Check long questions at 700 and 900 points wide, Projects at
   900×450, remote at 1033×562 and all ten local destinations at 1920 wide.
2. Follow Overview counts, search a filtered duplicate, page and resize. Trace a
   prerequisite through Accounts and back. Open setup, return, review and cancel.
   Inspect partial planning data and switch to a result without stale actions.
3. Inspect a stopped request, active workers and idle states. Follow Metrics to
   Activity and an exact attempt. Return by keyboard. Try long translations,
   reduced motion and VoiceOver in light and dark.
4. On both clients find a card, review, cancel a host change, fail one and return.
   Observe a subsequent real read from the same isolated host. Switch successfully
   and verify separation. On physical iPad repeat in narrow Split View at largest
   type with touch. Keep simulator evidence separate from on-device observations.

No slice starts real work, changes permissions, replaces installed dispatch proof
or releases a build.
