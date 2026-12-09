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
