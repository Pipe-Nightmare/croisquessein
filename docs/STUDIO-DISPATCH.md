# Studio dispatch check

A repeatable check that one real item, started in the installed Croisquessein on the Studio,
reaches a confirmed outcome on its target branch ([S-124](slices/v1.2.0/S-124.md)). Private
evidence stays outside the repository; only redacted identifiers are recorded here.

## Before launch

Stop at the first missing prerequisite and record it.

1. **The installed build.** The app in `/Applications` was built from a named `origin/master`
   commit that includes [B-07](issues/B-07.md). `launchctl print gui/$(id -u)/com.pipe-nightmare.croisquessein.agent`
   names that bundle's `CroisquesseinAgent`.
2. **The CLIs.** Configuration → Tools and rules finds `claude` and `codex` with a version.
3. **The canary import.** The config source's `CLAUDE.md` holds `@~/.claude/croisquessein-canary.md`
   ([Render targets](ADAPTERS.md#render-targets)). Without it Claude Code is unconfigured. Codex is
   unconfigured too while `~/.codex/AGENTS.md` is a link Croisquessein did not write.
4. **A passed canary.** Config → Re-render, then Run canaries. The account reads configured.
   See [B-09](issues/B-09.md) for why it can return to due on a source with session files.
5. **Push access.** `ssh -T` to the target forge authenticates from the agent's environment.
6. **The work source.** Queue command, checkout row for the item's repository, a prompt template
   for its class, and the landing route the item's repository uses. Before [B-11](issues/B-11.md),
   Settings → Checkouts listed no repository until the app was relaunched after the queue answered.

Every step here can be taken without the screen: `croisquessein-dev agent` sends the installed agent
the same request the window sends ([H-02](issues/H-02.md),
[DEVELOPMENT.md](DEVELOPMENT.md#talking-to-the-installed-agent)). `{"state":{}}` reads the settings,
canaries and checkout rows; `setCheckout` stores a checkout with the same checks as Settings.

## The run

Board → Dispatch once, or send the same `work` → `dispatch` request with `croisquessein-dev agent`
when nobody is at the Studio. Close the window while it works. Reopen it and reconcile: one dispatch,
one session, account, worktree, branch, receipt and released lease. Fetch `origin` and confirm the
commit on the target, the merge commit for a squash. The Studio's own confirmed outcome closes it;
an open request, a report alone or a failed read leaves it open.

## Result

| Date | Build | Route | Item | Outcome |
|---|---|---|---|---|
| 2026-12-15 | not installed | — | — | Stopped before launch at step 3: the canary import is absent from the Studio's `~/.claude/CLAUDE.md` |
| 2026-12-15 | Debug ad-hoc of `3445fd1` (includes B-07) | `croisquessein-dev agent` (H-02), no window | Moon Cola `B-33` | Started on Claude Code, run `run-20261215T185856Z-b7f6…`, branch `croisquessein/B-33`, worktree under the default Worktrees folder. The session ended after 2 min 38 s with nothing changed: it ran in `default` permission mode, so its edits and receipt were refused ([B-13](issues/B-13.md), [D-63](decisions/D-63.md)). Parked as an unknown outcome. Not landed |
| 2026-12-15 | Debug, team-signed, of `ee6d691` (includes B-13, B-14) | `croisquessein-dev agent`, no window | Moon Cola `B-33` | Started 20:46Z on Claude Code, run `run-20261215T204606Z-e317…`, reusing worktree `moon-cola-ios-B-33`. Its first build stalled 13 min on a first macOS removable-volume request for the newly signed agent, which nobody was at the Studio to answer. The session committed its fix untested and ended. Parked as an unknown outcome. Not landed |
| 2026-12-15 | same | `croisquessein-dev agent`, no window | Moon Cola `B-33` | After the Studio's access prompts were answered, started 21:51Z (one session, account claude-code). Scoped tests passed, and the branch was enqueued at `10d6aa5`. Moon Cola's merge queue rejected it at 22:18Z: a fresh-versus-saved results test fails on the branch and passes on master `6a5532d`. The Studio parked it as an unknown outcome, because its final message had no `Outcome:` line ([B-16](issues/B-16.md)). Not landed; no confirmed outcome |
| 2026-12-15 | Debug, team-signed, of `357ebe0` (includes B-16, H-04) | `croisquessein-dev agent`, no window | Moon Cola `B-33` | Unparked and started 22:44Z on Claude Code, run `run-20261215T224348Z-f9e9…`: one session, account claude-code, a fresh worktree `moon-cola-ios-B-33` on branch `croisquessein/B-33` cut from Moon Cola's `origin/master` (`3afd4da`), with the rejected `10d6aa5` kept aside. The session cherry-picked `10d6aa5`, extended the fix to saved results, passed its scoped tests and enqueued `8cc8fb8`. Its final message ended `Outcome: queued`, and the Studio recorded "queued → following the merge queue" at 22:59Z. The queue landed `8cc8fb8` on `origin/master` (parent `ccecf3f`), and at 23:12:21Z the Studio recorded "queued → closed (origin/master..HEAD counts 0 after a fetch)"; its landings read B-33 confirmed. A fresh fetch of Moon Cola shows `8cc8fb8` on `origin/master`. The build, arena and simulator claims the session held from 22:49Z are released. **Landed; the Studio's confirmed outcome matches the fetched commit.** The earlier attempts did not count: the 19:49Z run was stopped by the no-progress rule while it held the build lease ([B-14](issues/B-14.md)); the 20:46Z run, dispatched twice, was parked both times as an unknown outcome ([B-16](issues/B-16.md)), and the merge queue rejected its `10d6aa5` |
