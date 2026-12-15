# Studio dispatch check

A repeatable check that one real item, started in the installed Croisquessein on the Studio,
reaches a confirmed outcome on its target branch ([S-124](slices/v1.2.0/S-124.md)). Private
evidence stays outside the repository; only redacted identifiers are recorded here.

## Before launch

Stop at the first missing prerequisite and record it.

1. **The installed build.** The app in `/Applications` was built from a named `origin/master`
   commit that includes [B-07](issues/B-07.md). `launchctl print gui/$(id -u)/com.pipe-nightmare.croisquessein.agent`
   names that bundle's `CroisquesseinAgent`.
2. **The CLIs.** Settings → Command-line tools finds `claude` and `codex` with a version.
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
