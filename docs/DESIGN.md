# Croisquessein design system

Read this before building a view. Views draw **roles**, never raw colours, and use the four type
styles, never a font of their own. The roles live in
[`Palette.swift`](../Sources/CroisquesseinRemoteUI/Palette.swift), the styles in
[`TypeScale.swift`](../Sources/CroisquesseinRemoteUI/TypeScale.swift) and the surface levels in
[`Surfaces.swift`](../Sources/CroisquesseinRemoteUI/Surfaces.swift). This page lists every
value; `PaletteTests` fails if it and `Palette.swift` disagree.


## The specimen

```sh
swift run croisquessein-dev capture --view specimen --state Tests/Fixtures/state/empty.json \
  --appearance light --out /tmp/captures
```

and the same with `--appearance dark` draw every role below as a swatch with its name and hex,
the status roles with symbol and word, the ground and surfaces with each text role's contrast on
them, and the four type styles.

## Using a role

A role is a SwiftUI `ShapeStyle` that resolves from the environment's `colorScheme`:

```swift
Text("Codex").foregroundStyle(Palette.textPrimary)
Capsule().fill(Palette.accountCodex)
Text(detail).typeStyle(.detail).foregroundStyle(Palette.textSecondary)
card.surface(.surface)                       // padding, then the surface in its rounded shape
let hex = Palette.tier2.value(in: scheme)    // the plain value, e.g. for a contrast check
```

The same view draws the same pixels in the running app and in a capture, because both resolve
from `colorScheme` alone and every value is a fixed sRGB colour.

## Rules every role keeps

`PaletteTests` checks each one in light and in dark.

- **Text** roles have at least **4.5:1** WCAG contrast against the ground and both surfaces.
- **Graphic** roles (accounts, tiers, status) have at least **3:1** against the ground and both
  surfaces, so a swatch, bar or symbol holds on any card.
- The account and tier hues are at least **30°** apart on the colour wheel, every pair of the
  eight, and each has HSB saturation of at least **0.45**, so the board reads across a room.
- No role is, or sits near, Signalbox's hazard yellow `#FFD400` or near-black `#111315`.
- Each light and dark value is designed for its appearance, not inverted: light roles are deep
  enough for the lavender-white ground, dark ones bright enough for the indigo ground, and an
  account or tier keeps its hue in both.

## Ground and surfaces

The ground and its light and dark values come from [S-02's palette](brand/README.md#palette).

| Role | Light | Dark | Use |
| --- | --- | --- | --- |
| `ground` | `#F6F3FF` | `#221A5A` | The calm ground every window sits on: lavender white, deep indigo |
| `surface` | `#FFFFFF` | `#2B2269` | First level: cards, panels, the sidebar |
| `raised` | `#EAE4FF` | `#352B7A` | Second level: a card on a card, a popover, the focused item |

In light the first surface lifts to white and the second sinks to a deeper lavender well; in
dark each level is a lighter indigo, as macOS raises surfaces. Surfaces have a 14-point corner
radius (`raised`: 10), 20 points of padding and 20 points between them (`Surfaces`).

## Text

| Role | Light | Dark | Use |
| --- | --- | --- | --- |
| `textPrimary` | `#1C1446` | `#F6F3FF` | Titles, numerals, body text. Deep indigo ink, never a colourless black |
| `textSecondary` | `#544B7D` | `#C4BCEB` | Captions, sources, detail |

## Accounts

One vivid hue per account. Version 1 uses the first two. The other three are reserved
for the [provider backlog](../SPEC.md#provider-backlog).

| Role | Light | Dark | Use |
| --- | --- | --- | --- |
| `accountClaudeCode` | `#D2421A` | `#FF7F57` | Claude Code: coral orange |
| `accountCodex` | `#0070F0` | `#4DA0FF` | Codex: blue |
| `account3` | `#4F8500` | `#B3F03C` | The third account: lime |
| `account4` | `#008775` | `#2EE6CF` | The fourth account: teal |
| `account5` | `#4F40FF` | `#8A7FFF` | The fifth account: indigo |

## Tiers

| Role | Light | Dark | Use |
| --- | --- | --- | --- |
| `tier1` | `#0E8A3B` | `#4BEB84` | Tier 1: green |
| `tier2` | `#AC2EF5` | `#CE7AFF` | Tier 2: violet |
| `tier3` | `#E01696` | `#FF61C5` | Tier 3: magenta |

`Palette.tier(n)` gives tier `n`'s role.

## Status

Status never relies on colour alone. Each status role (`StatusRole`) carries an SF Symbol and a
word in the `Design` string table (en, es, de, fr, ja), and a view shows all three: the symbol
in the role's colour, the word in a text role beside it.

| Role | Light | Dark | Use |
| --- | --- | --- | --- |
| `statusRunning` | `#007FBA` | `#00C2FF` | `play.circle.fill`, "Running". A session is running; the dark value is S-02's car cyan |
| `statusWaiting` | `#776DA8` | `#BFB2FF` | `clock`, "Waiting". An item waits its turn; muted on purpose |
| `statusCooling` | `#008391` | `#5CE1F0` | `snowflake`, "Cooling". An account is cooling after a limit |
| `statusAttention` | `#B85400` | `#FF9640` | `exclamationmark.triangle.fill`, "Needs attention" |
| `statusBuilt` | `#8640FF` | `#B08AFF` | `hammer.fill`, "Built". The gate passed; not landed yet |
| `statusLanded` | `#0E8746` | `#3DDC84` | `checkmark.circle.fill`, "Landed". The dark value is S-02's fuel green |
| `statusFailed` | `#E01B36` | `#FF6176` | `xmark.octagon.fill`, "Failed" |

Some status hues sit near an account or tier hue (running near Codex, attention near Claude
Code, landed near tier 1). The symbol and word tell them apart, which is why a view always
shows them.

## Type

System fonts only, four styles, every size in `TypeScale`. Use `.typeStyle(_:)` on a view.

| Style | Size (pt) | Weight | Design | Use |
| --- | --- | --- | --- | --- |
| `numeral` | 40 | bold | rounded, even-width digits | Headline numbers: usage, counts, countdowns |
| `title` | 22 | semibold | default (SF Pro) | A view's or a card's title |
| `body` | 13 | regular | default (SF Pro) | Running text and labels |
| `detail` | 11 | regular | monospaced (SF Mono) | Hashes, paths, branch names, hex values |

## Motion

Three motions, each with one meaning; nothing else moves. Each is a pure function of a phase
from 0 to 1 in [`Motion.swift`](../Sources/CroisquesseinRemoteUI/Motion.swift): a view takes a
phase, asks `Motion` for its values and draws them, so a capture can pin any phase and a test
checks a curve without a clock. `MotionTests` checks every rule below.

| Motion | Means | Curve | Duration |
| --- | --- | --- | --- |
| **Breathe** `Motion.breathe(_:live:)` | A session is live | A seamless loop: at rest at 0 and 1, fullest at 0.5. The mark grows by 8% and its halo from 1.3× to 1.9× its size, opacity 0.18 to 0.42 | `breathPeriod` 4 s, looping |
| **Travel** `Motion.TravelPath` | A hand-off moves from one account to another | From the source card's anchor to the destination's along a curve bowed 22% of the distance to the left of travel (upwards, left to right), easing out and in; never goes back, never loops | `travelDuration` 1.2 s, once |
| **Land** `Motion.land(_:)` | An item has landed | From where the card starts to its landed place, passing it once by about 10% (`landOvershoot` 1.70158), coming back and resting at exactly 1 | `landDuration` 0.9 s, once |

- **A still mark means a still session.** `breathe(_, live: false)` is `Breath.still` at every
  phase: no halo, no growth. A live mark at rest still shows its halo, so a single frame tells
  the two apart.
- Phases outside 0 to 1 wrap for a breath and clamp for travel and land.
- From a clock: `Motion.loopPhase(elapsed:period:)` for a breath and
  `Motion.oncePhase(elapsed:duration:)` for travel and land. Durations are named constants in
  `Motion`; no test measures them in real time.
- SPEC.md asks nothing of the system's Reduce Motion setting, so these motions do not read it.
  Stilling a breath would break the rule above; a view slice that needs Reduce Motion decides
  how first.

The motion specimen draws all three at one phase: a live and a stopped session mark, a tier
token travelling from the Claude Code swatch to the Codex one, and a card landing in its slot.

```sh
swift run croisquessein-dev capture --view motion --state Tests/Fixtures/state/empty.json \
  --appearance light --out /tmp/captures --frames 0,0.25,0.5,0.75,1
```

writes `motion-light-0.png` to `motion-light-1.png` and `motion-light-strip.png`; the same with
`--appearance dark` gives the dark strip.

## The board

The board ([`Board/`](../Sources/CroisquesseinUI/Board/)) draws `QueueState` alone: one column
per class and lane, in class rank then lane order, with cards in queue order. Each card wears its
tier's role down its leading edge and beside its tier word; an untiered card has a dashed
`textSecondary` edge, a dashed circle and the word "Untiered". Its status is a symbol in a role
and a word: eligible (`textPrimary`), waiting on an item (`statusWaiting`), waiting on a decision
(`statusAttention`), running, built (their status roles) and parked (`statusFailed`). Running,
built and parked come from Croisquessein's own state, which later slices supply
([D-20](../DECISIONS.md)). Hovering a card raises it to `raised` with a ring in its tier's role and
draws its lines, beneath the cards, to each item it waits on and each that waits on it; nothing
else draws a line. A stale queue shows its age and the failure in a banner on `raised`.

```sh
swift run croisquessein-dev capture --view board --state Tests/Fixtures/state/board-mixed.json \
  --focus S-14 --appearance light --out /tmp/captures
```

and the same with `--appearance dark`, and with `board-empty.json` and no `--focus`, give the
board's capture pairs.

A landing **lands** only once the remote confirms it (S-41's check; `QueueState.landings`). The
confirmed card leaves its column for the landed place, the board's last column ("Landed"), on
`Motion.land`: it travels the columns between, passes its place once by about 10% and rests there
in `statusLanded` with its symbol and the word "Landed". Its old slot stays open until it rests, so
no card slides under it; then the column closes up. One settle, no loop, nothing else moves. A
worker's "landed" report that the remote has not confirmed stays in its column, still, with
"Landing unconfirmed" in `textSecondary` and an hourglass. A focused card keeps its focus and its
lines while it lands.

```sh
swift run croisquessein-dev capture --view board --state Tests/Fixtures/state/board-landing.json \
  --appearance light --out /tmp/captures --frames 0,0.25,0.5,0.75,1
```

and the same with `--appearance dark`, and with `board-unconfirmed.json` and no `--frames`, give
the landing's strips and the unconfirmed board standing still.

## Compact widths

Projects keeps the whole journey usable where the list and its detail no longer fit side by
side (below a 270-point detail; S-133, S-163):

- **The detail replaces the list** and its Back names the project the list keeps ("Back to
  alpha"). Back unwinds every prerequisite, account and result followed since, and the list
  returns on that row's page with the row selected and the keyboard focus on the list.
- **Following never moves the list.** A prerequisite, a prerequisite that has left the queue
  (its saved result opens instead of a dead end), or an attempt opened from an item's landing
  shows beside the list as a trace, with "Back to S-156" first. The Results filter, the page and
  the remembered row stay as they were.
- **One page is drawn at a time**, in the queue and in an opened release alike; search reaches the
  whole source. The iPad's queue draws only the cards in view, and Back from a compact review
  returns to the card it was opened from. Each card stays a 44-point touch target.
- **Nothing moves.** Returning to a row is a jump, never an animated scroll, so Reduce Motion
  changes nothing here; a running row's mark rests, its halo still telling it from a still one.

`LayoutProbe` (environment `layoutProbe`) records the rows a list draws and the frames of named
parts in tests; nothing records in the apps. The scale check over 2,125 generated rows runs only
with `CROISQUESSEIN_SOAK=1`:

```sh
CROISQUESSEIN_SOAK=1 swift test --filter Workspace163SoakTests
```

Captures: `workspace-163`, `-traced`, `-saved`, `-result`, `-list` and `-stale` at 700x640 and
`workspace-163-release` at 1180x900, over `Tests/Fixtures/state/workspace-163.json`. Native focus,
VoiceOver and physical touch need their own observation; a bitmap cannot show them.

## The Config view

The Config view ([`Config/`](../Sources/CroisquesseinUI/Config/)) draws `ConfigState` alone and
sets the pattern later views follow: one calm ground, panels on `surface`, every state a symbol in
a status role and a word. The source panel shows the folder the latest render read, its commit
and whether it was clean (`statusLanded`), dirty or outside git (`statusWaiting`). Each tool has
a card with its account hue beside its name, its status, its render line (written, refused with
the reason and path in `statusAttention`, failed in `statusFailed`) and its canary (passed,
failed, due or not run, when it last ran and when the next may start, all from the snapshot's
`now`). An unconfigured tool sorts first and is the only card in `statusAttention`, down its
edge and round it; nothing else on the view is loud, and there is no modal. Re-render and
Re-run canaries are capsules on `raised`, which cannot be pressed until the window passes the
engine's actions ([D-35](../DECISIONS.md)).

```sh
swift run croisquessein-dev capture --view config --state Tests/Fixtures/state/config-mixed.json \
  --appearance light --out /tmp/captures
```

and the same with `--appearance dark` give the Config view's capture pair.

## The accounts

The Accounts view ([`Accounts/`](../Sources/CroisquesseinUI/Accounts/)) draws one card per account, side by side,
from the snapshot's `LedgerState` and `ConfigState`. Each card wears its account's role in a band across its top and
a dot beside its name. Its config status (S-13's canary) is a symbol in a role and a word: configured
(`statusLanded`), unconfigured (`statusFailed`, with the failure's reason), canary due (`statusWaiting`) and no
canary yet (`textSecondary`); any but configured adds "Gets no work until a canary passes". Each window shows its
percentage in the numeral style with its source word (reported, estimated, inferred) in an outlined capsule, a bar in
the account's role on a `raised` track, and "Resets in 2 hours"; a window with no figure shows a dash, "no data" and
the track alone. A cooling account carries a banner on `raised` with the `statusCooling` snowflake, the word and
"Back at 16:30, in 1 hour, 30 minutes", a ring in `statusCooling`, and its cooled window's bar in that role. Every
countdown comes from the snapshot's `now`; without one a card shows the moment instead
([D-36](../DECISIONS.md)). Workers in use count the running sessions S-35 will pass in. Each card publishes its
centre under `AccountAnchorKey`, keyed by `AccountAnchor` (`account.claude-code`, `account.codex`, also its
accessibility identifier), for S-34's drops and S-38's hand-off.

```sh
swift run croisquessein-dev capture --view accounts --state Tests/Fixtures/state/accounts-mixed.json \
  --appearance light --out /tmp/captures
```

and the same with `--appearance dark` give the Accounts capture pair: Claude Code reported, Codex cooling.

Remote CI sits beside the accounts on its own card (`RemoteCICard.swift`), from S-69's `RemoteCIState`. It has no hue
of its own, publishes no anchor and takes no drops, so it never reads as an account. Its title carries the reading's
source tag ("reported", "stale" or "no data") and a line with its age from the snapshot's `now` ("Read 2 minutes
ago"); a stale reading leads with the `statusAttention` symbol and gives the failure. Each runner kind sits on
`raised` with jobs queued in the title style, jobs running and the oldest wait. A kind with more jobs queued than the
threshold (5 until S-70 makes it a setting, [D-38](../DECISIONS.md)) shows the `statusWaiting` clock and the word
"Saturated", with a ring in that role. With no data the card shows why and no figures, never a zero.

```sh
swift run croisquessein-dev capture --view accounts --state Tests/Fixtures/state/accounts-remote-ci.json \
  --appearance light --out /tmp/captures
```

and the same with `--appearance dark` give the remote CI capture pair: macOS saturated, Ubuntu idle, the reading stale.
A hand-off **travels** between the cards (`HandoffTravel.swift`): while S-22's hand-off is travelling, the item's
token, its ID in bold `surface` text on its tier's role (the untiered role when the queue gives none), follows S-05's
travel curve above the cards along a quiet dashed track in `textSecondary`. It leaves and arrives at the middle of each
card's bottom edge (`HandoffAnchorKey`, [D-49](../DECISIONS.md)), so at rest it covers no figure; `AccountAnchorKey`
keeps the centre for drops. A capture takes the phase from its frame; the window takes it from the snapshot, the time
from the hand-off's start to `now`. An arrived hand-off draws nothing, and a failed one does not travel: its Sessions
row parks. While the token travels, the item's Sessions row reads "Handing off to Codex" behind an arrow in the
destination's role, and names the new account once it has arrived.
```sh
swift run croisquessein-dev capture --view accounts --state Tests/Fixtures/state/handoff-midway.json \
  --appearance light --out /tmp/captures --frames 0,0.25,0.5,0.75,1
```
and the same with `--appearance dark` give the hand-off's frame strips; `handoff-failed.json` draws no token.

Each card also carries its **rules** (S-57, `AccountRulesSheet.swift`). Every window's bar has the reserve's mark across
it in `textPrimary`, and under the workers a list names the reserve, the maximum length, the maximum turns and the
child-agent limit; an unset limit reads "not set" in `textSecondary`, never a made-up default. A paused account shows a
banner on `raised` with the `statusWaiting` pause symbol, "Paused" and "No new work; running sessions carry on". Pause
or Resume, Set rules and Run canary close the card as calm capsules on `raised`, stacked where a locale's words do not
fit side by side. Inside S-13's 30-minute limit Run canary is dimmed and the line under it reads "Next canary at 14:30,
in 18 minutes". Set rules opens a sheet on `surface` with the reserve, weekly pacing, both capacity guesses, the
maximum length in minutes (lease waits not counted), the maximum turns and the child-agent limit, and a note that
changes apply from the next eligibility decision and never stop a running session. It is the one editor of those
values: the card's Set rules and Accounts → Rules' Edit rules both open it (S-153), with the session limits S-24 keeps in `runaway.settings`
([D-52](../DECISIONS.md)). The buttons call the window's `accountActions`; without them they are dimmed. A state file
names the rules in its `rules` part, and `rules.sheet` draws that account's sheet open over the dimmed cards, since a
capture cannot press a button.
```sh
swift run croisquessein-dev capture --view accounts --state Tests/Fixtures/state/accounts-rules.json \
  --appearance light --out /tmp/captures
```
and the same with `--appearance dark` give the rules capture pair: Claude Code paused, Codex's sheet open at a 70%
reserve, 90 minutes and 200 turns.

A remote client (the Mac in remote mode, under Accounts in its header, and the iPad's Accounts tab) draws the same
card body from the Studio's `RemoteAccountsState`: the paused and cooling banners, each window's figure, source word,
bar and reset, and the workers in use, all from the portable
[`AccountCapacityCard.swift`](../Sources/CroisquesseinRemoteUI/AccountCapacityCard.swift), which the Mac's own card
also composes. Countdowns run from the Studio's `now`. A remote card has no config status, reserve mark, rules or
buttons and cannot take a drop; under the cards it says "Pause, rules and canaries are set on the Studio". An account
with no figure in any window says "No usage figures yet"; the pane says "Offline · Last known accounts" when the link
drops. Below 600 points the iPad stacks the cards and their windows. `--view remote-accounts` and
`remote-accounts-stale` capture the Mac's remote pane from a state file.
## The sessions
The Sessions view ([`Sessions/`](../Sources/CroisquesseinUI/Sessions/), its rows in the portable
[`SessionRow.swift`](../Sources/CroisquesseinRemoteUI/SessionRow.swift)) draws the snapshot's `SessionsState` alone, one
row per session in the engine's order, newest first. Each row wears its account's role down its leading edge and on
its mark, a dot that **breathes** only while the session is running and not waiting for a lease, and keeps still the
moment it stops, parks, finishes or queues for a lease: a still mark is a true statement. Beside the mark: the item in
the title style, the account's name, its status (running in `statusRunning`, stopped in `statusWaiting`, parked in
`statusFailed`, finished in `textSecondary`, each with its symbol and word) and its lease (holding in
`statusRunning` with a lock, waiting in `statusWaiting` with "Waiting for the build lease", or "No lease"). Elapsed
time runs from the start to the snapshot's `now`, or to the end of a session that has ended; tokens use the locale's
grouping; changes give the files changed with `+insertions −deletions`. A figure the session has not recorded says
"Not recorded", never zero. The output tail shows the last three lines (`SessionsViewModel.defaultTailLines`),
monospaced on `raised`, clipped rather than wrapped. Stop cleanly calls S-18's clean stop through the account's
adapter (`SessionEngineActions`) and cannot be pressed without an engine behind the window
([D-35](../DECISIONS.md)); Open worktree reveals the folder in Finder through an injected `WorktreeOpener`.
```sh
swift run croisquessein-dev capture --view sessions --state Tests/Fixtures/state/sessions-live.json \
  --appearance light --out /tmp/captures --frames 0,0.25,0.5,0.75,1
```
and the same with `--appearance dark` give the Sessions capture pair and frame strips: S-36 holding the build lease
and breathing, S-23 waiting for it and still, S-31 parked and S-15 finished.

A remote client (the Mac in remote mode, under Board and Sessions in its header, and the iPad's Sessions tab) draws
the same rows from the Studio's `RemoteSessionsState`: the active sessions only, with the same marks and figures but
no output tail, worktree or controls, so it says "Nothing is running on the Studio" when the list empties and
"Offline · Last known sessions" when the link drops. Below 600 points the iPad stacks each row's states and figures.
`--view remote-sessions` and `remote-sessions-stale` capture the Mac's remote pane from a state file.

## The decision log
The decision log ([`DecisionLog/`](../Sources/CroisquesseinUI/DecisionLog/)) draws the snapshot's `DecisionsState`
alone: every decision S-34's `DecisionLog` recorded, newest first, each reason exactly as logged, never rewritten.
Each entry wears its account's role down its leading edge and on a dot beside the account's name, or `textSecondary`
for a decision that sent the item nowhere ("No account"). The time (`2026-12-11 09:40:00Z`, UTC, the same in every
locale) and the item are in the monospaced detail style; what was decided (Dispatched, Waiting, Tier changed, Parked,
Unparked, and an unattended run's Outcome, Handed off and Stopped) is body semibold; the reason is body in `textPrimary`. Above the entries, three chips filter by run, item
and account, each reading "All" on `surface` until set and its value on `raised` once it is; set filters combine, and
Clear filters turns them all off. The count reads "7 decisions", or "2 of 7 shown" while a filter is set. An empty log
and a filter matching nothing each have their own empty state. Choosing an entry shows its item on the board through
the window's `Navigation` (`Navigation.swift`), the selection model later views share. An entry is never drawn
disabled, so the log reads at full strength in a capture too.
```sh
swift run croisquessein-dev capture --view decisions --state Tests/Fixtures/state/decisions-run.json \
  --appearance light --out /tmp/captures/all
swift run croisquessein-dev capture --view decisions --state Tests/Fixtures/state/decisions-run.json \
  --appearance light --out /tmp/captures/codex --filter account=codex
```
and the same with `--appearance dark` give the decision log's capture pairs, unfiltered and filtered to Codex. A capture
has no menus, so `--filter` takes `run=`, `item=` and `account=` (`claude-code` or `codex`), comma-separated.

## The menu bar

The menu bar item's glyph ([`MenuBar/MenuBarIconState.swift`](../Sources/CroisquesseinUI/MenuBar/MenuBarIconState.swift))
reads at a glance in four states, taken in this order so a problem never hides behind activity: needs attention (a
tool unconfigured, or a session parked), all accounts cooling, running (a session is live), idle. In the bar the
glyph is a one-colour template image, so the state is told by shape: S-07's glyph for idle, and the same glyph with a
badge in the track's open centre for the others, a dot for running, an exclamation mark for needs attention and a
snowflake for all cooling (`MenuBarGlyph*.imageset` in the app's `Assets.xcassets`). Its accessible name says the state
("Croisquessein: Running"). The open menu may use the palette: it leads with the state's word and its `StatusRole`
symbol in that role (idle: `moon.zzz` in `textSecondary`), then any parked session, then each account in its hue with
"paused" or "cooling" beside its name, every window's figure with its source ("Five-hour 62% (reported) · Weekly (no
data)") and its next reset ("Next reset in 2 hours", or the moment without a snapshot `now`), then the running session
count and Pause all, which reads Resume all while every account is paused. Each press is logged
([D-41](../DECISIONS.md)). The menu reads the snapshot's `sessions` (`Snapshot/SessionsState.swift`).

```sh
swift run croisquessein-dev capture --view menubar --state Tests/Fixtures/state/menubar-running.json \
  --appearance light --size 420x340 --out /tmp/captures
```

and the same with `--appearance dark` give the menu's capture pair; `menubar-idle.json`, `menubar-attention.json` and
`menubar-cooling.json` give the other three states. The capture draws the bar's glyph from the same shapes in SwiftUI
(`MenuBarGlyphShape`), since the package cannot read the app's asset catalog.

## Changing a value

Edit `Palette.swift` and this page together, then run
`swift test --filter "PaletteTests|SpecimenTests|TypeScaleTests"` and capture the specimen pair.
A changed colour must still pass every rule above in both appearances; a new view's look is
Greg's to approve.
