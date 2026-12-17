# Native workspace design

Keep work reachable after it leaves a queue, a session ends or someone answers a question.
This is the planned [v1.4.0 contract](../SPEC.md#workspace-redesign) for the native SwiftUI apps.
Implement the [lane](lanes/WORKSPACE.md) incrementally with real service state. Keep existing routes
usable until their replacements land. Never ship simulated starts or sample results.

## Layout

Use the [design system](DESIGN.md) and native system type. Blend the toolbar into the content
background as in Metrics. Separate it with a fine rule, allowing about 12 points above and below
its controls. Leave space for system controls at both ends. Use a lavender sidebar about 173 points
wide with labelled symbols, a tinted selection and a leading accent. Aim for 21 points of content
padding. Use indigo actions, green success and amber waits with a symbol and words for each status.
Use light panels on a cool off-white ground and violet panels on deep indigo in dark mode.
Retain provider and tier hues, app mark, meaningful motion and reduced-motion alternatives.

Show the project title, total, ready and waiting counts and **Work project** above an underlined
Queue / Lanes / Roadmap strip. Keep a full line of breathing room around dividers. Use a list to
inspector ratio near 1.38 to 1, a 17-point gutter and at least 270 points for detail. When that
doesn't fit, replace the list with detail and a labelled return action. Use title-first rows with
ID, lane and state below. Keep search and filters in view. Show the visible range and total with
named previous and next actions. Adapt page size to the available space. Preserve row focus.

The inspector shows ID and state, wrapping title, lane, release, kind, Brief, Done when, Waiting for,
Unblocks and evidence. Use **Work this item** for a ready item, **View session** while running and
**View result** after completion. Show a blocked item's next step. Group rows show totals and
next candidate with Work lane, Work version or Work group beside them. Offer work by selected kind.
All Work actions lead to review. Show a clear Back action without starting anything.

## Sidebar and screen ownership

| Group | Destination | What belongs here | Presentation |
|---|---|---|---|
| Workspace | **Overview** | Which projects need attention, what’s running or scheduled, service health, available accounts, last refresh and the morning summary. Each count opens the matching list. | Add. Show exceptions first. Restore the last project on return. |
| Workspace | **Projects** | All projects, favourites, cross-project search, then Queue, Lanes and Roadmap. Open item details, blockers, proposals, dispatch and results here. | Add pinned shortcuts below Projects, a Results filter and lasting item links. |
| Workspace | **Sessions** | Active runs, scheduled starts, current workers, checkpoints, hand-offs, live output, resource waits and stop controls. | Show multiple workers in a run. An empty view links to Activity. |
| Attention | **Inbox** | Every unresolved intervention. Rank by work blocked and age. Show the reason and an action. | Replace “Needs you” with the full inbox. Count distinct requests once. |
| Attention | **Decisions** | Questions and human rulings by project, with open and answered views. Show recommendations, alternatives, custom answers and discussion. | Inbox and Decisions open the same record. |
| Attention | **Activity** | What happened and why. Runs, routing, attempts, outcomes, completed work and recorded answers. Filter by project, run, item and account. | Rename the existing Decision log. Group events by work item and attempt. Preserve exact technical evidence in expandable detail. |
| Management | **Accounts** | Availability, usage, reset, reserve, workers, configuration checks, rules, pause and resume. Remote build capacity belongs in a separate section here. | Retain equal cards. Labels and verified identity where available. Explain missing data and why a provider cannot take work. |
| Management | **Metrics** | Seven and thirty day performance, costs, configuration comparisons, escalations and improvement results. | Link each result to its underlying activity. |
| Management | **Configuration** | Source, generated rules, tool checks, commit history, integrations, worker policy and project setup. | Restore current Config capabilities and consolidate technical setup. |
| Management | **Settings** | Background service, connected devices, notifications, quiet hours and morning summary time. | One set of controls accessible from the sidebar and the standard Mac Settings command. |

**Keep the sidebar visible by default on Mac.** Collapse favourite projects before hiding destinations. On iPad use a collapsible sidebar with labelled rows. At narrow widths, retain the selected project above detail and show Back. Keep project selection separate from destinations.

### What follows the user between screens

- The header identifies the active host and the last successful refresh. Keep the Metrics background treatment. A running or scheduled indicator opens Sessions. Hide idle run setup outside dispatch. Preserve a way to stop active work from anywhere.
- Remember project, filters, sort, selection and scroll position per host. Search by project and item, since different projects can both have B-26. When a dependency sits outside the filter, open its detail with Back to the exact previous selection.
- A durable item page opens from the queue, a notification, a session, a question or a historical event. If the row has left the queue, show its saved outcome. If evidence is unavailable, say so and offer history. Never silently land at the top of a list.
- Keep one primary action in each item header. Use text or an icon with an accessible name. No trailing ellipses. Avoid hover-only controls. Keep shortcuts such as right-click and account drops on Mac, with equivalent visible actions on touch.

## Work and results

**Projects → Queue** shows the actual ranked work, including why an item comes next, eligibility, blocked dependencies and account readiness separately. Show source age and failed reads. Searching or sorting never changes dispatch order. Preserve class, severity, lane, release, size, complexity, routing hints, tier override, park and unpark. Show the brief, completion criteria, affected files, source, waits and work unlocked.

**Projects → Lanes** groups actual declared lanes. Work types such as Issues and Slices are independent filters. **Roadmap** groups releases and features, including future, parked and unversioned items. Separate a release’s progress from the open queue. Do not count a parent feature again as a completed slice. The current queue alone cannot supply full roadmap history, complete briefs or all lane owners. Add those fields at the source before claiming complete coverage.

**Review dispatch** opens for project, version, lane, work type or item. Show the exact target, eligible and excluded work, first candidate, account choice, collisions, worker limit and stopping rule. Automatic account selection and explicit local choice share this screen. Include the current manual, attended and unattended modes, count or time limit, schedule at a reset, and cancel scheduled work. Keep advanced model, effort, cost, fallback and override details behind disclosure. Never silently widen an exhausted scope. Only offer a scope once execution enforces it on every claim.

**Run review** belongs to Sessions. Before the first item show owed rulings, human actions, plan and limit together. At milestones show the summary, acceptances and Continue, Replan or Stop. Inbox links back to the same review. Distinguish stopping a worker cleanly, stopping the run after current work, stopping now and pausing new work. Show the reason when the run ends.

**Results** is a project filter with a link from Activity. Preserve all nine worker outcomes.

| Outcome | Primary destination and next step |
|---|---|
| Landed | Item → Result. Separate a worker report from verified landing. Keep unconfirmed, refused and failed checks visible. |
| Queued | Item → Landing. Queue place, branch ahead, batch, check stage, elapsed time, failure and log. Rejection links to the repair attempt. |
| Pull request | Item → Landing. Show review link, checks, branch updates and merge verification. Route a human merge request to Inbox. |
| Held | Project → Results. Group tracker-only changes awaiting a combined landing at a milestone. |
| Built | Inbox → Acceptance. Inspect the branch and evidence, including any dependency preventing landing. |
| Blocked | Item → Blockers. Link prerequisite, affected work and any intervention needed. |
| Deferred | Decisions → Question. Show what will resume once the project confirms the answer. |
| Escalated | Sessions → Attempt for automatic escalation. Inbox when human help is needed. |
| Failed | Activity → Attempt for evidence. Inbox only when an action is owed. |

Keep parked, withdrawn, stopped, unknown and reconnecting states explicit. Link the same execution across devices. The merge queue remains owned by its repository. Signalbox owns the runner dashboard. Croisquessein shows the wait and result for this item.

## Attention without duplication

| Current Inbox kind | Open this surface | Action or resolution |
|---|---|---|
| Deferred decision | Decisions → Question | Choose a recommendation or alternative, write a ruling, or discuss in a linked session. |
| Gate digest | Sessions → Run review | Review outstanding actions and continue, replan or stop as applicable. |
| Built | Projects → Result | Review evidence and accept or send back under the project’s policy. |
| Runaway stop | Sessions → Stopped attempt | Inspect last output, changes and stop reason before requeueing. |
| Hand-off limit | Sessions → Hand-off history | Review previous attempts and decide whether to retry or drop. |
| Tier failure | Projects → Item | Inspect failure, change tier where allowed, requeue or drop. |
| Failed canary (configuration check) | Configuration → Tool health | Explain the failing check and link to repair or rerun it. |
| Improvement candidate | Inbox → Improvements | Show repeated evidence, accept and file or drop with a reason. Follow filed work in Projects and its effect in Metrics. |
| Awaiting merge | Projects → Landing | Show what requires the maintainer and follow confirmation. |

Only show actions valid for the request. Keep last output and change summaries on the host. For human decisions, use one record across Inbox and Decisions. Mark an answer as sending, awaiting confirmation, confirmed or failed. A typed answer alone never unblocks work. Keep discussion attached to the question. Automatic routing choices belong exclusively in Activity. The Inbox badge counts all actionable requests. Decisions can show its subset inside the page.

## Management and the surrounding app

**Accounts** shows reported, estimated, inferred or unavailable usage, cooldowns and the next reset. A missing reading is different from zero. Include capacity profiles, weekly pacing and the reason a worker was skipped. If both providers are unavailable, show that on Projects before dispatch. Keep the provider setup check accessible here and in Configuration via one action. Remote build queues show running, waiting and capacity by runner kind. Hide unused capacity details behind setup.

**Configuration** is the home for how work runs. **Settings** is the home for how this installation behaves. Reuse the same editor for shortcuts. Preserve all current settings sections, using the inventory below.

| Home | Existing controls |
|---|---|
| Configuration → Tools and rules | Command-line tool discovery, configuration source and targets, generated files, automatic refresh, rerender and checks |
| Configuration → Project sources | Queue and decisions commands, decision writer, checkout folders, worktree locations and prompt templates |
| Configuration → Execution | Worker pool, model and effort policy, environment allowlist, clean stop, runaway thresholds, capture and resume |
| Configuration → Landing | Outcome recognition, pull request commands, merge queue status locations, held results |
| Configuration → Integrations | Remote build queue and improvement filing commands |
| Accounts → Rules | Usage sources, limits and account selection order |
| Settings → Mac and notifications | Login service, permission, quiet hours and scheduled summary |
| Settings → Connected devices | Separate host controls for enabling access, enrollment, status and revocation. Client controls for pairing, reconnecting and changing hosts. |

**Metrics** shows items by tier, first-attempt success, escalation, hand-offs, usage per completion, cooldown time and runaway stops. Keep old account totals distinct from worker-stage accounting. Attribute attempts to actual models, include failed and unresolved work and flag missing cost data. Configuration history links to matched comparisons. Improvements show baseline, observed effect and the existing mark-landed action. Replay opens from a previous run in Activity. Show the alternative settings and changed reasons without changing production. The replay engine has a developer command. Use the same engine from Activity.

**Outside the window** retain the menu bar’s running, idle, attention and cooling states, usage, next reset, best account, inbox count, active sessions, pause all, open app and unattended start. The Mac notification opens its exact request or result. Morning summary opens Overview. Keep permission requests explicit. App quit and background work remain independent. Preserve developer commands, capture tools, test fixtures, documentation and branding outside the sidebar.

## Host and device limits

| Surface | Studio in local mode | Remote Mac and iPad under current permissions |
|---|---|---|
| Projects | Full local work, review and history | Studio queue and recent outcomes, one eligible item per dispatch, Studio selects account |
| Sessions | Full output, local working folder, run and session controls | Active session summary, resource wait and stop one identified session cleanly |
| Accounts | Rules, usage, readiness, checks and pause | Reported capacity and pause or resume new account work |
| Settings | Service, notifications and host administration | Connection, host selection and client status only |
| Overview, Inbox, Decisions, Activity, Metrics, Configuration | Full proposed local destinations | No assumed full access. Show only summaries derived from allowed data. Keep unavailable tools out of the remote sidebar and explain the scope near the host selector. |

Show disconnected, stale, rejected, incompatible and genuinely empty states separately. Disable actions on stale data. On uncertain dispatch show pending or unknown and reconcile before offering another attempt. Changing host or losing trust clears old data. Keep commands, raw output, prompts, credentials and local paths private to the host.

### Settings registrations

| Proposed editor | Current section names in source |
|---|---|
| Configuration → Tools | `CLISettingsSection`, `ConfigSettingsSection` |
| Configuration → Projects | `WorkSourceSettingsSection`, `DecisionToolSettingsSection`, `WorktreeSettingsSection`, `PromptSettingsSection`, `CheckoutSettingsSection` |
| Configuration → Execution | `RunSettingsSection`, `RunWorkerSettingsSection`, `WorkerPolicySection`, `EnvironmentSettingsSection`, `RunCaptureSettingsSection`, `RunResumeSettingsSection`, `RunawaySettingsSection` |
| Configuration → Landing | `PullRequestSettingsSection`, `RunOutcomeSettingsSection`, `MergeQueueSettingsSection`, `HeldSettingsSection` |
| Configuration → Integrations | `RemoteCISettingsSection`, `ImprovementSettingsSection` |
| Accounts → Rules | `UsageSettingsSection`, `AccountRulesSettingsSection`, `AccountOrderSection` |
| Settings → Service and notifications | `NotificationSettingsSection`, `ServiceSettingsSection` |

RemoteSettings is mounted separately by the Mac app. It belongs under Connected devices.

## Verification

Use Swift Testing with the in-process service and FakeProcessRunner from
`Tests/CroisquesseinUITests/MainWindowModelTests.swift`, TempRepo and ManualClock from
`BoardActionsTests.swift`, and the fake clients in `RemoteModeTests.swift` and
`Tests/CroisquesseinRemoteUITests/RemoteBoardPresentationTests.swift`. Use local Git remotes
and fixture commands only. Pass supplied, missing and malformed metadata through the actual adapter.
Document each optional field in [adapter contracts](ADAPTERS.md). Keep partial sources usable.
No slice requires a new command in another repository or claims that external producers supply
the extensions. Never parse trackers inside the app.

Run each brief's filtered package command inside the maintainer's build lease when available,
then use [the dev tool](DEVELOPMENT.md#captures) with the brief's view and fixture. For example,
run `swift run croisquessein-dev capture --view workspace-130 --state Tests/Fixtures/state/workspace-130.json --appearance light --out "$OUT"`
with OUT set to a private evidence directory. Repeat in dark and for each designed variant.
Use the actual view components for headless capture. Add distinct fixture variants as needed.
Follow [repository verification](../CLAUDE.md#verification) including the full code gate and
attach sanitized pairs to the pull request. No real account, release, or installed dispatch proof
belongs in this lane. AppKit menus, native focus, VoiceOver and physical touch need separate
observations because a rendered bitmap cannot establish their behaviour.

### Walkthrough

- Check wide and narrow Mac layouts, larger type and landscape iPad where permitted. Keep touch
  actions at least 44 points high. Confirm keyboard access, spoken labels, focus order, readable
  dividers and complete reset and status text with stale data and long translations.
- Seed a multi-page queue with duplicate IDs across projects, a long urgent title, a blocked row
  and a closed result. Find by ID, open the full brief, follow a hidden prerequisite, go Back,
  inspect two unavailable accounts and return in place. Correct one fixture check, review a
  bounded start and follow that execution through verification and landing after queue removal.
- Seed all intervention kinds including a question without options. Discuss, answer, lose a reply
  and confirm from the source. Reopen the answer after the request disappears. Check an idle
  Sessions page beside nonempty history and compare zero, singular and plural chart labels.
- On each remote shell repeat the permitted single-item path with stale and interrupted reads.
  Check that private host details never cross the connection. Preserve the separate installed
  proof under [D-62](decisions/D-62.md) and the [parked work](../SLICES.md#parked) under D-61.

### Scoped coverage

Commit the candidate including tracker updates. Fetch and rebase onto the intended base. Pick the
existing Swift Testing suites exercising each touched area, including borrowed files.
For example, for an Inbox change that adds Workspace143Tests, start with

```sh
python3 test/workspace_coverage.py --base origin/master \
  --suite InboxTests --suite InboxViewModelTests --suite MainWindowModelTests \
  --new-suite Workspace143Tests
```

Repeat `--suite` for all other affected suites. Use the suite type name, not a regex or
a module. Existing suites run on both trees. Only a genuinely new suite can use
`--new-suite` and run on the candidate alone. Note that addition alongside the figures.
Use `--head <commit>` to compare an intermediate commit. The helper requires Swift Build
and a full Xcode. It runs the instrumented tests through the maintainer's lease when
installed. Keep the full landing gate and each brief's checks.

The printed directory contains the selected suites, test counts, tool settings and
per-file line counts. Report the before and after figures for every changed Swift file
in Sources. Inspect low or missing coverage for omitted suites. App targets need
separate evidence. A failure, skipped suite, empty run or incomplete report is
inconclusive. Never extract a baseline from leftover profiles.

Only a successful result for the same Git tree, suite set, runner, settings, platform,
SDK and toolchain can supply a baseline. A fresh candidate run invalidates its old entry
before starting. Local cache files live in BuildDrive scratch, or under build on other Macs.
