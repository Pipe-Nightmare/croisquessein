# Croisquessein — Decisions

Questions settled by a choice rather than a fact. IDs are local and permanent: `D-NN`, never
reused. A ruling records what was chosen and what was rejected, so the next reader can tell
whether their argument was already considered. Rulings are paraphrased, not quoted.

## D-01 · Is Croisquessein part of Signalbox? — RESOLVED

**RESOLVED 2026-12-09 by Greg:** no. Croisquessein is a separate app with its own menu bar item.
Signalbox is a separate project that handles build leasing and test distribution; the two may
talk to each other where that helps, and neither depends on the other.

**Rejected:** a module inside Signalbox Control, sharing its menu bar presence. Control's own
specification forbids it from pushing branches or reordering queues, which Croisquessein's workers do.

## D-02 · Which accounts does version 1 cover? — RESOLVED

**RESOLVED 2026-12-09 by Greg:** Claude Code and Codex. Antigravity, Kiro and Cursor follow in
version 1.1.

**Rejected:** all five from version 1. Only Claude Code and Codex run the maintainer's safety
hooks today; the other three would need their own config and guardrails first.

## D-03 · May work from unhooked accounts land on its own? — RESOLVED

**RESOLVED 2026-12-09 by Greg:** no. Work from Antigravity, Kiro or Cursor stops at `built` and
waits for a Claude or Codex check, or Greg's acceptance.

**Rejected:** landing like any other account, with the gate as the only guard; and excluding
those accounts from writing at all.

## D-04 · Which licence? — RESOLVED

**RESOLVED 2026-12-09 by Greg:** MIT, from the first commit, matching Signalbox.

**Rejected:** Apache 2.0 (patent grant, longer text) and deferring the choice.

## D-05 · One repository or several? — RESOLVED

**RESOLVED 2026-12-09 in the founding session, under Greg's direction to create more than one
repository only if needed:** one repository. Croisquessein is one Mac app with its menu bar item and
background service, on one machine, and nothing else consumes its models.

**Rejected:** Signalbox's split into a core package and separate apps. Signalbox needs it
because two different apps on two Macs share one protocol; Croisquessein has no second consumer, so a
split would add version pinning with nothing to share. Revisit if a second consumer appears.

## D-06 · Does the run service live in the app's own process, or in a separate login process? — RESOLVED

> **RESOLVED 2026-12-09 by Greg: a separate login process: a background agent registered with the system owns the run service, and the app connects to it, so runs survive quitting or a crash of the app.**
>
> **What was rejected and why.** In the app process (recommended at the cut): simpler, one process and no inter-process protocol, but runs would stop whenever the app is quit or crashes.

**What it blocks:** S-10 ([SLICES.md](SLICES.md)), which keeps Croisquessein running when its window closes. Raised
2026-12-09 while cutting v1.0.0; nothing else waits on it.

The roadmap asks for "a background service that keeps runs going when the window closes", and the specification calls
Croisquessein "a native app with a menu bar item"; neither says whether that service is a separate process.

- **In the app process (recommended).** The app stays running when its last window closes, as menu bar apps do, and
  the engine is owned by an object no window holds. One process, no inter-process protocol, the simplest thing that
  meets the acceptance (close the window; the menu bar item and service stay up). Runs stop if the app is quit or
  crashes.
- **A separate login process.** A background agent registered with the system that the app connects to. Runs survive
  quitting or a crash of the app, at the cost of an inter-process protocol, a second target and its own lifecycle
  tests; it is the shape Signalbox Control took.

## D-07 · How is an item's size written, and how is it estimated? — RESOLVED

> **RESOLVED 2026-12-09 by Greg: size class plus learned tokens: the work source may declare small, medium or large; Croisquessein estimates an item as the median tokens of recent completed items of the same tier and class on that account, falling back to the tier alone, then to a configured starting guess, and expresses it as a share of the account's remaining budget.**
>
> **What was rejected and why.** Tokens only: simpler, but blind to a large slice in a usually small tier. Declared percentage: asks every brief to guess a number and ties briefs to one account's capacity.

**What it blocks:** S-49 ([SLICES.md](SLICES.md)), which sends an item only to an account whose remaining budget fits
it. Raised 2026-12-09 while cutting v1.0.0; the specification lists it as an open question ("exact tier and size fields
in the slice format, and how size is estimated").

The specification says each item carries a size estimate refined from past items, and its example logs "estimate 30%
of remaining budget". Two things are open: what the work source may declare for an item (nothing, a size class, or a
number), and how Croisquessein estimates and refines it.

- **Size class plus learned tokens (recommended).** The work source may declare a class (small, medium, large); Croisquessein
  estimates an item as the median tokens of the last completed items of the same tier and class on that account,
  falling back to the tier alone, then to a configured starting guess, and expresses it as a share of the account's
  remaining budget.
- **Tokens only.** No declared size; the estimate is the median tokens of completed items of the same tier. Simpler,
  but blind to a large slice in a usually small tier.
- **Declared percentage.** The work source states an expected share of a window. Precise when right, but it asks every
  brief to guess a number and ties briefs to one account's capacity.

## D-08 · What makes one eligible account "cheaper" than another? — RESOLVED

> **RESOLVED 2026-12-09 by Greg: an order the user sets: each account has a place in a cost order in Settings, cheapest first; among eligible accounts the first in that order wins, ties broken by the larger share of its tightest window remaining.**
>
> **What was rejected and why.** Most remaining budget: self-balancing, but would send tier-1 work to Claude whenever Claude has more room, against the specification's example. Smallest share used: needs D-07's estimate first and behaves like most-remaining in most cases.

**What it blocks:** S-37 ([SLICES.md](SLICES.md)), Croisquessein choosing the account on Dispatch, and through it the
unattended loop (S-42 onward). Raised 2026-12-09 while cutting v1.0.0.

The specification has unattended dispatch "pick the cheapest eligible account", and its example keeps Claude for tier
3 while a tier-1 item goes to Codex, but it does not define cheapest.

- **A ranked order the user sets (recommended).** Each account has a place in a cost order set in Settings (cheapest
  first); among eligible accounts the first in that order wins, ties broken by the larger share of its tightest window
  remaining. Predictable and explainable in one log line; the user encodes which subscription they would rather spend.
- **Most remaining budget.** Pick the eligible account with the largest remaining share of its tightest window.
  Self-balancing, but it would send a tier-1 item to Claude whenever Claude has more room, against the example.
- **Smallest share of remaining budget the item would use.** Needs D-07's estimate first, and behaves like the option
  above in most cases.
## D-09 · Does a slice that awaits Greg's look land before he has looked? — SUPERSEDED
**SUPERSEDED 2026-12-10 by [D-25](#d-25--who-accepts-a-designed-view--resolved):** there is no maintainer's look to wait for.
> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** A *Greg's look* slice lands its code on `master` once its gate passes, with its
> capture pair (or, for S-02, its directions and exports) in the pull request. Its row stays **unstruck**, with its
> `Landed` cell reading `YYYY-MM-DD, look owed`, and its brief stays in SLICES.md. Such a slice counts as landed for
> other slices' `Depends on`, except where LANES.md asks for Greg's approval to be recorded first (S-06 waits for S-02's
> approval). Greg's look strikes the row; anything he asks to change is a new issue or slice.
**Context.** Twenty slices end in *Greg's look* (S-02 to S-07, S-15, S-32, S-33, S-35, S-36, S-38, S-39, S-44, S-45,
S-47, S-51, S-56 to S-58), and SLICES.md strikes them only after he has looked. S-03 creates hub files
(`CroisquesseinSnapshot.swift`, `ViewCatalog.swift`) that S-08, S-13, S-26 and others add to, so holding its code back
stalls lanes that need no look at all.
**Options considered.** (1) Hold each *Greg's look* slice as an open pull request until he looks: nothing unapproved
reaches `master`, but FOUNDATION, AGENTS and LOOP stall on S-03's hub files and most of the cut waits on one person.
(2) Land the code, leave the row unstruck and let dependants build on it (chosen). (3) Land the code but keep
dependants waiting for the strike: unblocks the hub files only, and still stalls every view.
**Reasons.** Option 2 is the smallest reversible step that keeps the build moving: views read named palette roles
(S-04), so a rejected look is mostly a palette or layout change in one place, and git keeps every landing revertible.
It keeps Greg's look as the only thing that strikes a row, so landing and acceptance stay separate.
**Consequences.** `master` may hold views Greg has not yet seen. Any rework his look asks for is new work. Feature
acceptance in ROADMAP.md is untouched. A *Greg's look* row counts as open in the ROADMAP progress counts until struck.
**Affected items.** Every *Greg's look* slice above, and every slice that depends on one.
**Reconsider** when Greg rules on this, or when his look rejects a landed slice in a way that forces dependants to be
rebuilt.

## D-10 · Which direction does Croisquessein's mark take? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep direction A, the pit-lane C: the pink track curled into a C with the blue car in the gap.**
>
> **What was rejected and why.** Direction B (two on the loop) and direction C (never-empty gauge), for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The mark is the **pit-lane C**: a thick pink track curled into a C, open on the
> right where the pit lane leaves it, with one blue car in the gap. S-02 finishes that direction in `docs/brand/`.
> Greg can overrule it at his look: the other two directions are drawn and kept outside the repository.
**Context.** S-02's brief asks to show Greg two or three directions before finishing one. The run is unattended, so
nobody can choose between them before the slice is built, and S-04, S-06 and S-07 take their palette and artwork from
whatever S-02 finishes.
**Options considered.** Each drawn as a rough icon, light and dark, SVG and PNG, in
`~/Documents/croisquessein-looks/S-02/directions/` on the maintainer's Mac (not committed):
(A) *pit-lane C*, `direction-a-pit-lane-c-{light,dark}.{svg,png}` (chosen);
(B) *two on the loop*, a stadium-shaped track with two cars, one turning into a pit lane,
`direction-b-two-on-the-loop-{light,dark}.{svg,png}`;
(C) *never-empty gauge*, a four-colour fuel gauge with its needle near full,
`direction-c-never-empty-gauge-{light,dark}.{svg,png}`.
**Reasons.** A is two filled shapes, so it still reads at 16 points (the track and the car stay apart by two pixels
there) and survives as a one-colour template glyph, both of which the brief requires; Apple's icon guidance asks for
few, large shapes. It carries the brief's idea, bringing each agent in before it runs dry, and gives a C for the name.
B's thin pit lane and small second car vanish below 32 points. C reads as a fuel or speed app rather than a dispatcher,
and its four segments need colour, so its glyph would lose the idea.
**Consequences.** The palette in `docs/brand/README.md` is built around A's pink and blue. Choosing B or C later means
redrawing S-02's masters and, if S-04, S-06 or S-07 have landed, their artwork; the palette roles may survive.
**Affected items.** S-02, and through its artwork S-04, S-06, S-07 and S-39.
**Reconsider** when Greg looks at S-02 and prefers another direction or asks for a new one.

## D-11 · Does the app icon ship as an Icon Composer file or an `AppIcon` asset catalog? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The app icon is an Icon Composer document, `App/Croisquessein/AppIcon.icon`, built
> from S-02's masters as a light-and-dark background fill and one group of two layers (track, car), with Icon
> Composer's default Liquid Glass and translucency off. There is no `AppIcon.appiconset`. The menu bar glyph is an SVG
> template image in `App/Croisquessein/Assets.xcassets`. Building the app now needs Xcode 26 or later.
**Context.** S-07 asks for an icon that shows dark in a dark Dock where macOS can, and is still complete on macOS 14.
The local build uses Xcode 27.2; CI's `macos-latest` is macOS 26 with Xcode 26.6. Apple's
[Icon Composer article](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)
(checked 2026-12-10) says Xcode generates icon images for earlier releases from the file at build time, and that the
file replaces an `AppIcon` asset catalog.
**Options considered.** (1) `AppIcon.icon` only (chosen). (2) `AppIcon.appiconset` only: builds on any Xcode, but a
macOS asset catalog icon has no dark appearance, so the dark master would never be seen. (3) Both, under one name:
Xcode uses the `.icon` and ignores the catalog icon, so the catalog's images would be dead weight that could drift.
**Reasons.** Option 1 is the only one that ships the dark icon. Both toolchains in use build it, and the built bundle
holds flat images at every size macOS 14 asks for (checked by `test/check_brand.py --app`). Translucency off keeps the
palette's pink and blue as drawn; the other glass settings are Apple's defaults.
**Consequences.** Xcode 16 and earlier cannot build the icon; `docs/DEVELOPMENT.md` names Xcode 26 as the minimum. The
macOS 14 and 15 icon is Xcode's generated version of the default appearance, with a little glass highlight baked in.
**Affected items.** S-07; S-39 (adds the glyph's state variants to `Assets.xcassets`); anyone redrawing the icon after
it edits the `.icon` layers and the `docs/brand/` masters together.
**Reconsider** when Greg rejects the generated macOS 14 icon or the glass rendering, or if CI's Xcode stops
building the `.icon` file.

## D-12 · Where do S-11's settings section and adapter notes go before S-09 creates their hub files? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** S-11 lands its own files now and adds nothing to the two hub files S-09 creates.
> `Sources/CroisquesseinUI/Settings/ConfigSettingsSection.swift` is built and compiled but not yet shown; S-09 adds its
> line to `SettingsView.swift` when it creates that file, bound to a stored `ConfigSettings`. S-11's adapter text waits in
> `docs/adapters/config-render.md`; S-09 moves it into `docs/ADAPTERS.md` as the *Render targets* section and deletes
> the file. The section's strings live in their own table, `Resources/ConfigSettings.xcstrings`.
**Context.** S-11's brief adds a line to `SettingsView.swift` and a section to `docs/ADAPTERS.md`, both created by S-09,
which depends on S-08 and had not landed. LANES.md gives both hub files to FOUNDATION and lists S-11 after S-09 in each.
Settings are stored in S-08's `settings` table, which does not exist yet either.
**Options considered.** (1) Wait for S-09 before landing S-11: keeps the brief to the letter, but stalls the AGENTS
lane (S-12 depends on S-11) behind two FOUNDATION slices. (2) Create `SettingsView.swift` and `docs/ADAPTERS.md` in
S-11: takes FOUNDATION's hub files out of order and collides with S-09's own creation of them. (3) Land S-11's own files
and hand the two registrations to S-09 (chosen). For the strings, a shared `Settings.xcstrings` would be one more
file S-09 and S-11 both create; a table per section has one owner.
**Reasons.** Option 3 is the smallest reversible step: the renderer, dev tool and tests need neither hub, the section
compiles and is checked by `LocalisationTests`, and S-09's registration is one line plus a moved paragraph. Hub
ownership in LANES.md stays as written.
**Consequences.** Until S-09 lands, the config source is set only through `croisquessein-dev render`'s flags; the app
shows no Config source section. S-09's brief carries the two extra steps. The dev tool's demonstration passes
`--codex-override CODEX.md`, because the override setting defaults to none and the dev tool does not guess it.
**Affected items.** S-11, S-09; later sections that would share a Settings table (S-18, S-19, S-21, S-25, S-28, S-31,
S-34, S-37, S-52, S-53, S-59) may follow the same table-per-section pattern or S-09's, whichever S-09 sets.
**Reconsider** when S-09 lands (its registrations close this), or if Greg asks for one Settings string table.
**Closed** 2026-12-10 by S-09: `SettingsView.swift` registers the section, bound to a `ConfigSettings` stored
under `config.settings`; the notes are `docs/ADAPTERS.md#render-targets`; Settings keeps one string table per section.

## D-13 · Where does Croisquessein link Codex's skills? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The Codex skills target defaults to `~/.agents/skills/<name>`, not the
> `~/.codex/skills/<name>` that SPEC.md's render-target table named. The rules target stays `~/.codex/AGENTS.md`.
> Both are settings.
**Context.** S-11's brief says to check the default target paths against current Codex docs. Codex's skill loader
(`codex-rs/ext/skills/src/host_roots.rs` in `openai/codex`, read on 2026-12-10) reads user skills from
`~/.agents/skills` and keeps `$CODEX_HOME/skills` only as a "deprecated user skills location, kept for backward
compatibility". Global rules are still `$CODEX_HOME/AGENTS.md`.
**Options considered.** (1) Keep `~/.codex/skills/`: matches SPEC.md, but builds on a path Codex has deprecated and may
drop. (2) Default to `~/.agents/skills/` (chosen). (3) Link into both: doubles every link and may list each skill twice.
**Reasons.** Option 2 follows the current loader, and a user who wants the old folder sets it in one field.
**Consequences.** `~/.agents/skills/` is a cross-tool folder, so it may hold other tools' entries; the renderer leaves
anything it did not link alone and reports a real file in a skill's place. SPEC.md's render-target table
now reads `~/.agents/skills/<name>` for Codex.
**Affected items.** S-11; S-15 (the Config view shows the path); SPEC.md's render-target table.
**Reconsider** when Codex moves its skills folder again, or when Greg prefers the older path.

## D-14 · Where does Claude Code's canary file go, and which imports count? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The canary file defaults to `~/.claude/croisquessein-canary.md`, a setting, and the
> line to add is written in the setting's own form (`@~/.claude/croisquessein-canary.md`). Only a direct import in the
> source's `CLAUDE.md` counts: an `@` at the start of a line or after whitespace, outside code spans, fenced blocks and
> HTML comments.

**Context.** S-12's brief says Claude Code imports a generated canary file but names no path, and asks for the import
syntax to be checked against Claude Code's current memory documentation
([code.claude.com/docs/en/memory](https://code.claude.com/docs/en/memory), "Import additional files", read on
2026-12-10). That page allows relative paths (resolved against the importing file's folder), absolute paths and home
paths (`@~/...`); a space is escaped with a backslash; a quoted path is not imported; code spans and fenced blocks
are skipped; imports nest up to four hops; block-level HTML comments are stripped before the file reaches the model;
and imports in user-scope files such as `~/.claude/CLAUDE.md` load without the approval dialog project files get.

**Options considered.** For the path: (1) `~/.claude/croisquessein-canary.md` (chosen); (2) a file under
`~/Library/Application Support/Croisquessein/`, which never lands in a source repository but needs an escaped space in
the import and sits outside the folder a Claude Code user looks in; (3) a path relative to the source, which puts the
canary in the source by default. For which imports count: (a) direct imports only, read strictly (chosen); (b) follow
nested imports up to four hops, as Claude Code does.

**Reasons.** Option 1 sits beside `~/.claude/CLAUDE.md`, needs no escaping, and its home-path import works wherever
the source lives. Where `~/.claude` is itself the git source (the reference setup), the `git check-ignore` warning
names the file to ignore. Option (a) keeps the check to one file Croisquessein already reads; a missing or doubtful
import fails visible with the exact line, which costs the user one line, while a wrong "imported" would send work to a
tool that never loaded its canary.

**Consequences.** A source that imports the canary file only through a nested file, or inside an HTML comment, is
reported as not importing it. A user whose `~/.claude` is a git repository adds `croisquessein-canary.md` to its
`.gitignore` or moves the file in Settings.

**Affected items.** S-12; S-13 (asks the canary this file carries); S-15 (shows the path); SPEC.md's render-target
table.

**Reconsider** when Claude Code changes its import syntax, or if a real source relies on a nested import.

## D-15 · How does S-31 demonstrate `queue-read` before the scenario runner exists? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** S-31 lands without `Tests/Fixtures/scenarios/queue-read.json`. Its demonstration
> runs as `WorkSourceTests.aCommandExitingNonZeroShowsItsStderrAndKeepsTheLastGoodQueueStaleWithItsAge`, which walks
> the same steps against the fixture commands on a `ManualClock` and checks the snapshot export: the ranked items and
> owed decisions, then the stale queue with its age and standard error after the broken fixture. The scenario file is
> written by the first LOOP slice with a scenario demonstration that lands after S-16.

**Context.** S-31's brief names a scenario run of `queue-read` and the file `Tests/Fixtures/scenarios/queue-read.json`.
The scenario runner (`croisquessein-dev run --scenario`) and its file format are S-16's, which has not landed and is
not one of S-31's dependencies (S-31 depends only on S-09). The runner S-16 describes drives an agent adapter on a
fixture stream; it has no step that reads a work source yet.

**Options considered.** (1) Hold S-31 until S-16 lands: stalls the LOOP lane (S-32 and S-40 wait on S-31) behind an
AGENTS slice it does not depend on. (2) Build a scenario runner, or a dev-tool subcommand, in S-31: takes S-16's
scope and `main.swift` out of order, and fixes a scenario format before its owner does. (3) Write a guessed
`queue-read.json` now: a file in a format nobody reads yet, likely wrong once S-16 defines it. (4) Cover the walk in
`WorkSourceTests.swift` and leave the scenario file to after S-16 (chosen).

**Reasons.** Option 4 is the smallest reversible step. Every behaviour the demonstration would show is checked against
the real fixture commands through `SystemProcessRunner`, with the same `CroisquesseinSnapshot` encoding an export
would use, and nothing is built that S-16 would have to undo.

**Consequences.** Until the scenario file exists, `queue-read` is demonstrated by running
`swift test --filter WorkSourceTests`, not by a scenario export. The same applies to S-40's `order` scenario if S-40
lands before S-16. Whoever writes `queue-read.json` adds the scenario runner's work-source step it needs.

**Affected items.** S-31; S-16 (owns the scenario format); S-40 (the next LOOP slice with a scenario demonstration).
S-40 landed before S-16 too, so its `order` demonstration runs as
`OrderTests.theExportListsTheNextItemAndEverySkipReason` over `Tests/Fixtures/queues/order-*.json`; the next LOOP slice
with a scenario demonstration that lands after S-16 writes `Tests/Fixtures/scenarios/queue-read.json` and `order.json`.

**Reconsider** when S-16 lands: the next LOOP slice with a scenario demonstration writes `queue-read.json` and closes
this.
## D-16 · How does the app start the background agent before S-59 registers it? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** When the app cannot find the agent's job, it resolves the property list bundled at
> `Contents/Library/LaunchAgents/com.pipe-nightmare.croisquessein.agent.plist` against where the app is now (an
> absolute `ProgramArguments` for `Contents/MacOS/CroisquesseinAgent`, `RunAtLoad`, the Mach service), writes it to
> the user's temporary folder and runs `launchctl bootstrap gui/<uid>` on it. The job lasts until logout or
> `launchctl bootout`. The bundled list keeps a `BundleProgram` key so S-59 can hand the same file to `SMAppService`.
**Context.** S-10's brief has the app launch the agent "through the bundled launchd property list" and leaves starting
at login and relaunch after a crash to S-59. An XPC Mach service has to be declared to launchd, so the agent cannot
simply be spawned by the app. The build is ad-hoc signed, locally and on GitHub's `macos-latest`.
**Options considered.** (1) `SMAppService.agent(plistName:).register()`: Apple's API, but registering is S-59's
login-item work, it may wait for the user's approval in System Settings, and it would make S-10's demonstration add a
permanent background item. (2) Spawn the agent as a child of the app: no launchd job, so no Mach service, and its life
tied to the app's process group. (3) `launchctl bootstrap` of a resolved copy (chosen). (4) Copy the list into
`~/Library/LaunchAgents`: that starts it at login too, which is S-59's, and leaves a file behind.
**Reasons.** Option 3 is the smallest reversible step: launchd owns the process, so it outlives the app; nothing is
written to the user's LaunchAgents folder or Login Items; one `launchctl bootout` undoes it; and it needs no signing
identity, so it works with ad-hoc builds.
**Consequences.** After a logout the agent is gone until the app opens again. A crashed agent is not relaunched until
the app next connects (S-59). `-CroisquesseinServiceLabel` and `-CroisquesseinStoreFolder` pass through to the agent,
so a demonstration runs under its own label and store. If S-59 registers the same label through `SMAppService`, it
must boot out a job this route loaded first.
**Affected items.** S-10; S-59 (replaces or wraps this route with registration).
**Reconsider** when S-59 lands, or if macOS starts asking the user to approve `launchctl`-loaded agents.
**Revisited** 2026-12-10 by S-59: the route stays for runs the login-item service does not hold (starting at
login off, a scratch label or store, a failed registration); registering boots its job out first ([D-19](DECISIONS.md)).

## D-17 · How does the order know the current version, and when a row's wait is over? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The queue command names the current slice version in an optional top-level
> `currentVersion` field. A slice of any other version is not eligible; with no `currentVersion`, no slice is. A row is
> not eligible while it lists any id in `waitsOnItems` or `waitsOnDecisions`: the command lists only open waits, and
> Croisquessein does not check them against the rest of the queue or the decisions command.
**Context.** S-40 must answer "new cut owed" once the current version's slices are done, never a slice of the next
version, and skip rows waiting on an item or a decision. S-31's queue contract carries each row's `version` and waits
but says neither which version is current nor whether a listed wait is still open. SPEC.md says Croisquessein never
parses tracker files and reads the queue's flags rather than inferring them.
**Options considered.** For the version: (1) `currentVersion` in the queue output (chosen); (2) a setting in
Croisquessein, which the user must keep in step with the tracker by hand; (3) the lowest version among the queue's
slices, which turns into the next version the moment the current one empties, exactly what the order forbids. For
waits: (a) every listed id holds the row (chosen); (b) only ids still present in the queue or the owed-decision list
hold it, which would release a row whose dependency is open but not printed (built, parked, in another repository).
**Reasons.** (1) keeps the tracker the one source of truth and is backwards compatible: format 1 ignores unknown
fields, so older commands still parse and simply place no slice. (a) fails safe: a wrongly held row costs one skipped
item and shows its reason; a wrongly released one sends a worker after unlanded work.
**Consequences.** A command that omits `currentVersion` gets no slices dispatched and no cut reported; the skip reason
says why. A command must drop a wait once it is met, or the row never becomes eligible. `docs/ADAPTERS.md#work-source`
documents both.
**Affected items.** S-40; S-31's queue contract; the reference setup's queue command (adds `currentVersion`); S-42
and S-44 (the plan and the version-emptied digest read `QueueState.order`).
**Reconsider** when the reference command cannot print open waits only, or Greg wants the current version set in the
app.

## D-18 · How does a change reach `master`? — RESOLVED

**RESOLVED 2026-12-10 by Greg:** by pull request, merged by the agent that raised it when GitHub
allows. `master` is protected by a repository ruleset: changes arrive only through a pull request,
the CI `test` check must pass, and force pushes and deletion are refused. No approving review is
required, so an agent merges its own pull request with `gh pr merge <n> --squash --auto` and never
bypasses the ruleset. One pull request carries one slice or issue, titled with its ID.

**Rejected:** pushing a rebased branch straight to `master`, the route every slice took until
2026-12-10. It left no pull request to record what landed, its checks or its captures, and it let
an unchecked commit reach `master`.


## D-19 · How does S-59 show starting at login and its Settings states without Greg at the Mac? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** S-59 lands with its relaunch-after-`kill -9` demonstration run under a scratch
> service label, and with its two other demonstrations left to Greg's run of F-01: logging out and in to find the agent
> before the app opens, and captures of Settings → Background service in each state. The row is struck; F-01's
> acceptance already asks for the same login check. A run under another label or store folder never touches Login
> Items, and S-10's `launchctl` route ([D-16](DECISIONS.md)) stays for every run that is not registered.
**Context.** S-59's demonstration logs the user out and back in, and captures the Settings section enabled, not
registered and waiting for approval, light and dark. The run is unattended on the maintainer's Mac. `SMAppService`
registration adds a lasting item to his Login Items, and only macOS can put the agent into the approval or enabled
state. The capture tool draws with `ImageRenderer`, which leaves AppKit-backed views such as a `Form`'s toggle blank.
**Options considered.** (1) Register the real login item and log the session out: changes the maintainer's system and
ends every other session on the machine. (2) Hold S-59 open until Greg runs it: the code and its tests are finished,
and F-01's acceptance already waits on that same run. (3) Add a capture body for the Settings section and a status
fixture to the capture tool: takes INTERFACE's `Capture/**` and the snapshot format for one slice's pictures, and
still could not show what macOS draws. (4) Land with the parts that can run here and leave the rest to Greg's run
(chosen).
**Reasons.** Option 4 is the smallest reversible step. Relaunch after a crash comes from the list's `KeepAlive`,
which both routes use, so a scratch label shows it without touching Login Items. Each Settings state's words, symbol
and button are checked by `LoginRegistrationTests` against `FakeLoginRegistrar`.
**Consequences.** Starting at login has not been seen on a real login until Greg's F-01 run; if `SMAppService` refuses
the ad-hoc signed build, that run shows the reason in Settings, and the agent still runs through the `launchctl` route
while the app is open. No Settings captures are committed.
**Affected items.** S-59; F-01's acceptance; D-16 (its route stays as the fallback).
**Reconsider** when Greg's F-01 run shows the agent missing after a login, or when a Settings capture body exists.

## D-20 · Where do the board's running, built and parked statuses come from before their slices land? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The board reads only `QueueState`, which gives eligible, waiting on an item and
> waiting on a decision. Running, built and parked are Croisquessein's own state: `BoardViewModel` takes them as an
> optional `progress` map that wins over the queue's waits, and nothing passes one until Sessions (S-35), outcomes
> (S-41) and parking (S-23, S-37) do. All six statuses have their role, symbol and word now, checked by
> `BoardViewModelTests`; the board's capture pair shows the three the queue can give.
**Context.** S-32's brief lists six statuses (eligible, waiting on an item, waiting on a decision, running, built,
parked) and says "Read only `QueueState` (S-31)". S-31's queue contract has no field for whether Croisquessein is
running an item, has built it or has parked it, and the slices that know those things have not landed.
**Options considered.** (1) Add a status field to the queue contract: the work source does not know what Croisquessein
is doing, and the contract is S-31's. (2) Add a board progress section to `CroisquesseinSnapshot` now, so a fixture can
show all six: a state shape S-35 and S-41 would have to replace with their own. (3) Hold S-32 until S-35 and S-41
land: stalls the INTERFACE lane and S-34, S-47 and S-58 behind slices that do not block the board's design. (4) Define
all six statuses and take Croisquessein's progress as an input that later slices supply (chosen).
**Reasons.** Option 4 is the smallest reversible step: the queue stays the only state read, every status's look is
fixed and tested, and the slices that own sessions, outcomes and parking wire their state in without changing the
board.
**Consequences.** Until S-35 or S-41 lands, the running app's board never shows running, built or parked, and Greg's
look at the capture pair sees those three only in `BoardViewModelTests`, not in a picture. The snapshot gains an
optional `now`, so the stale age (and S-33's countdowns) come from the state, never the clock.
**Affected items.** S-32; S-35, S-41, S-23 and S-37 (pass their state to `BoardViewModel(progress:)`); S-47 (the
landed state).
**Reconsider** when S-35 or S-41 lands, or if Greg wants all six statuses in the board's capture pair before then.

## D-21 · How does S-19 get a test repository and a store table before the slices it names? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** S-19 creates `TempRepo` itself, and adds its `worktrees` table and its Settings
> value through the smallest additions to FOUNDATION's store, service and menu bar model: `Store.open()` becomes
> internal so a slice's own `Store` extension can query its tables, and the service carries one more setting.
**Context.** S-19's brief says to use `TempRepo` "from S-14", but S-14 waits on S-13 and has not landed. Its Owns
names a migration and a Settings section but not the store and service files a new table and setting must pass
through: the store's connection was private, and since S-10 every setting travels from Settings to the run service.
**Options considered.** (1) Create `TempRepo` in S-19, in the AGENTS-held `Sources/CroisquesseinTestSupport/TempRepo.swift`,
and make the minimal FOUNDATION additions (chosen); (2) wait for S-14, holding S-19, S-20 and everything behind them;
(3) keep worktree records in the `settings` table as JSON, avoiding the store change but not the migration the brief
names, and losing per-row queries.
**Reasons.** (1) keeps the lane moving with no scope added: S-14 reuses `TempRepo` rather than writing it. FOUNDATION
has no slice in flight or left in v1.0.0, so the additions collide with nothing, and each follows an existing pattern
(`setWorkSourceSettings`, `setLoginSettings`).
**Consequences.** S-14's `TempRepo` work is done; it adds what its watcher tests need. Later slices that store rows
query through `Store.open()` from their own extension instead of adding methods to `Store.swift`.
**Affected items.** S-19; S-14 (reuses `TempRepo`); S-20, S-21, S-23 (store their rows the same way).
**Reconsider** if FOUNDATION wants store queries kept inside `Store.swift`.

## D-22 · How does S-13 ask the canary, judge its answer and reach the menu? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Each CLI is asked `What is the Croisquessein canary? Reply with the value only.`
> in a new empty folder (Codex with `--skip-git-repo-check`), and passes only when its session completes with a final
> reply that, trimmed of whitespace and one pair of backticks, is the value last rendered for it. A failed canary keeps
> the tool unconfigured, across renders, until one passes. The canary state reaches the menu through one more field on
> FOUNDATION's service state and menu model, and `AgentAdapter` gains `canary(in:)`.
**Context.** S-13's brief says to ask each CLI headless and compare the final reply, trimmed, but names no question,
folder or answer form, and its Owns lists `MenuBarContent.swift` but not the service and model files the menu's state
has passed through since S-10. The rules line asks for the value in backticks, which a model may repeat. Codex
refuses to run outside a git repository unless told otherwise (Non-interactive mode, read 2026-12-10).
**Options considered.** For the folder: (1) a new empty folder (chosen); (2) an item's worktree, whose project rules
could answer instead of the generated ones; (3) a scratch git repository, which Codex accepts without the flag but
costs a `git init` per canary. For the answer: (a) trimmed, with one pair of backticks dropped (chosen); (b) exact
after trimming, failing a model that quotes the value as the rules line writes it. For a failure followed by a render:
(i) unconfigured until a pass (chosen); (ii) due again, which would clear the menu's warning without any passing
canary. For the menu: (x) one optional field on `ServiceState` and `MenuBarModel`, and one argument at the app's call
site (chosen); (y) a separate request for canary state, a larger change to FOUNDATION's protocol.
**Reasons.** An empty folder loads only user-level rules, which is where Croisquessein's generated files sit. Dropping
backticks accepts only the value itself, so a wrong or missing value still fails. (i) is "Fail visible": the warning
stays until a canary passes, as SPEC.md says. FOUNDATION has no slice in flight or left in v1.0.0, so (x) collides
with nothing and follows S-19's pattern ([D-21](DECISIONS.md)).
**Consequences.** A limit reached during a canary fails it with that reason, and the account's cooldown is S-27's. No
canary has its own time limit until S-18's clean stop. Nothing in the app runs a canary until S-14's pipeline and the
loop call `CanaryChecker`; the menu shows stored failures only.
**Affected items.** S-13; S-14 (calls `rotate`), S-15 (reads `ConfigState`), S-28 (reads `eligibility(for:)`), S-33
and S-51 (show the status).
**Reconsider** if a real CLI answers the canary in another form, or when S-18's clean stop can bound a canary's time.

## D-23 · How does Claude Code's status JSON reach Croisquessein, and where are the usage paths set? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Claude Code's `rate_limits` reach Croisquessein through a status line command the
> user adds to `~/.claude/settings.json`, which saves its standard input to `~/.claude/croisquessein-status.json`;
> the ledger reads that file. Croisquessein never edits `settings.json`. Both usage paths (that file and Codex's
> sessions folder) are stored settings under `usage.settings`, with no Settings section yet, and S-26 adds a
> `readUsage` scenario step so its demonstration runs through the scenario runner.
**Context.** S-26's brief leaves open how the status JSON reaches Croisquessein from a headless session: check the
status line documentation and the installed CLI, and read whatever file that route produces through a path setting.
Claude Code's documentation gives `rate_limits` only to a status line command, on standard input, and does not say
whether print mode runs one. The run is unattended, and the brief forbids calling a real CLI, so the installed CLI
could not be tried. The brief's Owns names no Settings section and no scenario runner change, but asks for path
settings and a scenario run.
**Options considered.** (1) A status line command that saves the JSON, read from a path setting (chosen). (2) Have the
Claude Code render target write the `statusLine` entry into `settings.json`: takes AGENTS' `Config/**` and rewrites a
file the user owns, which S-12 deliberately never does. (3) Parse `rate_limits` from Claude Code's `stream-json`
output: it is not documented there. (4) Run `claude` interactively to trigger the status line: a real CLI, and a
session that costs tokens. For the paths, (a) stored settings with no section (chosen), or (b) a new Settings section,
which takes FOUNDATION's service messages and `SettingsView.swift` beyond the brief.
**Reasons.** Option 1 uses the one documented route and writes nothing of the user's. A missing file reads "no status
file yet" rather than failing, so an account without the status line shows "no data", not an error. Stored settings
follow `workSource.settings` and `worktrees.settings`; a section can be added later without changing the store.
**Consequences.** Until the user adds the status line command, Claude Code's windows read "no data". If print mode
never runs the status line, the file is refreshed only by interactive sessions on the account; F-09's acceptance on a
real machine shows which, and S-27's limit errors still cool the account either way. The scenario runner, held by
AGENTS, gains a `usage` path pair, a `readUsage` step and a `usage` export field. The placeholder `UsageSnapshot` in
`Adapters/AgentAdapter.swift` moves to `Ledger/UsageSnapshot.swift`.
**Affected items.** S-26; S-27 (probes through `readUsage()`); S-33 (shows `no data`); F-09's acceptance.
**Reconsider** when the installed CLI shows print mode runs the status line or not, when Claude Code documents
`rate_limits` anywhere else, or when a Settings section for the usage paths is wanted.

## D-24 · How does S-18 ask each CLI to stop, how long does it wait, and where is the verification stop set? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The clean stop sends `SIGINT` to the session's process group as the request to end
> its turn, waits a 10-second grace period, runs the verification-stop command once, then sends `SIGKILL` to the group
> if it is still running. The grace period and the command template (`{worktree}` standing for the quoted worktree
> path) are one Settings → Runs value, carried through FOUNDATION's service and menu model.
**Context.** S-18's brief asks for the way each CLI ends a headless turn to be checked, and for a short grace period
since SPEC.md gives no default. Claude Code's headless documentation says to send `SIGINT` to end the turn in
progress before stopping the process (Run Claude Code programmatically, "Stop a run with SIGTERM", read 2026-12-10).
Codex's non-interactive documentation names no way to end a `codex exec` turn, and both CLIs run with standard input
from `/dev/null`, so no in-band request is possible. The brief's Owns names a Settings section but not the service
and model files every setting has passed through since S-10, nor the fake CLIs that need a way to keep running.
**Options considered.** For the request: (1) `SIGINT` for both (chosen); (2) `SIGTERM`, which Claude Code documents
as leaving the turn unfinished with no result. For the default: (a) 10 seconds (chosen); (b) 30 seconds, holding a
build lease three times as long behind a stuck session. For the order: (i) interrupt, grace, verification stop, kill,
as the brief and its Demonstrate list them, running the verification stop even when the CLI exited in time (chosen);
(ii) verification stop only after a kill, which would leave a lease held by a CLI that exited but whose verification
outlived it. For the fakes: (x) a `#hang` directive in both fake CLIs (chosen); (y) a separate hanging script, which
would not exercise the adapters' real command lines.
**Reasons.** (1) is what Claude Code documents and what Ctrl-C sends to Codex. Ten seconds is long enough for a CLI to
write its last event and short enough that a stuck session gives its lease back quickly. (i) releases the lease and
simulator once, whatever the CLI did. FOUNDATION has no slice in flight or left in v1.0.0, so its additions collide
with nothing and follow S-19's pattern ([D-21](DECISIONS.md)).
**Consequences.** A CLI that leaves processes in its group after its own process has ended is not killed, since
the runner never signals a group after its leader is reaped; the wait after the kill is bounded by one more grace
period, and the stop then reports `output still open` instead of waiting forever. `stop()` no longer throws and returns a `StopReport`;
S-20 snapshots the worktree on the same exit, and S-23 and S-24 call `stop()` when a rule fires.
**Affected items.** S-18; S-20, S-22, S-23, S-24 (call or follow the stop); SPEC.md's open question on defaults.
**Reconsider** if Codex documents a way to end a headless turn, or if a real session needs longer than 10 seconds to
end its turn.

## D-25 · Who accepts a designed view? — RESOLVED
**RESOLVED 2026-12-10 by Greg:** its checks, not the maintainer. A designed view, the mark, the icon
or the README is done when its slice's checks pass, with its light and dark capture pair (or
screenshots) in the pull request that lands it. Greg does not review each change; anything he
later wants changed is a new issue or slice. Feature acceptance in ROADMAP.md stays a real use on
a real Mac, recorded apart from slices landing (later superseded by
[D-34](#d-34--does-a-roadmap-feature-wait-for-gregs-real-mac-acceptance-before-closing--resolved)).
**Rejected:** the maintainer's own look as each slice's acceptance, which [SPEC.md](SPEC.md#ui)
asked for until this ruling and [D-09](#d-09--does-a-slice-that-awaits-gregs-look-land-before-he-has-looked--superseded)
worked around by landing code with its row left open. Twenty slices waited on one person.
**Affected items.** S-02, S-03, S-04, S-05, S-07 and S-32, struck on 2026-12-10; S-06, which waited
for S-02's approval; every slice that ended in *Greg's look*; F-02, F-03, F-04 and F-10's
acceptance evidence.
## D-26 · Where does S-20 keep its snapshots, when is a worktree abandoned, and how does the scenario stand in for the CLI? — UNATTENDED AGENT DECISION — RESOLVED

> **RESOLVED 2026-12-10 by Greg: Keep the agent's choice as recorded in this entry.**
>
> **What was rejected and why.** The other options listed in this entry, for the reasons the entry gives.

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Snapshots go to `refs/croisquessein/snapshots/<item>`, not
> `refs/croisquessein/<item>`. A worktree is abandoned once it has had no session for 7 days (Settings → Worktrees,
> 1 to 90 days), counted from the last session's end or, with none, from the worktree's creation. An item's first
> snapshot has its worktree's `HEAD` as parent. The `snapshot-edits` scenario's `exit` step stands for the CLI exiting;
> the real exit hook is `Snapshotter.snapshotting(_:worktree:every:)`, tested with the fake `claude`.
**Context.** SPEC names the ref `refs/croisquessein/<item>`, and S-19 named each item's branch `croisquessein/<item>`.
git reads a short name `x` as `refs/x` before `refs/heads/x`, so with both refs `git push origin croisquessein/S-20`
fails with "src refspec matches more than one", and `git checkout croisquessein/S-20` warns the same way. SPEC gives
no default abandon time and lists snapshot defaults as an open question. S-20's Owns gives the scenario runner only
"an edit step", but its Demonstrate needs the CLI's exit; a `run` step in the item's worktree would rewrite the
section S-18 (#15) and S-27 (#12) are both changing.
**Options considered.** For the ref: (1) `refs/croisquessein/snapshots/<item>` (chosen); (2) keep SPEC's name and
rename the branches, which changes S-19's landed contract and every existing branch; (3) keep both and make every
command spell the branch in full, which leaves the user's own short-name commands broken. For the abandon time: 7
days (chosen), 3 days, or 30. For the exit: an `exit` step that calls the same snapshot as the hook (chosen), or the
`run` step working in the item's worktree.
**Reasons.** Option 1 is still a hidden ref under `refs/croisquessein/`, still never pushed by a branch push, and
leaves every branch name as S-19 made it. Seven days outlasts a weekend and a week's reset on either account, so a
worktree waiting on a reset is not taken from under it; the final snapshot keeps its work either way. The `exit` step
keeps the scenario change to new steps, so the other lanes' open changes to `run` merge cleanly.
**Consequences.** S-21 and S-22 read and restore `Snapshotter.ref(for:)`. The snapshot interval defaults to SPEC's 3
minutes. Snapshot commits carry Croisquessein's own name and the clock's time, so they never need the user's git
identity or signing setup.
**Affected items.** S-20; S-21 (the snapshot tree it diffs); S-22 (checks the snapshot ref out); S-23 (no-progress reads
the snapshot tree).
**Reconsider** when Greg names the ref, the abandon time or the snapshot interval, or when phase 3 tunes the defaults.


## D-27 · How does S-14 store render state, run its scenario and reach the running app? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Each tool's latest render is a row in a new `config_renders` table
> (`M005ConfigRenders`), and a target the render could not write makes its tool unconfigured until a render writes it
> and a canary passes. The `config-edit` scenario runs through `croisquessein-dev render --scenario`, with its own
> runner in `Config/`, not through `run --scenario`. The background agent watches the configured source with FSEvents,
> and the menu lists each tool whose canary is due.

**Context.** S-14's Owns names no migration, yet "one target failing ... marks only the failing tool unconfigured"
must reach the eligibility S-28 reads and survive a relaunch, and S-13's `canaries` table has no place for a render
failure. Its Demonstrate asks for "a scenario run of `config-edit`", but `ScenarioRunner.swift` is AGENTS' file:
S-20 changed it while S-14 was built, and S-18 and S-27, in flight, rewrite much of it. "About a minute later the menu shows canaries due" needs the pipeline running in
the agent and a menu line for due tools, and neither existed.

**Options considered.** For render state: (1) a migration and one row per tool (chosen); (2) a failed canary result
standing in for the render failure, which would show a canary that never ran and block the next one for 30 minutes;
(3) state held only in memory, lost on relaunch. For the scenario: (a) a config scenario format and runner in
`Config/`, run by CONFIG's own `render` command (chosen); (b) an `edit` step in `ScenarioRunner.swift`, taking a file
whose lane has a slice in flight that changes it. For the app: (x) `RunService` takes optional file events and the
agent passes FSEvents; the menu gains a due line (chosen); (y) leave the pipeline unwired until a later slice.

**Reasons.** (1) follows every other slice that stores something and keeps the canary record truthful. (b) was what
the lane rules forbade while S-20 was in flight, and would collide with S-18 and S-27; (a) needs no other lane's file and keeps the same export shape as other
scenarios. FOUNDATION has no slice in flight or left in v1.0.0, so (x) collides with nothing, and tests opt in to file
events, so none watches the real file system.

**Consequences.** A config scenario has only `edit` and `advance` steps, and `run --scenario` does not read one. The
first render happens on the first edit after the agent starts or the source setting changes, not at launch, so a
launch costs no canary. A folder that cannot be watched renders nothing and shows no error until S-15's view.

**Affected items.** S-14; S-15 (reads `ConfigState.render` and each tool's `target`, calls `ConfigPipeline.render()`
for Re-render); S-21 (reads the render's commit); S-28 (eligibility now includes render failures).

**Reconsider** when AGENTS has no slice touching `ScenarioRunner.swift` in flight and one scenario format is wanted,
or if a launch should render once.

## D-29 · What does S-69's remote CI command print, what reads "no data", and how do its settings and scenario reach the app? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The command prints `{"format": 1, "runnerKinds": [{"name", "running", "queued",
> "oldestQueuedAt"}]}`, with `oldestQueuedAt` required only while jobs are queued. Croisquessein works out each kind's
> oldest wait at the moment of the read and tags the reading `reported`. A kind reads "no data" with no command, before
> the first good read and when the command does not list it. Settings → Remote CI travels through the run service
> and the menu bar model as Settings → Worktrees does, and scenarios gain a `readRemoteCI` step. Nothing in the app
> starts the read loop yet.
**Context.** S-69's brief gives the contract's fields but not their names, says a missing command reads "no data",
and leaves open what an unlisted kind reads. Its Owns names a Settings section and a scenario but not the FOUNDATION
service, protocol and model files every setting passes through since S-10, nor AGENTS' `ScenarioRunner.swift`.
**Options considered.** For an unlisted kind: (1) "no data" (chosen); (2) zero jobs, taking the list as complete.
For the wait: (1) worked out at the read, so a stale reading keeps the wait it had (chosen); (2) worked out at every
view from the snapshot's "now", which grows a wait nobody has seen. For the settings: (1) the smallest additions to
FOUNDATION's files, following D-21 (chosen); (2) a store-only setting with no Settings section, which drops the
brief's section. For the loop: (1) `RemoteCI.run()` exists and is tested, started by its first consumer (chosen);
(2) start it in the run service now, which adds a part of the service's state no view reads yet.
**Reasons.** S-26's rule is that a missing figure is never zero, and S-70 dispatches on "no data", so reading an
unlisted kind as idle is the one way the hold could be wrong. A wait measured at the read is a figure the command
gave; its age says how old. FOUNDATION has no slice left in v1.0.0, and S-18 (now landed) added its setting the same
way. AGENTS has no slice in flight touching `ScenarioRunner.swift`, and the step is new, beside S-18's.
**Consequences.** A command must list every kind it watches, with zeros when idle. S-70 starts the loop and reads
`RemoteCIState.runnerKind(_:at:)` for a repository's kind; S-71 reads `runnerKinds(at:)` with the snapshot's "now".
A stale reading is marked on each kind, so neither needs `CommandRead` itself.
**Affected items.** S-69; S-70 (starts the loop, adds the threshold to the same Settings section); S-71 (the card).
**Reconsider** if Greg wants an unlisted kind read as idle, or the reference setup's command cannot list kinds it
has not seen used.
## D-30 · Which variables and paths does S-25 allow each CLI, and where are they set? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Each adapter launches through an `EnvironmentPolicy`: by default `HOME`, `LANG`,
> `LC_ALL`, `LC_CTYPE`, `LOGNAME`, `PATH`, `SHELL`, `TMPDIR` and `USER`, plus `CLAUDE_CONFIG_DIR` for Claude Code and
> `CODEX_HOME` for Codex, and no path. Settings → Environment adds names and paths per CLI, carried through
> FOUNDATION's service and menu model as Settings → Runs is ([D-24](DECISIONS.md)). Seven provider token names are
> never passed, even when added. Each path is opened as `--add-dir <path>` for both CLIs.
**Context.** SPEC.md lists what a session needs besides its worktree (shared scripts, run and evidence folders, lease
state, simulator tools, git credentials) but names no variable and no path, and those paths are the user's own. It
says Croisquessein never reads, copies or stores provider tokens. Claude Code's `--add-dir` grants file access to
more directories and takes every value up to the next option (CLI reference, read 2026-12-10); Codex's `--add-dir`
adds a workspace root beside the working directory (Non-interactive mode, read 2026-12-10). Claude Code reads
`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_AWS_API_KEY`, `CLAUDE_CODE_OAUTH_TOKEN` and
`CLAUDE_CODE_OAUTH_REFRESH_TOKEN` from the environment (Environment variables, read 2026-12-10); Codex reads
`OPENAI_API_KEY` and `CODEX_API_KEY`. S-25's Owns names a Settings section but not the service and model files every
setting passes through, the scenario runner, or a stream for its `env-print` scenario.
**Options considered.** For the defaults: (1) only what a shell, `git` and the CLI need to run as the user, plus the
CLI's config-folder variable (chosen); (2) also `SSH_AUTH_SOCK`, so a session can push over SSH unasked, which hands
every session the user's SSH agent. For tokens: (a) refuse the documented provider token names even when the user
adds them (chosen); (b) pass whatever the user adds. For the settings: (x) one names field and one paths field per
CLI, stored as typed (chosen); (y) one shared list for both CLIs, which SPEC's "listed per adapter" rules out. For the
fakes: (i) a `#env-names` directive that prints every name without values (chosen); (ii) naming candidate variables
with `#env`, which cannot show that nothing else is present.
**Reasons.** (1) keeps the defaults free of every credential, so a session that needs SSH or a `gh` token gets it
only by the user's choice in Settings. (a) is what "never reads, copies or stores provider tokens" asks: passing a
token through is copying it; each CLI signs in through its own config folder instead. (x) lets each field edit
freely, and a name or path that cannot be valid is ignored rather than rejected while typing. FOUNDATION has no slice
in flight, so its additions collide with nothing, as for S-18 and S-19.
**Consequences.** A session that pushes over SSH needs `SSH_AUTH_SOCK` added in Settings; one using a token-based
`gh` needs `GH_TOKEN`. Claude Code checks that each `--add-dir` path is a directory, so a listed path that does not
exist fails the launch rather than being skipped. The scenario runner allows the fixture variable
`CROISQUESSEIN_FIXTURE` on top of a scenario's policy, and its `inherited` field stands for the app's own environment.
**Affected items.** S-25; S-34 and S-37 (launch sessions with the stored policy); S-22 (relaunches through it).
**Reconsider** if either CLI documents another credential variable or a different directory option, or when Greg
names the paths a session needs by default.

## D-31 · Which check probes a cooled account, and which window does a limit error fill? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The probe after a cooldown's reset is the adapter's `readUsage()`, never a
> headless call. Only a figure seen at or after the reset that is still full keeps the account cooling; anything else
> returns it to work. A limit error fills the window its message names, else the reported window whose reset is
> within 30 minutes of the stated one, else the fullest reported window, else the five-hour window. Cooldowns are
> stored under `usage.cooldowns` in the `settings` table, and a `run` step in a scenario with `usage` paths records
> its limit error in the scenario's ledger.
**Context.** S-27's brief asks for "the adapter's `readUsage()`, or the cheapest headless call the CLI allows: check
which", and marks "the window" full without saying which window a limit error belongs to. Claude Code names its
window only in two of its four messages, Codex names none, and S-16 and S-17 parse a stated reset but no window.
Claude Code's status file and Codex's session logs change only when a session runs, so a probe at the reset may read
a figure from before it. The brief names a `limit-cooldown` scenario but not the scenario runner, which AGENTS holds,
and S-18 (SAFETY) and S-20 (AGENTS), in flight beside it, change it too.
**Options considered.** For the probe: (1) `readUsage()` (chosen); (2) a one-turn headless prompt, which costs tokens
on every probe and, on Claude Code, needs a session to refresh the status file anyway. For a stale figure: (a) keep
cooling until a fresh figure arrives, which could hold an account forever when no session runs; (b) let the reset
decide and rely on a new limit error (chosen). For the window: (i) always the five-hour window, wrong for a weekly
limit and for weekly-only plans; (ii) the chain above (chosen). For the scenario: (A) a small `run`-step hook in the
runner, kept to a few lines so it merges in beside S-18's and S-20's changes (chosen); (B) no scenario, losing the
brief's demonstration.
**Reasons.** (1) and (b) never spend tokens or block an account on missing data, and the provider's reset is the best
evidence there is; a still-limited account is caught by its next session's limit error, which cools it again at once.
(ii) uses every clue a message or report gives before guessing. Storing cooldowns follows S-26's stored settings.
**Consequences.** An account can take one item after its reset that hits the limit again; that session's limit error
cools it again, so the cost is one short failed session. A message naming no window, with no reported figures, cools
the five-hour window even if the weekly one ran out; its stated reset is still honoured, so the account waits the
right time.
**Affected items.** S-27; S-28 (adds reserve and pacing to `UsageEligibility`); S-33 (shows the cooling window);
S-42 (calls `recordLimit` and `eligibility(for:)`).
**Reconsider** when a CLI reports which window a limit error belongs to, or if real use shows accounts sent work
straight back into their limit.

## D-32 · Where is the reserve's line, which figures do reserve and pacing judge, and where are the rules set? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** A window refuses new work when its figure is strictly above the reserve, so 85%
> exactly still takes work. Reserve and pacing judge only a figure whose reset is still ahead; a cooled window is
> judged by its cooldown alone, and a window with no figure, or a weekly one with no reset, refuses nothing. The week
> starts seven days before the weekly window's reset. Canary due refuses like unconfigured, and a store that cannot
> say whether the account is paused or configured refuses it. Each account has its own rule (reserve 85%, pacing on),
> stored under `usage.rules` and set in Settings → Account rules, which reaches the run service as every setting
> does. A scenario with `usage` and `rules` exports each account's eligibility after every step.
**Context.** S-28's brief says "no new work above a set usage" and tests 84% and 86% but not 85%. It does not say
what a figure from before its window's reset counts for, though Claude Code's status file and Codex's logs change
only when a session runs, nor what a cooled window's 100% adds to the reserve. It reads pacing as linear but does not
say where the week starts. Its Owns names a Settings section and a scenario but not the FOUNDATION service, protocol
and model files every setting passes through, nor AGENTS' `ScenarioRunner.swift`. S-57 sets the same rules per
account from the card, Codex's reserve at 70% among them.
**Options considered.** For the line: (1) refuse above the reserve (chosen); (2) refuse at it. For an old figure:
(a) ignore it once its reset has passed (chosen); (b) count it until a new read replaces it, which holds an account
at its reserve for as long as no session runs. For a cooled window: (i) its cooldown alone (chosen); (ii) cooling and
reserve both. For the rules: (A) one rule per account (chosen), as S-57 needs; (B) one rule for both accounts. For the
settings path: (1) the smallest additions to FOUNDATION's files, following D-21 and D-29 (chosen); (2) a store-only
setting with no section, which drops the brief's section. For the scenario: (1) `rules` and `paused` fields and an
`eligibilityLog` in the runner, with no AGENTS slice touching it in flight (chosen); (2) no scenario.
**Reasons.** (1) follows SPEC's "above". (a) uses the provider's reset as the evidence it is, as D-31 does for a
cooldown, and keeps the reserve from deadlocking an idle account. (i) keeps one cause one reason. A refused account
waits, so refusing on a canary not yet passed or an unreadable store costs only time, while guessing could send work
to an account that cannot do it.
**Consequences.** Linear pacing refuses any weekly use above zero in the first moments of a week; SPEC defers tuning
to after phase 3, and the setting turns it off. An account whose figure is past its reset takes work on no figure at
all until its next read. S-37 and S-42 read `Ledger.accountEligibility(for:)`; S-57 edits `AccountRules`.
**Affected items.** S-28; S-30 (holds items for the earliest reset); S-37 and S-42 (read the answer); S-57 (the same
rules from the card).
**Reconsider** when phase 3 tunes pacing, if Greg wants the reserve to refuse at the line, or if real use shows an
account taking work on a figure older than its reset.

## D-33 · When is a held item released, and what is an account's next reset? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-10, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** A ready item no account can take is held until the earliest moment one of the
> accounts that could take it has every refusal cleared: a cooldown at its end, a window over its reserve at that
> window's reset, and pacing when the share of the week gone reaches the share used. A pause, an unconfigured or due
> canary, an unreadable store, or a blocking window with no reset ahead is cleared by no reset; with every account
> like that the item reads "no known reset". An account's next reset is the earliest reset still ahead among its
> windows, the cooled window's included, whether or not that window blocks anything. The scenario's eligibility log
> gains each account's next reset and the item's wait.
**Context.** S-30's brief says a suitable reset is one after which S-28's eligibility would let the account take the
item, and that a reset of a window that is not blocking does not count. It does not say when pacing clears, though
the weekly reset can be days after the pace has caught up, nor whether an account blocked twice waits for the first
or the last of its resets. Items and their accounts do not exist in the ledger yet: S-37 chooses accounts and S-48
limits them by tier.
**Options considered.** For an account blocked by several refusals: (1) the last to clear (chosen); (2) the first,
which releases the item to an account still refused. For pacing: (a) the moment the pace reaches the share used
(chosen); (b) the weekly reset, which holds an account days after its eligibility would let it work. For the next
reset: (i) the earliest among all its windows (chosen), as the brief's test says; (ii) only blocking windows'. For the
item: (A) the caller names the accounts that could take it (chosen), so S-37 and S-48 narrow them; (B) every account,
always.
**Reasons.** (1) and (a) are exactly when S-28's answer changes, so the hold ends when eligibility would let the
account work and no sooner. (i) is what the card and menu bar show as "next reset"; the hold, not the next reset,
decides release. (A) keeps tier and choice out of this slice.
**Consequences.** A paused or unconfigured account never releases an item by waiting, and an item only such accounts
could take reads "no known reset" until someone acts. A probe at a cooldown's end can still cool the account again;
the item is then held to the new end.
**Affected items.** S-30; S-37 (asks `itemWait(accounts:)` with the accounts it allows); S-39 (shows the next
reset); S-45 (starts a run at a chosen reset); S-50 (waits for a reset on resume).
**Reconsider** when phase 3 tunes pacing, or if real use shows items released to accounts that are refused again at
once.

## D-34 · Does a roadmap feature wait for Greg's real-Mac acceptance before closing? — RESOLVED

**RESOLVED 2026-12-11 by Greg:** no. Agents close slices when their checks pass ([D-25](#d-25--who-accepts-a-designed-view--resolved))
and close a roadmap feature as soon as its required slices land, without holding it open for a separate real-Mac
acceptance sign-off (`acceptance.state: "not-required"` in [ROADMAP-LINKS.md](ROADMAP-LINKS.md)). Greg's feedback
will come naturally once he starts using the product, and findings will be filed as new issues or slices.

**Rejected:** keeping every feature's acceptance `pending` until Greg runs a real-Mac check, which held finished
features (F-01, F-02, F-03 and F-06) open on [ROADMAP.md](ROADMAP.md) after all their slices had landed.

**Affected items.** [ROADMAP.md](ROADMAP.md) and [ROADMAP-LINKS.md](ROADMAP-LINKS.md) (all twenty v1.0.0 features set
to `not-required`, closing F-01, F-02, F-03 and F-06 immediately, and v1.1.0's unsliced rows aligned), [LANES.md](LANES.md),
[CLAUDE.md](CLAUDE.md), [docs/README.md](docs/README.md), and [D-25](#d-25--who-accepts-a-designed-view--resolved) (its
clause keeping feature acceptance separate is superseded here).

## D-35 · How do the Config view's buttons reach the engine, and how does it read a refused target? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Re-render and Re-run canaries call a `ConfigActions` value the window puts in the
> environment; `ConfigEngineActions` calls S-14's `ConfigPipeline.render()` and S-13's `CanaryChecker.check(_:)` for
> each tool, which keeps the 30-minute limit. Until the window is given the engine's actions the buttons cannot be
> pressed, and a capture draws them as they look with an engine behind them. The view reads a refused target's path and
> refusal from S-14's reason text, `not rendered: <path> is <refusal>`, instead of a new field on `ConfigState`.
**Context.** S-15's brief asks for Re-render and Re-run canaries "acting on S-14's pipeline and S-13's canary", tested
with fakes, and for a refused target to show "not written by Croisquessein" with the target path. Its Owns lists only
the Config view's own files and its catalog line. The app's window still draws `MainWindow()` from an empty snapshot,
as it has since the board landed, and the service protocol has no request for a render or a canary; both are
FOUNDATION's files. `TargetState` (CONFIG's) carries the refusal only inside its `reason` string.
**Options considered.** For the buttons: (1) an actions protocol in the environment, unset in the app until the window
reads live state (chosen); (2) new `ServiceRequest` cases and `RunService` handlers now, which change FOUNDATION's
protocol outside this slice's Owns; (3) buttons that do nothing when pressed, which hides that nothing happened. For
captures: (a) draw the buttons enabled (chosen), as `--focus` stands in for the pointer; (b) draw them dimmed, which
pictures a window with no engine rather than the view. For the refusal: (i) parse S-14's fixed reason format
(chosen); (ii) add a path and refusal to `TargetState`, a change to CONFIG's state file outside this slice.
**Reasons.** (1) and (i) touch only INTERFACE's files and are undone by deleting them; the engine actions are tested
against a real pipeline and checker. A dimmed button with help text says plainly that the window cannot act yet.
**Consequences.** In the running app the Config view shows "No render yet" and both tools "Not rendered yet", with the
buttons dimmed, until the window reads the service's state and passes `ConfigEngineActions`. A change to S-14's reason
wording shows a refusal as a failure with the whole reason, never hides it.
**Affected items.** S-15; S-56 (adds commit history to this view); whichever slice first gives the window live state
(passes `\.configActions`).
**Reconsider** when the window reads the service's state, or when `TargetState` gains a structured refusal.

## D-36 · Where do the Accounts cards' workers in use come from before the sessions state lands, and what does a card show without a "now"? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** `AccountsViewModel` counts workers in use from an optional list of
> `AccountSession` values (an account and whether the session is running) that the caller passes, and nothing passes
> one until S-35's sessions state does; the capture pair shows "0 workers in use" on both cards. A tool whose canary
> has never been rendered or run reads "No canary yet" and, like an unconfigured or due tool, "Gets no work until a
> canary passes". Without a snapshot "now" a card shows each reset's moment ("Resets Mon 09:00") and a cooling
> account's return time with no countdown, so a capture never reads the wall clock.
**Context.** S-33's brief asks each card for its workers in use and tests that they "count running sessions on that
account", but no session state exists in the snapshot yet: S-35 owns `Snapshot/SessionsState.swift` and its property
in `CroisquesseinSnapshot.swift`. The brief also says the countdown comes from the snapshot's "now", which is optional
([D-20](#d-20--where-do-the-boards-running-built-and-parked-statuses-come-from-before-their-slices-land--unattended-agent-decision--resolved)
left each view to say what it falls back to), and S-13's `ConfigState` has no entry for a tool never rendered or run.
**Options considered.** For workers: (1) add a sessions part to the snapshot now, a shape S-35 owns and would replace;
(2) hold S-33 until S-35, which itself waits on S-34, and so on S-33; (3) take the sessions as an input S-35 supplies,
as D-20 did for the board (chosen). For no "now": (a) count from the wall clock, so two captures differ; (b) count from
the usage read's time, a countdown that is wrong by the read's age; (c) show the moment instead (chosen).
**Reasons.** (3) keeps the snapshot's shape with its owners and fixes the count's rule and look now, tested with
sessions passed in; (2) would deadlock the lane. (c) is true at any time and stable in a capture.
**Consequences.** Until S-35 lands, the running app's cards always read "0 workers in use", and the count's non-zero
look is checked by `AccountsViewModelTests` alone, not in a picture.
**Affected items.** S-33; S-35 (passes its sessions to `AccountsView(snapshot:sessions:)`); S-38, S-57 and S-71 (build on
the cards).
**Reconsider** when S-35 lands, or if Greg wants a non-zero worker count in the Accounts capture pair before then.

## D-37 · Where does S-21 read a tool's output and the stream's tail, what counts as a test command, and where does a capture go? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Each adapter's `tool result` event carries the tool's output, and each session
> keeps a transcript of the last 2000 lines its CLI printed. A test command is a tool call whose `command` argument
> contains one of Settings → Runs' patterns, one per line, defaulting to the brief's `test/run.sh`, `verify-app.sh`
> and `build-lease.sh`. The tail defaults to 200 lines. The receipt is the session's last message, and its traps
> section is the first Markdown heading containing "Traps" (any case) down to the next heading of its level or
> higher. The diffstat runs from the worktree's base to an exit snapshot. A capture is one row of a new `sessions`
> table holding the record as JSON, and a folder `run-<start>/<item>/<session start>-<account>/` under the runs
> folder (default `Runs` in Application Support).

**Context.** S-21's brief names the fields but not where two of them come from: `tool result` events held no output,
and no part of a session kept the raw stream lines a tail needs. It leaves the patterns' form, the tail length, the
traps heading's exact shape and the run folder's layout open; SPEC.md gives no number for any of them. Its Owns names
a Settings section and its line in `SettingsView.swift`, but not the FOUNDATION service and model files every setting
passes through, nor AGENTS' `ScenarioRunner.swift` its Demonstrate needs. S-18's `RunSettingsSection` already edits
the stop settings.

**Options considered.** For the output: (1) the parsers put it on `tool result` (chosen); (2) read it back out of the
raw lines in the capture, which repeats each CLI's format outside its parser and loses any result older than the
tail. For the tail: (a) a bounded transcript on `AgentSession`, filled before each line's events (chosen); (b) keep
every line, which holds a long session's whole stream in memory. For the patterns: (i) text a command contains, one
per line (chosen); (ii) globs or regular expressions, more to get wrong in a Settings field. For the diffstat: (x)
base to an exit snapshot (chosen), which counts untracked files and leaves the branch and index alone; (y) `git diff
--stat <base>` against the working tree, which misses new files. For the store: (A) the whole record as JSON plus the
columns S-29 and S-55 will query (chosen); (B) one column per field, which has to change with every field S-23 adds.
For the settings: a second section, `RunCaptureSettingsSection`, beside S-18's in the same file and table, reaching
the store through the service and menu model as D-29 and D-30 do.

**Reasons.** (1) keeps each CLI's format in its own parser, where S-16 and S-17 cite it. (a) bounds memory and makes
a reader that sees `.exit` see every line. (i) matches how people name a command, and the brief's three patterns name
no path of the maintainer's. (x) is what the session actually left, measured the way S-20 already snapshots it. (A)
keeps the store and `session.json` byte-for-byte the same value. FOUNDATION has no slice in flight, so its additions
collide with nothing.

**Consequences.** Exports now show each `tool result`'s `output`. `Snapshotter.snapshotting` passes the session's
worktree, transcript, signal and exit on, so a wrapped session can be stopped and captured. A capture takes an exit
snapshot of its own; when S-20's wrapper has already taken it, that is a no-op. Nothing in the app starts sessions
yet, so nothing captures outside tests and scenarios until S-34. A scenario's `run` step does not move the clock, so
`claude-receipt` shows a duration of 0; the tests cover duration on a `ManualClock`.

**Affected items.** S-21; S-22 (reads the record's tail, last output, diffstat and traps for the bundle); S-23 (adds
lease capture to the record); S-29 and S-55 (read the `sessions` table's tokens, account and config commit); S-41
(reads the receipt's outcome); S-42 (adds the run's ledger and briefs to the run folder).

**Reconsider** when Greg names a tail length or the test commands, or when a worker's receipt format puts its traps
somewhere other than a heading.

## D-38 · Which threshold marks a runner kind saturated before S-70 sets one, and which word does the mark use? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The remote CI card marks a runner kind saturated while more jobs are queued than
> a threshold it is given, `RemoteCICardModel.defaultThreshold` (5, S-70's stated default) until S-70 adds the
> threshold setting and passes it in. The mark is S-04's waiting role and clock symbol with the word "Saturated" from
> the `Accounts` table, not the role's own word "Waiting". A stale reading's source tag reads "stale" in place of
> "reported", and "no data" gives the reason (no command set, not read yet, never answered) and no figures.
**Context.** S-71's brief marks "a kind over its threshold" and its Done when asks for "a saturated queue marked by
symbol and word", but the threshold is a setting S-70 owns in `RemoteCISettings` and `RemoteCISettingsSection.swift`,
and S-70 has not landed (it waits on S-37 and S-67). The brief also says the mark uses "S-04's waiting role, symbol
and word", while the word S-04 gives that role is "Waiting".
**Options considered.** For the threshold: (1) add it to `RemoteCISettings` now, a FORGE file whose section and
default S-70 owns; (2) hold S-71 until S-70, which leaves the card's look untested for several waves; (3) take it as an
input with S-70's default (chosen). For the word: (a) "Waiting", which a reader takes for a queued job, not a full
queue; (b) "Saturated", SPEC's own word for the state (chosen).
**Reasons.** (3) keeps the setting with its owner and fixes the mark's rule and look now; S-70 only passes its value.
(b) says what the mark means; the role and symbol still come from S-04, so the mark is never colour alone.
**Consequences.** Until S-70 lands, the card judges every kind against 5, whatever S-70's setting later says.
**Affected items.** S-71; S-70 (passes its threshold to `AccountsViewModel(remoteCIThreshold:)`, and may move the
default into `RemoteCISettings`); S-34 (drops only on `AccountsViewModel.dropTargets`, which excludes the card).
**Reconsider** when S-70 lands, or if Greg wants the waiting role's own word on the mark.

## D-39 · How does S-22 restore a snapshot, what is the "last failing output", and how does the next CLI read the bundle? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The snapshot is read into a temporary index and checked out from there, then every
> file git does not ignore that the snapshot lacks is removed; `HEAD`, the branch and the real index are never
> written. The "last failing output" is S-21's last test or build output when that tool call failed, and nothing
> otherwise. The bundle is `handoff.md` and `handoff.json` in a folder of its own, `<run>/<item>/handoff-<n>/`; the
> prompt names `handoff.md` as before, and both adapters open that folder with `--add-dir`. Each hand-off is a row of
> a new `handoffs` table, and the count is its rows for the item. The fake CLIs gain `#record-prompt`, and scenarios a
> `handoff` step.

**Context.** S-22's brief asks for the snapshot's files in the worktree, files it lacks removed, and the branch and
commits untouched, but names no git commands. It lists "the last failing output" among S-21's fields, while S-21
records the last test output with whether it failed. It leaves how each CLI receives the bundle to the adapter. The
run folder sits outside the worktree, which Claude Code reads only with permission (`--add-dir`, as S-25 uses for
Settings → Environment). Its test needs the fake Codex to record its prompt, which neither fake could, and its
Demonstrate needs a scenario step S-21's runner did not have.

**Options considered.** For the restore: (1) a temporary index and `checkout-index`, then removing what the snapshot
lacks (chosen); (2) `git restore --source=<snapshot> --worktree`, which removes only files the real index tracks, so
an untracked file made after the snapshot survives; (3) `git checkout <snapshot> -- .`, which writes the real index.
For the failing output: (a) the last test output only when it failed (chosen); (b) the last test output always,
labelled, which hands a passing run to the next account as if it were a failure. For the bundle: (x) a file in its own
folder, named in the prompt, that folder opened with `--add-dir` (chosen); (y) the bundle's text inside the prompt,
which with a 200-line tail can pass the command line's size limit; (z) the file in the worktree, where the agent could
commit it. For the count: one row per hand-off (chosen), so S-50 can also read where each one went.

**Reasons.** (1) is what the brief asks, using the same temporary-index technique S-20's snapshots already use, and it
treats untracked files the way the snapshot does. (a) keeps the bundle's "failing" truthful. (x) works for both CLIs
without relying on how either sandbox treats reads, and opens nothing of the run except the bundle's own folder.

**Consequences.** A file made after the last snapshot is lost from the worktree on resume, as the snapshot never held
it; its branch keeps whatever the agent committed. An item without a snapshot resumes with its worktree untouched,
uncommitted changes and all. The fake CLIs' `#record-prompt` writes `$HOME/<cli>-prompt.txt`. The dev tool now names
each session by its own CLI, since a hand-off runs a second account's.

**Affected items.** S-22; S-38 (animates the hand-off this records); S-42 (calls `Resume` in its run loop); S-50
(reads `handoffCount(item:)` and parks at its limit).

**Reconsider** when a CLI documents a better way to pass a long hand-off, or if real use shows work made after the last
snapshot being lost.

## D-40 · What does S-29 count as a window's tokens, where does its count start, and when is an estimate shown? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** A window's tokens are every token (input, output, cache writes and cache reads)
> of the account's stored sessions that ended in it. The window starts at its last reset that has passed, or its
> length before its next known reset, and never more than its length ago. Each account has an optional guess per
> window in its account rule, unset by default; with no guess and nothing learned a window has no estimate and still
> reads "no data". A limit error, or a new reported figure above 0%, teaches the capacity only when tokens were spent
> in the window; the newest evidence wins and every learned value is stored. An estimate is shown for a window with no
> cooldown and no reported figure whose reset is still ahead, is judged at every read and question and never stored,
> and counts toward the reserve and pacing. Items completed are counted once per item with a completed session, by
> the tier `Ledger.setItemTiers(_:)` names.

**Context.** S-29's brief says estimated usage is "a window's tokens (S-21's records) over the account's learned
capacity", shown "only when nothing better exists", starting "from a configured guess", but it does not say which
token kinds count, where a window's count starts, what the guess is before anyone sets one, or whether an estimate
is stored like a snapshot. It counts items "of each tier completed", while S-21's records name no tier and tiers come
from the work source. Its Demonstrate needs a completed session before a limit, which the scenario runner could not
replay from one stream, and captured sessions in the ledger's store. Its Owns names neither `Eligibility.swift`, where
the account rules live, nor AGENTS' `ScenarioRunner.swift`.

**Options considered.** For tokens: (1) every kind (chosen), the `TokenCounts.total` S-21 already records; (2) input
and output only, which drops cache writes the providers bill. For the start: (a) the known resets (chosen); (b) a
rolling window's length before now always, which counts a limit's tokens again after its reset. For the default guess:
(i) none (chosen); (ii) a built-in number, which would turn every "no data" S-26 shows into a made-up 0%. For
storing estimates: (x) never (chosen), as they derive from stored sessions and capacities; (y) a row per judgement,
one at every eligibility question. For tiers: (A) a lookup the loop sets (chosen); (B) a tier column on sessions, an
AGENTS change for S-48's data. For the scenario: a `stream` on a `run` step and the ledger's store shared with
capture (chosen), with no AGENTS slice in flight on the runner, as D-32 did.

**Reasons.** (1) uses the one total already recorded, and the capacity learned is in the same unit, so the ratio holds
whichever kinds a provider weighs. (a) gives the limit's tokens to the window they were spent in. (i) keeps a figure
from appearing that nothing measured. (x) keeps the usage table to what a source said. (A) leaves sessions as S-21
wrote them.

**Consequences.** Usage outside Croisquessein is never counted, so an account used by hand learns a smaller capacity
from a limit or report than it really has and estimates high; that errs toward refusing work. An estimate over the
reserve refuses new work like a report would. Until the loop calls `setItemTiers(_:)` every item counts as untiered.

**Affected items.** S-29; S-49 (sizes items against the capacity); S-54 (tokens per account); S-57 (may set the guess
from the card).

**Reconsider** when real use shows estimates far from reported figures, or a provider documents which tokens its
limits count.

## D-41 · Where does the menu bar read running sessions before S-35, how is Pause all logged, and how does the app name its state glyphs? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** S-39 creates `Snapshot/SessionsState.swift` with the least the menu needs, each
> session's item, account and status (running, stopped, parked, finished), and its `sessions` property on
> `CroisquesseinSnapshot`; S-35 adds the rest of a row to the same `LiveSession`. Needs attention counts any parked
> session, which today only S-23's runaway stop makes. Pause all asks for every account's pause through the menu's
> existing `setPaused` and logs the press ("Pause all from the menu: paused Claude Code, Codex") to the unified log,
> subsystem `com.pipe-nightmare.croisquessein`, category `menu-bar`, through a `log` seam the tests replace. The app
> names each state's glyph in its own `Label(AppScenes.menuBarTitle, image: "…")` line, in a switch on
> `MenuBarIconState`, and `MenuBarTests` checks each line against `glyphName`.

**Context.** S-39's Done when needs a capture of the running state, and its tests count running sessions, but the
snapshot has no sessions yet: S-35 owns `SessionsState.swift` and its snapshot property, and S-35 waits on S-34.
[D-36](#d-36--where-do-the-accounts-cards-workers-in-use-come-from-before-the-sessions-state-lands-and-what-does-a-card-show-without-a-now--unattended-agent-decision)
took the same count as an input for the Accounts cards, which left the non-zero look out of the capture; here the
running state is one of the four captures the slice must show. The brief says Pause all is "logged" without naming a
log, and S-34's decision log is still in flight. `test/check_brand.py` (DESIGN's file) finds the menu bar glyph by a
quoted `image:` name in `CroisquesseinApp.swift`.

**Options considered.** For sessions: (1) take them as an input as D-36 did, so `menubar-running.json` cannot show
running; (2) hold S-39 until S-35, which stalls the lane behind S-34; (3) start S-35's file with the three fields the
menu reads (chosen). For the log: (a) the decision log, which does not exist on `master` yet; (b) a new service request
that logs in the engine, a change to FOUNDATION's protocol; (c) the unified log from the menu (chosen). For the glyph:
(x) one `Label` naming `state.glyphName`, which `check_brand.py` cannot read; (y) a quoted name per state (chosen).

**Reasons.** (3) is the smallest step that lets a state file show running and parked sessions; both slices are in the
INTERFACE lane, so S-35 extends the type rather than replacing another lane's. (c) records every press where Console
and `log show` find it without a new protocol message. (y) keeps the brand check's bundle test working unchanged, and
the test keeps the names in step.

**Consequences.** The running app has no session source yet, and its service state carries no ledger, so its menu reads
idle or needs attention, "No sessions running" and "no data" for each window until the engine supplies them. A
`sessions` key now appears in every encoded snapshot. Pause all is not in the decision log until a slice puts it there.

**Affected items.** S-39; S-35 (extends `LiveSession` and owns the rest of the file); S-33 and D-36 (the cards can
count workers from `snapshot.sessions` once S-35 wires them); S-36 and S-37 (may move Pause all into the decision
log); S-45 and S-51 (add to the same menu).

**Reconsider** when S-35 lands, or when the decision log exists and Greg wants hand actions such as Pause all in it.

## D-42 · How does S-34 find an item's checkout, where do its leases, briefs and decisions live, and how does a drop reach the engine? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** `Dispatcher` is given a resolver from the repository the work source names
> (`owner/name`) to its main checkout, and nothing in the app sets one yet. Each dispatch takes one row of a new
> `leases` table, which a partial unique index holds to one live lease per repository and item, until
> `Dispatcher.release(_:)` ends it. Settings → Prompts stores a template per class under `dispatch.prompts`, empty by
> default; its placeholders are the item's fields, filled in one pass, and the traps of the newest receipt left in
> any worktree of the same main checkout follow after a blank line. The brief is filed as `<run>/<item>/brief-<n>.md`.
> Each decision is a `decisions` row and a line of `<run>/decisions.jsonl`, reading `<item> → <account>, <reason>`; a
> refused drop is returned with every reason and logs nothing. A drop reaches the engine through `dispatchActions`
> in the environment, D-35's pattern, unset in the app until the window reads live state; a board card carries its
> item's id as plain text.

**Context.** S-34's brief names `Dispatcher.dispatch(item:account:reason:)`, a lease "in Croisquessein's store", a
brief from "the class's prompt template … plus the previous receipt's traps for the same repository", and decisions
"stored and written to the run folder", but no shapes. The work source names a repository as `owner/name`, while
worktrees are made from a local main checkout, and no setting maps one to the other. The window still draws an empty
snapshot and the run service holds no ledger, adapters or work source (D-35), so a drop in the running app has no
engine to call. S-40's `WorkSource.dispatch(_:reason:)` already checks a hand dispatch against the order.

**Options considered.** For the checkout: (1) a resolver passed to `Dispatcher` (chosen); (2) a checkout folder in
Settings → Work source now, a value nothing in the app could use yet; (3) matching each checkout's `origin` URL to the
name, which guesses at forge URL forms. For the lease: (a) a table with a partial unique index (chosen); (b) a flag on
the worktree row, which outlives the dispatch and cannot tell two runs apart. For templates: (i) empty by default
(chosen); (ii) the reference setup's `/do-slice {id}` and `/fix-issue {id}` as defaults, which commit the maintainer's
skills as everyone's. For the traps: (x) the newest receipt from any worktree of the same main checkout (chosen);
(y) the same item's previous receipt only, which is S-22's hand-off, not the next worker's. For the drop: (A)
`DispatchActions` in the environment (chosen); (B) a new `ServiceRequest` and the run service building a dispatcher,
which needs the adapters, ledger and work source wired into the service first.

**Reasons.** (1), (a) and (A) are each undone by deleting a parameter, a table or a key, and are tested against a real
repository, store, ledger and fake CLI. (i) keeps SPEC's rule that a class with no template is refused rather than
guessed, and commits nothing personal. (x) is SPEC's "the previous receipt's traps section goes to the next worker on
the same repository". The order check reuses S-40's, so a decision owed is refused and a departure from the order is
logged with `chosen by hand`.

**Consequences.** In the running app the board's cards can be dragged and the account cards take no drop until the
window is given `DispatchEngineActions`; the capture pairs are unchanged. Nothing releases a lease yet but
`Dispatcher.release(_:)`: S-41 and S-42 call it once a session's outcome is acted on. A session's exit is not captured
by the dispatcher; whoever reads its events does that (S-21's `ExitCapture`). Decision times are kept to the second.
Board and Accounts are separate main views, so the gesture needs both on screen, in two windows of the app.

**Affected items.** S-34; S-36 (reads `Store.decisions(item:)` and `decisions.jsonl`); S-37 (adds the Dispatch path
and its reason, and new decision kinds); S-41 and S-42 (release leases, capture exits); S-61 and S-73 (append to the
brief after the traps); S-75 (adds the inputs beside each decision); whichever slice first gives the window live
state (passes `\.dispatchActions` and sets the checkout resolver).

**Reconsider** when the window reads the service's state, when a checkout setting is wanted, or if Greg wants default
templates for the reference setup's skills.

## D-43 · How does S-41 read an outcome from a receipt, what follows the merge queue, and where do its states and repair items live? — UNATTENDED AGENT DECISION

> **Superseded in part 2026-12-11 by Greg's ruling [D-55](#d-55--which-merge-queue-status-does-croisquessein-read-and-what-does-it-show-of-a-queue--resolved):**
> the merge queue is no longer read through a Settings → Runs command printing every entry. Croisquessein reads only
> Lockkeeper's `queue-observation-v2.json`; S-94 replaces the command's reading and S-95 removes the command. The rest
> of this decision (the receipt patterns, an unreachable remote, the `outcomes` and `repair_items` tables) stands as an
> agent decision.

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Each outcome's patterns are text, one per line, defaulting to `Outcome: <name>`;
> the first receipt line containing any outcome's pattern (any case) decides, and a line matching two outcomes, no
> matching line, or no receipt is an unknown outcome, parked. The merge queue is read through a new Settings → Runs
> command that prints every entry with its state (`waiting`, `landed`, `rejected`), its branch, blocker and log. A
> landed claim whose fetch or count cannot run is "landing unconfirmed", neither a landing nor a failed one. Every step
> is an `outcomes` row and an item's latest row is its state; parks, including a deferral's dependents, are such rows,
> and repair items are rows of a `repair_items` table.

**Context.** S-41's brief makes the patterns a setting documented in `docs/ADAPTERS.md` but gives no form or default.
It says *queued* follows the merge queue "through the queue command", while the work-source queue command (S-31) prints
the ranked backlog with no landing state, and no command for the merge queue exists. It names the `outcomes` migration
but not where parks and repair items go; S-23, in flight beside it, owns a parked table of its own. It gives two
landing results, confirmed or failed, but not what a fetch that cannot reach the remote is. The capture's receipts (S-21
fixtures) already carry an `Outcome: landed` line.

**Options considered.** For the patterns: (1) text a line contains, one per line, as D-37's test commands (chosen);
(2) regular expressions, more to get wrong in a Settings field. For two outcomes on one line: (a) unknown (chosen);
(b) the longest match, a guess. For the merge queue: (i) a command listing every entry, run like the work-source
commands (chosen); (ii) a command given the item and branch as arguments, which puts text into a shell line; (iii) new
fields in the work-source queue's rows, a change to S-31's contract and the reference setup's queue tool. For an
unreachable remote: (x) unconfirmed, checked again later (chosen); (y) a failed landing, which lets a network fault
count toward S-43's two. For storage: (A) one `outcomes` table of steps, the latest per item its state, plus
`repair_items` (chosen); (B) a parked table now, which would collide with S-23's.

**Reasons.** (1) matches how receipts are written and D-37's precedent. (a) keeps "never guessed" true. (i) passes no
item text through a shell and leaves S-31's contract alone. (x) keeps a failed landing a fact about the remote, not the
network. (A) keeps S-41 inside its own migration; S-23 or S-51 can read parks from either table.

**Consequences.** Two tables record parks until a later slice joins them. Nothing in the app acts on outcomes until
S-42's run loop calls `Outcomes.act(on:queue:)` and `followQueue()`; Settings only stores the patterns and command. A
dependent's landing is refused only when its queue row lists the built item among its waits. A landed claim counts
`origin/master..HEAD` only, so a repository landing by pull request needs S-67's forge check. `Outcomes` leaves
S-34's dispatch lease alone: S-42's run loop releases it once `act` returns.

**Affected items.** S-41; S-42 (calls `act` after each session and `followQueue` at item boundaries, and starts a
dependent on `stackBase(for:)`); S-43 (counts `failed landing` steps); S-47 (moves a card only on `closed`); S-51 (lists
parked, unknown-outcome and repair items); S-67 (adds the pull request outcome); S-73 (adds *held*); S-23 (its parks); S-34 (its lease, released by S-42).

**Reconsider** when Greg names the receipt's outcome line, when the reference setup gains a merge queue status tool with
another shape, or when S-23's parked table lands and the two could be one.

## D-44 · What does S-37 default the cost order to, how does it judge tiers and ties before S-48 and S-49, and where do overrides and the best account live? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Settings → Account order stores each account's place, 1 the cheapest, under
> `dispatch.accountOrder`; until the user sets one, Codex is 1 and Claude Code 2, and two accounts may share a place.
> A tie goes to the account with the larger share of its tightest window left, counting only figures whose reset is
> still ahead, and 100% when none is. `Dispatcher` takes a tier rule from its caller, every tier on every account by
> default, and judges an untiered item at tier 2. A tier changed by hand and a park are rows of a new `item_overrides`
> table, each logged as a decision of its own kind; a parked item is refused by Dispatch and by a drop. No eligible
> account logs a `wait` decision naming S-30's wait and starts nothing. The best account now is
> `Dispatcher.bestAccount(next:)`, carried by an optional `LedgerState.bestAccount` and shown in the menu; nothing in
> the app sets it yet. The board's Dispatch, Change tier and Park are a card's context menu through `boardActions`,
> D-35's pattern, and name the item by its id.

**Context.** [D-08](#d-08--what-makes-one-eligible-account-cheaper-than-another--resolved) rules the cost order is
the user's, but names no default. SPEC's pick also asks "tier allowed" and "budget fits", which are S-48's tier rules
(it owns `Account.swift`'s allowed tiers) and S-49's sizing. S-37's brief asks for the tie to go to "more of its
tightest window left" without saying how a missing or stale figure counts, and for "the best account now" on the menu,
while the menu's state comes from the snapshot and the window has no engine yet (D-35, D-42).

**Options considered.** For the default: (1) Codex first (chosen), as SPEC's example sends tier-1 work to Codex and
keeps Claude for tier 3; (2) both on one place, which makes the tie-break pick every time; (3) no default, refusing
Dispatch until set, which leaves a fresh install unable to dispatch. For tiers: (a) a rule passed in, defaulting to all
(chosen); (b) allowed tiers on `Account` now, S-48's file. For a missing figure: (i) 100% left (chosen), as S-28's
eligibility treats no figure as refusing nothing; (ii) 0%, which sends work away from an account merely because its
source is unread. For overrides: (x) a table keyed by repository and item (chosen); (y) settings JSON, which grows
without bound. For the menu: (A) an optional field beside the accounts in `LedgerState` (chosen, the file S-37 owns);
(B) a part of its own in the snapshot, a hub change.

**Reasons.** (1) follows SPEC's own example and is one Settings change away from either other order. (a) keeps S-48's
files with S-48 and lets the test show a tier change changing the choice. (i) matches how S-28 reads the same windows.
(x) and (A) are each undone by dropping a table or a field, and an older state file still decodes.

**Consequences.** Until Greg sets an order, Dispatch spends Codex first. Until S-48 lands, no account refuses a tier,
so a tier change changes nothing in the running app; until S-49, a large item may go to an account whose budget it
does not fit. Until the window reads the service's state, the menu reads `Best account now: none` and the cards have
no menu.

**Affected items.** S-37; S-42 (dispatches through `dispatch(item:)` and sets the best account in the snapshot);
S-48 (passes the allowed-tier rule; escalation stores its tier in `item_overrides`); S-49 (adds the budget to the
choice); S-75 (records the order and overrides each decision read); S-76 (replays them).

**Reconsider** when Greg sets the order he wants as the default, or when S-48 or S-49 land.
## D-45 · How long does S-50's item wait for its own account, what does a resume count, and where does a park go? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The wait limit defaults to 300 minutes, counted from when the session stopped, and
> an item nothing waits on goes to any eligible account once it is reached. Its own account counts as ready when it may
> take work now or `ResetSchedule.release` frees it within the limit. Every resume, on its own account too, is a
> hand-off and counts toward the limit; the hand-off after the limit is refused. A park is an `outcomes` row (S-41) with
> step `parked`, outcome `stopped: <exit class>` and reason `hand-off limit: n of n hand-offs taken`. Among several
> eligible accounts the item's own comes first, then the caller's order, which S-42 may give in S-37's cost order.

**Context.** S-50's brief makes the wait limit configurable but names no value, and SPEC.md gives none. It says "the
fourth hand-off is refused" after three, but not whether a resume on the same account counts, and S-22 counts every
`Resume.prepare` as a hand-off. It parks "in the inbox", which is S-51's, and keeps the item off the queue until a human
acts (S-52), with no table named. Its Owns lists `RunLoop.swift`, which does not exist yet: S-42 creates it. Choosing
among eligible accounts is S-37's `AccountChooser`, which landed while S-50 was in flight, and the run loop that
would pass its order is S-42's.

**Options considered.** For the limit: (1) 300 minutes, one five-hour window, so a cooled account's own reset usually
fits (chosen); (2) a week, which holds a blocking chain's tail for days; (3) no default, which leaves the setting
unusable. For counting: (a) every resume (chosen), since each starts a new session from the snapshot with a bundle;
(b) only resumes on another account, which lets an item loop on one account forever. For the park: (x) S-41's
`outcomes` row, which S-41's `latestOutcomes` already reads as the item's state (chosen); (y) a new table, a third
place parks live beside S-23's. For `RunLoop.swift`: leave it to S-42, which calls `ResumePolicy.decide` when a session
stops.

**Reasons.** (1) waits through the usual limit and no further. (a) matches S-22's count and bounds every item. (x)
adds no migration and keeps one state per item. Putting the item's own account first keeps its CLI's context when both
may take it.

**Consequences.** Nothing in the app decides resumes until S-42's run loop calls `decide`; scenarios and tests do. An
account cooling past the limit loses the item to the other account at the limit, not at once. The park's reason is the
text S-51 will show.

**Affected items.** S-50; S-42 (calls `decide` and `Resume` in its loop); S-37 (its cost order may order the accounts);
S-51 (lists the park); S-52 (requeue clears it); S-41 (`OutcomeAction` gains `exit` for a stopped session).

**Reconsider** when Greg names a wait limit, or when S-42 wires S-37's `AccountChooser` into the resume's choice.


## D-46 · How does S-23 tell a stuck session from one waiting on a lease, how often does it check, and where is a park kept? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** No progress is checked once a minute on the injected clock. "Tokens being spent"
> means the session's running total has risen since the quiet period began, read from the stream as it comes
> (`StreamParser.tokensSoFar`). A check that finds a lease held or waited on, or changed content, starts the quiet
> period again. With no lease status command set there is no lease to wait on, so no progress may fire; a command
> that fails, or content that cannot be read, never fires on that check. Thresholds and the command are stored as JSON
> under `runaway.settings`, SPEC's 15 minutes and five repeats by default, with no Settings section yet. A runaway park
> is a row of a new `parked` table holding the rule, what it saw, the account, the snapshot and the run folder; every
> park is kept, and `Order.decide(_:currentVersion:parked:)` skips a parked item with `parked: <rule>`. A scenario's
> `supervise` step runs its session under the monitor with the fake `lease-status` behind the command.

**Context.** SPEC's no-progress rule names the quiet period and the lease exemption but not how often to look, what
counts as tokens "being spent", or what a missing or failing lease command means. S-37 already parks by hand in
`item_overrides`, a flag with no reason. The pickers that would read a park, `Dispatcher` and the unattended loop, are
DISPATCH's (S-75 in flight in `Dispatch/**`) and S-42's, and S-23's **Owns** names no Settings section.

**Options considered.** For no command: (1) no lease to wait on, so the rule can fire (chosen); (2) never fire without
a command, which leaves a fresh install with no no-progress rule. For a failed reading: (a) skip that check (chosen);
(b) treat it as no lease, which could stop a session that is waiting. For the park: (x) a table of its own (chosen);
(y) S-37's `parked` flag, which keeps no rule, snapshot or history; (z) an S-41 `outcomes` row, as
[D-45](#d-45--how-long-does-s-50s-item-wait-for-its-own-account-what-does-a-resume-count-and-where-does-a-park-go--unattended-agent-decision)
does for S-50's hand-off limit, which has no place for the rule's detail or the snapshot. For the pickers: (A) `Order.decide` takes the parks
and S-42 passes `Store.parkedReasons()` (chosen); (B) edit `Dispatcher` now, a file another lane holds in flight.

**Reasons.** (1) keeps SPEC's rule working where no lease exists, and setting a command restores the exemption. (a)
never stops a session on a reading Croisquessein could not make. (x) keeps everything S-51's inbox entry and S-52's
Requeue need, and is undone by dropping a table. (A) keeps the change in S-23's files and the order, which is where
eligibility is decided.

**Consequences.** Parks now live in three places: S-37's hand parks, S-50's `outcomes` rows and this table; S-51
reads all three. Until a lease status command is set, a session quiet for 15 minutes while spending tokens is stopped
even if it is waiting on a lease outside Croisquessein's view. Until S-42 supervises the sessions it starts and passes
the parks to the order, a session started by a drop or Dispatch is not watched, and S-37's Dispatch does not read a
runaway park. The thresholds and command are changed only through the store until a Settings section is added.

**Affected items.** S-23; S-24 (adds its rules to `RunawayMonitor` and parks through the same path); S-42 (supervises
each session and passes `parkedReasons()` to the order); S-50 (its hand-off-limit park can use the same table); S-51
(lists parks in the inbox); S-52 (Requeue clears a park); S-57 (where the thresholds could be set).

**Reconsider when** Greg wants a lease wait honoured without a command, or when S-42 or S-52 land.

## D-47 · What does S-75 record for a decision that is not an account choice, how does a drop read the accounts it did not use, and how are tier rules stored before S-48? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Every decision the dispatcher logs carries a versioned `DecisionInputs`. A
> dispatch or a wait records the queue's rows in rank order with their eligibility and skip reasons, any departure,
> every account's refusals and window figures, and the settings read. A tier change, park or unpark records only the
> item as it stood (`mode: by hand`), since it reads no account or setting. A drop by hand reads each account it was
> not dropped on through the ledger's usual question, after every check has passed, so the record holds both accounts.
> Tier rules are recorded as each account's allowed tiers from 1 to 3, as `Dispatcher.allowsTier` answers them.
> Inputs are a JSON column added to `decisions` and a key of each `decisions.jsonl` line. A row without inputs reads
> `inputs not recorded`.

**Context.** S-75's brief asks for every decision's inputs and names the order, the accounts and the settings, but
S-37's overrides are decisions too and read none of those. A drop judges only the account it was dropped on, while
the brief asks a drop to store "the same" as an automatic dispatch. Tier rules are S-48's and today exist only as a
closure, which cannot be stored.

**Options considered.** For overrides: (1) only the item (chosen); (2) no inputs, which would read `inputs not
recorded` and look like an old row; (3) the full record, reading the ledger for a change that uses none of it. For a
drop: (a) read every account once the start is allowed (chosen); (b) record only the dropped-on account, which is not
"the same". For tiers: (i) the closure's answer for each tier (chosen); (ii) nothing until S-48, leaving S-76 unable
to replay a tier rule.

**Reasons.** (1) records the truth without side effects. (a) uses the same question Dispatch asks of every account,
and asks it only after nothing refuses the start, so a refused drop changes nothing. Asking can run a usage probe the
ledger already owes. (i) holds every value a tier rule can have under S-37's interface, and S-48 can keep the same
shape.

**Consequences.** A drop's decision costs one ledger question per other account. Override decisions say what the hand
changed and nothing else, so S-76 lists them as nothing to replay. When S-48 lands, its rules fill `tierRules` the same way.

**Affected items.** S-75; S-76 (replays dispatch and wait decisions from these records); S-48 (its tier rules feed
`allowsTier`, recorded unchanged).

**Reconsider** when S-48 gives tier rules a stored form of their own, or when S-76 needs an override's context.

## D-48 · How does S-42's unattended run pick, wait and stop, and where do its outcomes and stops go while the decision log is S-75's? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The run is `UnattendedRun` in `Loop/RunLoop.swift`, as Foundation already has a
> `RunLoop`. At each boundary it takes the first row the order makes eligible that it has not taken or passed over this
> run, holds no live lease, is not parked by hand or by S-23 and whose latest outcome step is none or `failed landing`.
> A count bound counts items started. A row Dispatch refuses is passed over for the rest of the run; a row no account
> may take waits for the earliest reset, or the wall-clock bound when that comes first; with no known reset the run
> stops (`no account`), and with no row left it stops (`nothing eligible`). Only a `limit reached` exit asks the resume
> policy (S-50); every other exit goes to S-41's outcomes. Dispatches and waits are in the decision log as S-34 and S-37
> write them; each item's hand-offs and outcome, and the stop, are in the run folder's `ledger.jsonl` and the store's
> `runs` and `run_items`, not yet in the decision log. [B-02](ISSUES.md) adds `outcome`, `resume` and `stop` decisions
> once S-75 has landed.

**Context.** S-42's brief asks for every dispatch, outcome and stop in the decision log, but `Decision.Kind` lives in
`Dispatch/DecisionLog.swift`, which DISPATCH holds and S-75 (PR #40) is changing; LANES.md lets S-42 take it only when
no DISPATCH slice touching it is in flight. S-75 in turn waits for S-42, the lower ID, on the `Schema.swift` and
`docs/ADAPTERS.md` hubs. The brief does not say which rows a run takes again, what a refused row does, how a count is
counted, or what happens when no account may take the next row; S-43 owns every stop but the bound.

**Options considered.** For the decision log: (1) the run's own ledger now, with a follow-up for the three decision
kinds once S-75 lands (chosen); (2) wait for S-75, which waits for S-42, so neither lands; (3) log outcomes and stops
under an existing kind such as `dispatch` with no account, which misreads in S-36's view and S-76's replay. For a
refused row: (a) pass it over for the run (chosen); (b) stop the run, which one missing template would end. For no
account: (x) wait for S-30's earliest reset, as SPEC.md's reset-aware scheduling says (chosen), stopping only when
none is known; (y) stop at once, which S-43's wait would undo.

**Reasons.** (1) keeps both slices moving and changes no other lane's file; every outcome and stop is still written,
with its reason, beside the run's briefs and receipts. (a) and (x) keep an unattended run going as long as there is
work an account may take, and the bound is still checked at every boundary.

**Consequences.** Until B-02, S-36's decision log view shows a run's dispatches and waits but not its outcomes and
stops; the ledger and the store hold them. A row that fails its landing may be taken again in a later run. The app
does not start a run yet: the run control is S-45's.

**Affected items.** S-42; B-02 (the decision kinds); S-75 (lands after S-42); S-43 (stop conditions and the wait on
nothing eligible); S-46 (a second worker); S-36 (shows the log); S-45 (starts a run).

**Reconsider** when S-75 lands (B-02), or when Greg wants a refused row to stop a run.
## D-49 · Where does S-38's hand-off token leave and arrive on an account card? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The token travels between the middle of each card's bottom edge, published under
> a new `HandoffAnchorKey`. `AccountAnchorKey` keeps S-33's centre, which S-34's drops and the anchor tests read.
**Context.** S-38's brief has the token leave "the source card's anchor (S-33)", which S-33 published at each card's
centre. Drawn there, the token at rest sits on the card's weekly figure and hides its digits in the first and last
frames of the strip, the two a reader looks at longest. The brief does not say the anchor must stay the centre.
**Options considered.** (1) Travel between the centres, as published: the token covers a figure at both ends. (2) Move
`AccountAnchorKey` itself to the bottom edge: changes S-33's documented contract for every reader. (3) A second
anchor per card, at its bottom edge, for the hand-off alone (chosen). (4) The top edge: the curve, bowed upwards by
S-05's 22%, leaves the window above the cards.
**Reasons.** (3) keeps every figure readable at rest, keeps the curve inside the window, and leaves S-33's anchor as
it was. Below each card is empty ground, so the token straddling the edge reads as on the card without covering it.
**Consequences.** Two anchors per account card: the centre for drops, the bottom edge for hand-offs. A view that
draws another motion between cards picks the one that suits it.
**Affected items.** S-38; S-33 (its anchor is unchanged); S-34 (unchanged).
**Reconsider** when Greg wants the token to arrive somewhere else on the card, or the cards' layout changes so the
bottom edge is no longer clear.

## D-50 · What does S-48 count as a failure at a tier, where are tiers and failures kept, and how does a hand dispatch override the rule? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** Each account's allowed tiers are `AccountTiers`, a setting under `accounts.tiers`;
> an account it does not name allows every tier, so both do in version 1. A failure is a `failed` outcome (S-41) in an
> unattended run, stored with the tier the item ran at in a new `tier_failures` table. The second at one tier moves the
> item up one as its tier override (S-37's `item_overrides`), logged as a `tier change`; at tier 3 it is parked with
> S-23's parks, reason `failed twice at tier 3`, logged as a `park`. An unattended run takes a failed item again in the
> same run, which changes D-48's pick. The run gives Dispatch an untiered row as tier 2. A hand dispatch goes through
> `Tiers.dispatchByHand`, which refuses an account that does not allow the tier unless the caller overrides the rule,
> and then logs the override in the dispatch's reason.

**Context.** S-48's brief says an item "that fails twice on one tier moves up" without saying which outcomes are
failures, and an `outcomes` row records no tier. Allowed tiers belong to `Account.swift`, whose `accounts` table has no
column for them. S-42's run took an item once per run and left a `failed` one marked, so nothing could fail twice.
`Dispatch/Dispatcher.swift` and `DecisionLog.swift`, where a hand dispatch's check and a new decision kind would
naturally go, are DISPATCH's and S-75 (PR #40) is changing both; `BriefWriter.swift`, which prints `{tier}`, is being
changed by S-73 (PR #42).

**Options considered.** For a failure: (1) the `failed` outcome only (chosen), as escalated is the worker asking for
help and a failed landing is S-43's; (2) also crashes and limits, which S-22 and S-50 already hand off. For where:
(a) a table of failures with their tier (chosen); (b) counting `outcomes` rows since the last tier change, which ties
when two land in the same second. For allowed tiers: (x) a setting (chosen); (y) a column on `accounts`, a FOUNDATION
migration for a value no one sets in version 1. For a hand override: (i) a wrapper beside the dispatcher (chosen);
(ii) a new `StartRefusal` in `Dispatcher.swift`, which must wait for S-75. For an untiered brief: give the run's
dispatch the row at tier 2, rather than edit `BriefWriter.swift`.

**Reasons.** (1) and (a) make two failures at one tier exact and testable. (x) is undone by deleting one setting. (i)
and the run's tier 2 change no file another lane has in flight, and both log through existing decision kinds.

**Consequences.** The board's drop still calls `Dispatcher.dispatch` directly, so it does not yet check the tier rule;
nothing differs in version 1, where every account allows every tier and no setting sets fewer. A hand drop of an
untiered row still writes `untiered` into its brief. A failing item can take up to six runs (two per tier) before it
is parked.

**Affected items.** S-48; S-42 and D-48 (a failed item is retried); S-37 (`item_overrides` holds escalations); S-23
(the tier-3 park); S-49 (adds size to the same choice); S-51 (shows the park); S-75 (where the hand check may move).

**Reconsider** when S-75 has landed, so the hand check can move into `Dispatcher.dispatch` and the board's drop gets it,
or when Greg wants crashes or escalations counted as failures.

## D-51 · How does S-24 learn an account's normal rate, find a child agent, count a turn and subtract lease waits, and where are the limits kept? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** An account's normal rate is the median tokens a minute of its last 20 completed
> sessions that ran at least a minute and spent tokens; below 5 such sessions the burn rule reads "learning" and never
> fires. A session's rate is its running total over the minutes since it started, checked once a minute, so the rule
> compares a session's average with whole sessions' averages. A child agent is a descendant of the session's process
> group, by group or by parent, whose first or second argument is named `claude` or `codex`, read with `/bin/ps` only
> while a maximum is set. A turn is one tool call. A check interval counts as lease waiting when its reading shows any
> lease waited on. The multiple (3) and each account's `maxMinutes`, `maxTurns` and `maxChildAgents` live in the runaway
> settings under `runaway.settings`; the limits start unset, never fire and read "not set".

**Context.** SPEC names the burn multiple and says "normal" is the account's, but not how much history makes it
known, how a running session's rate is measured, what counts as a child agent or a turn, or how lease waiting is timed.
S-24's brief forbids inventing default limits. Neither CLI's stream marks a turn the same way, and `Ledger/**`, where
S-28's account rules live, is not in S-24's **Owns**.

**Options considered.** For history: (1) the median of the last 20, at least 5 (chosen); (2) a mean, which one long
runaway in the history would drag up; (3) at least 1, which makes one odd session the norm. For a session's rate: (a)
since its start (chosen); (b) over the last minute, which a single large read of the repository would trip. For a turn:
(x) a tool call (chosen), which both parsers report; (y) an assistant message, which Codex does not stream between
turns. For limits: (i) the runaway settings, keyed by provider (chosen); (ii) S-28's `AccountRules`, a LEDGER file.

**Reasons.** (1) and (a) make the 3.1-against-2.9 line stable, and a median resists outliers. (x) needs no parser
change. (i) keeps the change inside the SAFETY lane, and S-57 can move the limits onto the account card later.

**Consequences.** A new account is learning until it has completed five sessions of a minute or more. A session that
spends heavily early and then idles can be stopped at its first checks and not later. Lease waiting is counted by the
minute, so a wait that starts between checks is counted from the next one. Until S-57 adds them to the card, the limits
are set only through the store. S-42's unattended run reads S-23's parks but does not yet run its sessions under
`RunawayMonitor`, so no rule runs in the app until a loop slice wires it in.

**Affected items.** S-24; S-43 and S-46 (`RunLoop.swift`, where sessions could be supervised); S-51 (lists these stops); S-55 and S-60 (read the same
session records); S-57 (sets the limits from the card).

**Reconsider when** Greg names default limits, or when S-57 lands.

## D-52 · How does S-57's card reach the stored rules and limits, how does a capture show its rules sheet open, and where are its presses logged? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** The card's Pause or Resume, Set rules and Run canary call an `AccountActions`
> value the window puts in the environment, D-35's pattern. `AccountEngineActions` writes S-28's `usage.rules` and
> S-24's per-account limits in `runaway.settings` straight to the store, which Settings → Account rules writes through
> the run service, and asks S-13's `CanaryChecker.check(_:)`. The snapshot gains a `rules` part (`AccountRulesState`:
> the usage rules, the limits and an optional `sheet`), so a state file can show set rules, and a state that names
> `sheet` draws that account's rules sheet open in a capture. Every press is logged to the unified log, subsystem
> `com.pipe-nightmare.croisquessein`, category `accounts`, as D-41 logs Pause all. Without a snapshot "now", Run
> canary stays enabled and the checker keeps the 30-minute limit. Captures leave off S-34's drop target, whose AppKit
> view `ImageRenderer` drew yellow behind each card's rounded corners.

**Context.** S-57's brief asks for the rules and limits on the card, "logged" changes, and the capture of
`--view accounts --state Tests/Fixtures/state/accounts-rules.json` with the rules sheet open; its **Owns** lists only
ACCOUNTS' files. The snapshot carries no rules (`LedgerState` holds only the judged eligibility), the service protocol
has no request for session limits or a canary, and the capture tool (INTERFACE's) has no flag for an open sheet.
[D-51](#d-51--how-does-s-24-learn-an-accounts-normal-rate-find-a-child-agent-count-a-turn-and-subtract-lease-waits-and-where-are-the-limits-kept--unattended-agent-decision)
kept the limits in `runaway.settings` and left setting them to this slice. The decision log records item decisions
within a run, and a card press has neither.

**Options considered.** For the engine: (1) an actions protocol over the store and the checker (chosen); (2) new
`ServiceRequest` cases for the limits and the canary, a change to FOUNDATION's protocol. For the limits: (a) keep
D-51's `runaway.settings` (chosen); (b) move them into `AccountRules`, LEDGER's type, with the stored values migrated.
For the open sheet: (i) a `sheet` field in the state file's rules part (chosen); (ii) a `--sheet` capture flag, a
change to INTERFACE's `Capture.swift` and the dev tool; (iii) a second catalog view, which changes the brief's command.
For the log: (x) the unified log (chosen); (y) the decision log, which needs an item and a run.

**Reasons.** (1), (a), (i) and (x) keep the change to ACCOUNTS' files and one snapshot property, the hub rule's
smallest registration, and each is undone by deleting it. (i) keeps the brief's capture command as written; like
`--focus`, it is state only a capture uses, and nothing in the window sets it. The actions are tested against a real
store, ledger, run service and canary checker.

**Consequences.** In the running app the card's buttons are dimmed with "Needs the background service" until the
window reads live state and passes `AccountEngineActions`, and its empty snapshot shows the default reserve and every
limit "not set". The sheet writes the store directly, so a Settings window already open shows the old value until it
next reads the service. Captures draw no drop highlight, which they never could without a pointer.

**Affected items.** S-57; S-24 and D-51 (the limits are now set from the card); S-28 (Settings edits the same rules);
S-34 (its drop target is left off in captures); whichever slice first gives the window live state (passes
`\.accountActions` and fills `rules`).

**Reconsider** when the window reads the service's state, or when the service protocol gains requests for the limits
and the canary.

## D-53 · How does B-02 put an unattended run's hand-offs, outcomes and stop in the decision log, and what inputs do they record? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** `Decision.Kind` gains `outcome`, `resume` and `stop`. A hand-off is a `resume` to
> the account handed to, reading `S-901 → Codex, handed off from Claude Code: <the policy's reason>`. Each step taken on
> an outcome, the item's own and each dependent's, is an `outcome` with no account, reading as the step does in the
> ledger: `S-901: landed → closed (…)`. When the resume policy holds a stopped item instead, the run logs the policy's
> `wait` or `park` under the existing kinds, `S-901: wait until … (…)`. The stop is a `stop` whose item is the run's
> name, with no repository and no account: `run-20261210T120000Z: the bound is reached: 2 of 2 items taken`. Every one
> records inputs (S-75), made automatically: the item as judged with any change by hand, and for the stop the queue it
> read last, when it read one. The decision log view names the new kinds Outcome, Handed off and Stopped.

**Context.** B-02 asks for `outcome`, `resume` and `stop` kinds logged with their reasons and the stop under the run's
name, now S-75 has landed ([D-48](#d-48--how-does-s-42s-unattended-run-pick-wait-and-stop-and-where-do-its-outcomes-and-stops-go-while-the-decision-log-is-s-75s--unattended-agent-decision)). It does not say whether an outcome names an
account, how a hand-off reads, what the policy's wait or park is logged as, what the stop's repository is, or what
inputs these decisions record; S-75 records inputs on every decision, and one without them reads "inputs not
recorded", as if stored before S-75.

**Options considered.** For an outcome's account: (1) none, so its line is the ledger's own (chosen); (2) the account
that ran it, which reads `S-901 → Codex, landed → closed`, like a second dispatch. For the policy's wait or park: (a)
the existing `wait` and `park` kinds (chosen); (b) an `outcome`, which hides that the item is held. For inputs: (x) the
item as judged, and the queue for a stop (chosen); (y) none, which mislabels them as older than S-75; (z) the full
queue and every account for each, which repeats the dispatch's inputs at every step.

**Reasons.** (1) and (a) keep each line reading as what happened, and the account filter still finds the dispatch and
the hand-off. (x) is the smallest record that is true: these decisions follow from the item and the receipt, not from
a choice among accounts, and the stop's queue shows why nothing was left.

**Consequences.** The decision log holds a run from its first dispatch to its stop; filtering by the run's name as the
item shows only its stop. The run's ledger and the store's `runs` and `run_items` are unchanged. Replay (S-76) sees
the new kinds; only `dispatch` and `wait` are choices it can judge again.

**Affected items.** B-02; S-42 and D-48 (the decision log now holds what the ledger holds); S-36 (shows the new kinds);
S-75 (their inputs); S-76 (replays the log); S-43 (its stops are logged the same way).

**Reconsider** when Greg wants outcomes filed under the account that ran them, or S-76 needs more inputs on these.

## D-54 · How does S-55 put each figure down to an account and a commit, read tiers and cooldowns, and how few items are too few? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-11, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** A period is the time after now minus its days, up to and including now; a session
> is in it when it ended in it, and an event when it happened in it. Each item event is put down to the item's latest
> session that ended at or before it, and so to that session's account and commit: a completion to the session that
> closed the item, a hand-off to the session that stopped, an escalation to the second failing session. A completion's
> tier is the one its latest dispatch decision's inputs read (S-75), untiered or never dispatched as tier 2. A first
> attempt is an item's first session; it succeeded when the item closed with no other session, hand-off or escalation.
> Escalation and hand-off rates count items out of the items the account's sessions worked on. An escalation is the
> failure that makes an item's second at one tier, so a tier-3 park counts too. A cooldown is each inferred full-window
> figure S-27 stores, from its time to its reset, put down to the account's latest session before it began; only its
> time inside the period counts, an overlap once. A set of figures with fewer than 3 items reads "too few items" for
> every rate and for tokens per completed item, and still gives its counts.

**Context.** SPEC names the figures but not how a figure that spans accounts is shared out (an item handed off from
one account and closed on the other, or escalated off one and closed on the other), where an item's tier is stored, how
a cooldown is kept after it ends, or what "too few items" means. Sessions record their account and commit (S-21), but
not their tier; cooldowns are kept only while running, except for the inferred usage figure each one writes.

**Options considered.** For sharing out: (1) each event to the session it follows (chosen); (2) everything to the
account that closed the item, which credits the second account with the first one's hand-off; (3) each figure split
pro rata, which no count can then be checked against. For tiers: (a) the dispatch decision's inputs (chosen); (b) the
queue as read now, which forgets the tier an item had when it ran. For first attempts: (x) the item's first session
(chosen); (y) completed items closed in one session, which never counts a first failure against the account that
failed. For the minimum: (i) 3 items for a whole set of figures (chosen); (ii) 5, under which neither account's week
in the fixture month shows a rate; (iii) a minimum per rate's own count, which shows one rate of a commit and hides the
next.

**Reasons.** (1), (a) and (x) each read a figure from one stored record with no guess, and put a failure or a hand-off
on the account and commit that ran into it, which is what a comparison of commits needs. (i) is the smallest count
that is not one or two samples, and one rule for the whole set reads plainly in the view.

**Consequences.** A completion's account and commit can differ from those of the item's first attempt. A commit's
figures can show counts but no rates. A cooldown with no session before it is in its account's figures but no
commit's. S-60 takes its median and minimum from `MetricsQuery`, so its "too few sessions" uses the same 3.

**Affected items.** S-55; S-56 (shows "too few items" as such); S-60 (the median and the minimum); S-65 (checks
improvements against these figures); S-91 (computes them live).

**Reconsider** when Greg names a minimum, or wants a hand-off or an escalation counted against the account that
closed the item.

## D-55 · Which merge-queue status does Croisquessein read, and what does it show of a queue? — RESOLVED

> **RESOLVED 2026-12-11 by Greg: only Lockkeeper's status file, `queue-observation-v2.json` (schema
> `lockkeeper-observation/v2`), which each Lockkeeper runner writes. No backwards compatibility:** Croisquessein reads
> neither the old runners' `queue-owner-observation/v1` files nor any queue command, so a queue still on its old runner
> is not followed through the file until it moves to Lockkeeper. In his words: "we haven't started using either of
> these tools yet so let's not put too much work into making them backwards compatible." **The split between the
> apps:** Signalbox Control shows the runners (state, batch, gate stage, lease slot, waiting and held members, last
> red, prose lane; its S-75 to S-82). **Croisquessein shows only each item's journey to master**: queued, which batch,
> gating with the stage, landed, or rejected with the failing test ids and log, and uses it to act: a rejected item
> goes back to a worker with its branch, failing tests and log. It builds no runner panel.
>
> **What was rejected and why.** [D-43](#d-43--how-does-s-41-read-an-outcome-from-a-receipt-what-follows-the-merge-queue-and-where-do-its-states-and-repair-items-live--unattended-agent-decision)'s
> Settings → Runs → Merge queue command printing every entry (an unattended agent decision by Kiro for S-41): a
> second contract for a status Lockkeeper already publishes as a file, with no command anywhere to fill it. Reading
> v1 from the old runners beside v2 from Lockkeeper until the last queue moves: two readers and two fixture sets kept
> for tools nobody uses yet. Croisquessein drawing a runner (its batch, lease slot or prose lane): that is Control's
> view (Signalbox D-39), and two apps drawing it would give two answers to one question.

**Planned under this ruling** by the session that recorded it, not Greg's words. A repository whose queue is not on
Lockkeeper (no status folder set for it) keeps only the check S-41 already makes: a queued item there is confirmed by
a fetch and `git rev-list --count origin/master..HEAD` printing 0 in its worktree, and is otherwise left waiting,
named "not followed: not on Lockkeeper". It is never a failed landing and never a repair item, since nothing reports
a rejection. A queue that rebases a branch before landing it gives new commits, so this check confirms only a landing
the runner fast-forwarded; such an item waits for a person (S-52 requeues or drops it). That is the cost of no
backwards compatibility, accepted here. An item is matched to Lockkeeper's `items[]` by its branch
(`croisquessein/<item>`, S-19), the key Lockkeeper's queue uses (`refs/queue/<branch>`).

**What it supersedes.** D-43's merge queue clause; [SPEC.md](SPEC.md#outcomes)'s `queued` and `landed` rows and its
Integration line on landing, rewritten the same day with a new [Merge queue landings](SPEC.md#merge-queue-landings)
section. S-41 stays landed and unreworded while S-94 replaces its reading of the command and S-95 removes the command.

**What it blocks:** nothing. It adds F-24 and S-94 to S-97, and S-92 now also waits on S-94. How each repository's
status file is found is [D-56](#d-56--how-does-croisquessein-find-each-repositorys-lockkeeper-status-file--open); where
a rejection's log comes from is [D-57](#d-57--where-does-a-rejected-items-log-come-from--open).

**Affected items.** S-41 and D-43 (their command removed by S-94 and S-95); S-92 (follows a Lockkeeper status file,
not a merge queue entry); S-67 (its failed-check repair items go back to a worker through S-97 too); S-85 (a landing
the file confirms lets the worktree go, as any confirmed landing does).

## D-56 · How does Croisquessein find each repository's Lockkeeper status file? — RESOLVED

> **RESOLVED 2026-12-11 by Greg: A,** one row per repository in Settings → Runs → Merge queues, its Lockkeeper `key`
> and `home` folder: the same shape as signalbox-control D-40, kept in Croisquessein's own settings.
>
> **What was rejected and why.** B, reading Signalbox's runner file: one list, but Croisquessein would depend on a file
> Signalbox's setup owns. C, deriving it from the checkout: ties Croisquessein to a folder Lockkeeper has not fixed.

**What it blocks:** `S-95`, setting each repository's status file. S-94 takes the folder as a value and does not wait.

Croisquessein follows one item at a time, and knows its repository as the queue names it (`owner/name`) and its
worktree, but not where that repository's runner writes `queue-observation-v2.json`. Lockkeeper's SPEC §7 places the
file under the git common directory without fixing the folder (its §6.2 puts the event journal under
`<common>/lockkeeper/`), and each publication names its queue in `source.key` (Lockkeeper D-12), a name like
`glass-darkly`, not `owner/name`. Signalbox Control has the same question as its D-40, still open; the two answers
should agree.

- **A (recommended): one row per repository in Settings → Runs → Merge queues: the queue's repository name, its
  Lockkeeper `key`, and `home`, the absolute folder holding `queue-observation-v2.json`.** The `{key, home}` pair is
  the one Signalbox D-40 recommends, so one line of setup describes a queue to both apps. Croisquessein opens exactly
  `<home>/queue-observation-v2.json`, read-only (no symlink, a regular file, at most 1 MiB plus one byte read), and a
  publication whose `source.key` is not the row's key is an identity mismatch, never followed. A repository with no
  row is not on Lockkeeper ([D-55](#d-55--which-merge-queue-status-does-croisquessein-read-and-what-does-it-show-of-a-queue--resolved)).
  Cost: a row per queue as it moves. If Greg rules Signalbox D-40 another way, S-95 follows that ruling's shape.
- **B: read Signalbox's runner configuration file**, named in Settings, plus a key per repository. One list for both
  apps, but Croisquessein then depends on a Signalbox file and its format, which [D-01](#d-01--is-croisquessein-part-of-signalbox--resolved)
  keeps apart.
- **C: derive it from the repository's checkout** (S-80): its git common directory plus Lockkeeper's folder. Nothing
  to set beyond the key, but it depends on an in-directory path Lockkeeper's spec has not fixed, the reason Signalbox
  D-40 does not recommend it either.

## D-57 · Where does a rejected item's log come from? — RESOLVED

> **RESOLVED 2026-12-11 by Greg: A,** Lockkeeper's v2 names the red gate run's log, as an absolute path on `last_red`.
> Lockkeeper's S-12 brief was amended the same day, before it was built, to carry the field.
>
> **What was rejected and why.** B, reading Lockkeeper's event journal: a second private format to depend on. C, no
> log: every repair worker would rerun the gate to find what the queue already recorded.

**What it blocks:** no slice. S-94 copies whatever log the file names and S-97 passes the repair item on as it is;
this decides whether a repair worker gets a log at all.

Greg's ruling ([D-55](#d-55--which-merge-queue-status-does-croisquessein-read-and-what-does-it-show-of-a-queue--resolved))
sends a rejected item back to a worker with its branch, failing tests and log. Lockkeeper's SPEC §6.5 rejects a member
"with the test ids and the log", but the v2 document its S-12 defines (not built yet) carries the failing test ids on
`last_red` and a free-text `detail` per item, and no log or log path. Croisquessein reads only the status file; it
never calls Lockkeeper.

- **A (recommended): Lockkeeper's v2 names the red gate run's log with the rejection, as an absolute path on
  `last_red` (for example `log`), before its S-12 lands.** Croisquessein copies it into the repair item. Cost: one
  field on a schema nobody publishes yet, raised as a Lockkeeper item, since this repository cannot change it.
- **B: Croisquessein reads the rejection event from Lockkeeper's event journal** under the git common directory. No
  Lockkeeper change, but a second file whose format Lockkeeper has not fixed, against its SPEC §7 ("Croisquessein reads
  the file").
- **C: no log.** The repair worker gets the branch, the failing test ids and the item's `detail`, and reruns those
  tests itself (the gate contract's `--only` makes that cheap). Nothing to change anywhere, but short of the ruling.

Until this is answered, S-94 records an empty log, shown as "not published by the queue".
## D-58 · Where does S-60 read a session's class, tool calls and lease time, and how does it judge a median of zero? — UNATTENDED AGENT DECISION
> **Unattended agent decision, 2026-12-12, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** A dispatch decision's item inputs now record the item's class (`class`, its rank)
> beside its tier, and S-60 judges a session by the class and tier of the item's latest dispatch at or before its
> start, untiered as tier 2. The session record gains `toolCalls`, counted from the session's tool call events at
> capture, and `leaseHeldSeconds` and `leaseWaitedSeconds`, which nothing fills yet. A figure a record does not hold is
> not compared; a session with no recorded class compares nothing and says "class not recorded". A median of 0 raises
> no flag. An escalation or a hand-off is put down to the item's latest session that ended by then, as D-54 does. Each
> session's evaluation is stored as one row of a new `friction` table, replaced by the next evaluation.
**Context.** S-60 compares tokens, duration, lease time held and waited, and tool calls with the median of the same
class and tier, but the stores hold none of class, tool calls or lease seconds: a session record holds tokens and
duration, the dispatch decision holds the tier (S-75), and the runaway monitor (S-23) keeps only the strongest lease
use it saw. Lease seconds would have to be summed by the monitor's checks in `RunawayMonitor.swift`, which SAFETY's S-81
holds in flight. SPEC says "over its factor" without saying what a median of nothing is a multiple of.
**Options considered.** For the class: (1) on the dispatch decision's item inputs (chosen), where the tier already is;
(2) on the session record, which would need the item threaded through every capture. For lease time: (a) optional
record fields, compared when present and filled by the monitor later (chosen); (b) wait for S-81 and sum them in the
monitor now; (c) leave lease time out of S-60. For a median of 0: (i) no flag (chosen); (ii) any figure over 0 is a
flag, so every lease wait in a class that usually waits for none is flagged.
**Reasons.** (1) records the class with no new plumbing, and an older decision still decodes without it. (a) keeps
S-60 off a file another lane holds and is undone by dropping three optional fields; the comparison is already tested
over fixture records that hold them. (i) keeps a flag meaning "far over usual" rather than "not zero", which a
recurrence (S-62) would otherwise count on every item.
**Consequences.** Until the runaway monitor fills the lease fields, a live session raises no lease flag; its tokens,
tool calls, duration, escalations, hand-offs and failed or crashed exits are flagged. Sessions dispatched before this
change have no class and compare nothing. A class whose median lease wait is 0 never raises a lease-wait flag.
**Affected items.** S-60; S-23 and S-81 (the monitor that would sum lease seconds); S-62 (counts these flags); S-65
(checks against the same figures); S-91 (runs the evaluation when a session is captured).
**Reconsider** when a SAFETY slice adds lease seconds to the monitor's capture, or when Greg wants a figure over a zero
median flagged.

## D-59 · How does S-43 recognise a hard ask, count escalations and failed landings, and wait while rows wait on a ruling? — UNATTENDED AGENT DECISION

> **Unattended agent decision, 2026-12-12, made by Kiro during an unattended `/work-project` run. It is not Greg's
> ruling and records no approval.** A hard ask is a line of the worker's receipt holding a hard-ask pattern, `Hard ask:`
> by default, set in Settings → Runs beside S-41's outcome patterns (`runs.stops`). It stops the run after the item's
> own outcome has been acted on, naming the item and the line. A queue row needing the maintainer is left to S-44,
> which defines maintainer rows. Two escalations in a row are two consecutive items of the run whose own outcome is
> `escalated`; any other end, a runaway park included, starts the count again. A landing failed twice is the same item's
> `failed landing` step twice in one run. While nothing is eligible and a row waits on a ruling (the order's
> `waits on decision` reason), the run rechecks every 30 minutes by default, kept within SPEC's 30 to 60, each recheck
> a `wait` in the log under the run's name, and stops 12 hours after the first recheck began.

**Context.** SPEC.md's stop conditions name a hard ask's kinds (money, permanent deletion, publishing, a product
ruling with no precedent) and S-43 says it arrives as the worker's outcome or a queue row needing the maintainer,
never inferred from free text by a model. S-41's outcome patterns have no hard-ask outcome, and the work-source format
has no field marking a row as the maintainer's. SPEC does not say whether consecutive escalations or a twice-failed
landing count across runs, or when the 12 hours start.

**Options considered.** For the hard ask: (1) a receipt pattern of its own, read beside the outcome (chosen); (2) a
ninth `Outcome`, which changes S-41's outcome reading, its settings and every switch over it; (3) a new work-source
field, which changes the command's format for every adapter. For the counts: (a) within one run (chosen); (b) across
runs from the store, which stops a fresh run at its first item for yesterday's failures. For the wait: (x) 12 hours
from the first recheck of the current wait, reset once anything is eligible (chosen); (y) 12 hours from the run's start.

**Reasons.** (1) is the smallest change that meets "the worker's outcome" literally: the receipt says it in its own
words and Croisquessein matches them mechanically, and the item's other outcome is still acted on. (a) keeps each
run's stop about what that run saw. (x) is SPEC's "a wait … for up to 12 hours".

**Consequences.** A receipt can carry both an outcome and a hard ask; both are acted on, the outcome first. The
recheck interval and hard-ask patterns are stored but not yet shown in Settings. A run that stops on a hard ask
notifies no one until S-53.

**Affected items.** S-43; S-44 (maintainer rows in the gate); S-53 (notifies the stop); S-87 (the agent's runs stop
the same way).

**Reconsider when** Greg names a hard-ask format, or the work-source format gains a field for rows needing him.
