# Everyday reliability · v1.6.0

A person should be able to see what needs attention, act on the right work and find
the result without guessing which project, window or attempt they are looking at.

Start from the fetched branch. At `c95f051`, [registration](issues/B-12.md),
[one main window](issues/B-43.md), [title bar colour](issues/B-44.md) and
[editor width](issues/B-45.md) had landed. Preserve them. Registration was observed
on an installed build. Light chrome and actual scrolling still need native evidence.
A rendered form can omit the live editors, toolbar and attached sheet entirely.

## What has to change

The last walkthrough closed with 23 of 23 slices merged. In the 900 × 450 example
the queue still showed one of nine items. The installed Sessions page offered three
results without the project or title. A check that calls navigation methods directly
can return to the right row while leaving keyboard focus somewhere else.

1. **Reproduce the bad day first.** Start with a failed account check, two projects
   sharing an item number and a question with no options. Save the first failure at
   each step. Record the action, expected result, actual result, severity and owner.
2. **Make each choice trustworthy.** Show what can run and why. Make setup reachable
   from the same window. Show at least three short rows together at compact size and
   name the project before starting work. Cancel must send nothing.
3. **Follow one job home.** Confirm once, answer the intended question, find the
   attempt after it leaves the queue and return to the original selection. Interrupt
   the remote connection and verify which host received the action.

Show the first working local journey as soon as setup, start and history meet.
Do not wait for the remote checks to report local failures. File newly discovered
problems against the step that revealed them. Block the final replay on any wrong
target, duplicate start, lost edit, inaccessible required control or dead end in
that journey. Repeat failed steps on the repaired build and report any remaining
limitations beside the result.

## Execution order

Select **v1.6.0 RECOVERY** explicitly. Start at [S-187](slices/v1.6.0/S-187.md).
For each row dispatch the open issue records first to their named lanes, then take the
[eligible slice](slices/v1.6.0/) in [RECOVERY](lanes/RECOVERY.md). A slice-only run
will stop at open issues. Use one pull request per issue or slice. Verify merged state
before handing over. Reproduce against current master first. If already repaired, add
only missing proof and reconcile the original issue. Integration slices own the journey
across controls. Never implement the same repair twice.

| Before | Issue owner and action |
| --- | --- |
| S-187 · Baseline | Record the failures below before changing the app. Keep a failing observation as evidence. |
| S-188 · Readiness | CONFIG [B-09](issues/B-09.md) distinguish watcher starvation from the canary reuse already in B-21. PROJECTS [B-41](issues/B-41.md) count only usable accounts. |
| S-189 · Selection | WORKSPACE [B-27](issues/B-27.md) prevent duplicate starts during landing. REMOTE-HOST [B-24](issues/B-24.md) withhold starts without templates. |
| S-190–191 · Setup | Preserve the occupied single-Settings draft until handoff. Its branch name reserves no issue. Verify all entry and return routes against [the inventory](WORKSPACE.md#settings-registrations). |
| S-192–193 · Browse and run | PROJECTS [B-39](issues/B-39.md) check the compact rank and ID added in S-186 and restore missing project context. WORKSPACE [B-31](issues/B-31.md) make fixture stops deterministic. |
| S-194 · Questions | WORKSPACE [B-29](issues/B-29.md) distinguish equal decision numbers. PROJECTS [B-42](issues/B-42.md) remove impossible answer prompts. |
| S-195–196 · Attempts and return | FOLLOWUP [B-36](issues/B-36.md) fit minimum width, [B-38](issues/B-38.md) fit expanded events, [B-37](issues/B-37.md) return to Activity, [B-40](issues/B-40.md) return to Inbox. Recheck each after the preceding change. |
| S-197 · Request receipt | REMOTE-HOST [B-33](issues/B-33.md) searchable safe labels and [B-22](issues/B-22.md) precise setup waits with compatible peers. |
| S-198 · Reconnect | REMOTE-MAC [B-10](issues/B-10.md) stale header then [B-19](issues/B-19.md) compact connected header. REMOTE-ACCOUNTS [B-08](issues/B-08.md) both reset units. |
| S-199 · Repeat | Recheck every affected journey on one candidate. Include corrections found during the baseline. |

Start disjoint issue work after the baseline. Keep these separate tracks moving without
holding up the fixture path. Report each outstanding restriction alongside the final walkthrough.

- SAFETY [B-26](issues/B-26.md) awaits [D-65](decisions/D-65.md). Once ruled, reproduce a
  stopped worker with a commit, unpark it and verify the chosen retry and preservation of edits.
- FOUNDATION [B-15](issues/B-15.md) verify a second signed install reads the first disposable
  enrollment without interaction. B-28 build signing and B-12 registration cannot prove this.
  REMOTE-MAC [B-20](issues/B-20.md) trace a real client tap through host receipt only in the
  separately authorized [S-128](slices/v1.2.0/S-128.md) run. Keep S-129 and parked work separate.
- WORKSPACE [B-35](issues/B-35.md) replace fragile fixture polling after B-31, preserving test limits.

## Native matrix

S-187 supplies `./test/recovery-window.sh "$APP" "$RUN"`. Use a verified installed copy
of the candidate in a disposable location, never replace the user's installation.
Record revision, bundle path, agent identity and fixture inputs. Use a fresh private run
directory, local Git remotes, fixture executables and [isolated service](DEVELOPMENT.md#runtime-state).
Start `croisquessein-dev service` with explicit `--app`, unique `--label`, `--store`,
`--home` and a fixture `--request` first. Verify its response before opening the same app
with `-CroisquesseinStoreFolder` and `-CroisquesseinServiceLabel` matching that service.
Abort on mismatch. Quit only that instance and boot out only its isolated label.
Never use production accounts, credentials, login changes, provider commands or live dispatch.
The script does each of these steps. Copy the built app into a fresh run folder and pass both:
```sh
cp -R build/dd/Build/Products/Debug/Croisquessein.app "$EVIDENCE/app/"
APP="$EVIDENCE/app/Croisquessein.app" RUN="$EVIDENCE/run-1"
RECOVERY_VIEW=config RECOVERY_APPEARANCE=light ./test/recovery-window.sh "$APP" "$RUN"
./test/recovery-window.sh --stop "$RUN"
```
It refuses (exit 64) the app's own label, a label launchd already holds, another bundle, an
installed location, a build other than this checkout's, a missing fixture home and a used run
folder. It loads the agent with the nine rows of `Tests/Fixtures/queues/recovery-187.json`,
opens the app only once a snapshot lists them and records the instance, its window bounds
and the inputs in `$RUN/launch.env`. A failure after loading quits and boots out only its own.
`RECOVERY_VIEW` opens on a destination, `RECOVERY_APPEARANCE` forces light or dark for that
instance, and `RECOVERY_RESTORE=1` restores saved windows. The window's subtitle names the
isolated label. Its window bounds come from the window server, so no accessibility access is
needed to record them. Clicking, scrolling and typing still need a person or a granted driver.

At entry and exit repeat the [live matrix](POLISH.md#evidence) and [walkthrough](WORKSPACE.md#walkthrough).
During development repeat the affected steps. Reserve native input exclusively.

1. Launch fresh and restored. Visit all ten destinations at 1280×800 and 1920 wide.
   Close and reopen, use Command-comma, follow a shortcut and return. Check window count,
   title bar and both edges. Wheel-scroll and Tab through live editors down to Integrations.
2. At 700 and 760 wide follow a blocker to a question and back. At 900×450 browse nine
   queue items, identify three at once, inspect the last and cancel an attached review.
   Correct a failed setup, start one bounded fixture job and follow the execution after
   queue removal. Identify three recent attempts before opening any. Return by keyboard
   from Results, including the Inbox and Metrics → Activity paths.
3. On both isolated clients interrupt a review, cancel, fail then complete a change to
   a second host. Verify the next read. Repeat with physical iPad touch in narrow Split
   View at largest type. Check VoiceOver reading order, focus and reduced motion.

Keep light and dark whole-window pairs including attached sheets, input steps, focus,
bounds, expected and actual outcomes and service receipts. Attach sanitized pairs per
[D-25](decisions/D-25.md). The schemes have no native UI test plan. Run filtered Swift
Testing suites under the build lease and follow [the code gate](../CLAUDE.md#verification).
Record unavailable observations as inconclusive. Leave required proof open until observed.
Tests, renderings, device observations, protected merges and human acceptance are distinct.
