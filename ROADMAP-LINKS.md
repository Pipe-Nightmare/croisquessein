# Croisquessein — Roadmap links

Stable feature IDs connect roadmap rows to their construction slices. The roadmap
keeps product scope and prose; this file records which work fulfils that scope.
IDs are never reused. Titles and milestone headings match ROADMAP.md after removing
completion marks. Several features may require the same slice.

v1.0.0's twenty features, F-01 to F-15 and F-19 to F-23, map to S-01..S-76 in [SLICES.md](SLICES.md) with no construction left
unsliced. Every acceptance is pending: each is a real use on a real Mac, recorded apart from slices landing. S-18
serves F-06 and F-08, and S-24 serves F-08 and F-09. F-19 to F-23 belong to v1.0.0 although their IDs follow v1.1.0's, since
IDs are never reused or renumbered. v1.1.0's F-16 to F-18 are not cut yet and are left unmapped here; their roadmap
rows say "not sliced".

```json
{
  "version": 1,
  "features": [
    {
      "id": "F-01",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Native foundation",
      "slices": [
        "S-01",
        "S-08",
        "S-09",
        "S-10",
        "S-59"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg launches a fresh clone's build, closes the window and quits the app, and the service keeps running; after logging in again it is running before the app opens."
      }
    },
    {
      "id": "F-02",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Identity: mark and app icon",
      "slices": [
        "S-02",
        "S-07"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "The built app on a real Mac shows the icon in the Dock and the glyph in the menu bar, in light and dark."
      }
    },
    {
      "id": "F-03",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Design system",
      "slices": [
        "S-03",
        "S-04",
        "S-05"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "The palette, type and motion specimens captured on a real Mac in both appearances."
      }
    },
    {
      "id": "F-04",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "A beautiful README",
      "slices": [
        "S-06",
        "S-58"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "The README as rendered on GitHub, captured in light and dark."
      }
    },
    {
      "id": "F-05",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Config rendering and canaries",
      "slices": [
        "S-11",
        "S-12",
        "S-13",
        "S-14",
        "S-15"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Both tools pass the canary after a real config change, and a deliberately broken target is caught and shown."
      }
    },
    {
      "id": "F-06",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "CLI adapters",
      "slices": [
        "S-16",
        "S-17",
        "S-18"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "A real item runs headless on each account, and its events and exit are classified correctly."
      }
    },
    {
      "id": "F-07",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Worktrees, snapshots and hand-off",
      "slices": [
        "S-19",
        "S-20",
        "S-21",
        "S-22",
        "S-50"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "A session stopped mid-item resumes on the other account from its snapshot with nothing lost."
      }
    },
    {
      "id": "F-08",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Runaway detection and environment",
      "slices": [
        "S-18",
        "S-23",
        "S-24",
        "S-25"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "A deliberately looping session is stopped and parked, and no lease or simulator is left held."
      }
    },
    {
      "id": "F-09",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Usage ledger and session rules",
      "slices": [
        "S-24",
        "S-26",
        "S-27",
        "S-28",
        "S-29",
        "S-30"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "A real limit error puts the account into cooldown and the board shows the correct reset."
      }
    },
    {
      "id": "F-10",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Board, accounts and sessions",
      "slices": [
        "S-32",
        "S-33",
        "S-35",
        "S-36",
        "S-38",
        "S-39",
        "S-47",
        "S-57"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "The running window during a real session, captured in light and dark."
      }
    },
    {
      "id": "F-11",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Manual dispatch",
      "slices": [
        "S-34",
        "S-37"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg dispatches a real item by hand to each account from the board."
      }
    },
    {
      "id": "F-12",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "The unattended work loop",
      "slices": [
        "S-31",
        "S-40",
        "S-41",
        "S-42",
        "S-43",
        "S-44",
        "S-45",
        "S-46"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "An overnight run on one repository across both accounts finishes with every decision logged, every landing confirmed and nothing lost."
      }
    },
    {
      "id": "F-13",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Tiers, sizing and escalation",
      "slices": [
        "S-48",
        "S-49"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "A tier-1 item goes to the cheaper eligible account and a failing item escalates with its reason logged."
      }
    },
    {
      "id": "F-14",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Inbox, notifications and morning summary",
      "slices": [
        "S-51",
        "S-52",
        "S-53",
        "S-54"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg answers a real owed decision from the inbox and receives the morning summary after a real run."
      }
    },
    {
      "id": "F-15",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Metrics and config versioning",
      "slices": [
        "S-55",
        "S-56"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg reads a week of real figures per account and compares two config commits."
      }
    },
    {
      "id": "F-19",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Continuous improvement",
      "slices": [
        "S-60",
        "S-61",
        "S-62",
        "S-63",
        "S-64",
        "S-65",
        "S-66",
        "S-72"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg accepts a real candidate raised by a real run, and later reads whether the improvement moved its figure."
      }
    },
    {
      "id": "F-20",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Pull request landings",
      "slices": [
        "S-67",
        "S-68"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "A real item lands by squash-merged pull request and closes only when merged, and a pull request whose check was cancelled is updated and lands without a hand."
      }
    },
    {
      "id": "F-21",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Remote CI capacity",
      "slices": [
        "S-69",
        "S-70",
        "S-71"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "During a real queue of other repositories' runs, a run holds new items with the reason shown and resumes when the queue drains."
      }
    },
    {
      "id": "F-22",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Held results",
      "slices": [
        "S-73",
        "S-74"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Three real blocker notes from one run land as one pull request."
      }
    },
    {
      "id": "F-23",
      "milestone": "v1.0.0 — Claude and Codex, unattended",
      "title": "Replay",
      "slices": [
        "S-75",
        "S-76"
      ],
      "remaining": [],
      "acceptance": {
        "state": "pending",
        "evidence": "Greg replays a real night against a changed reserve and reads which decisions would have moved."
      }
    }
  ],
  "slice_only": {}
}
```

- `slices` is the complete set required for this feature, including unfinished work.
  IDs retain the repo's own spelling. Qualify an archived or ambiguous reference as
  `docs/slices.md#S-05`. A slice can serve several features.
- `remaining` names construction not covered by those slices. An unsliced feature
  has an empty `slices` array and nonempty `remaining`; never omit unfinished scope
  merely to make the feature complete.
- `acceptance.state` is `not-required`, `pending` or `accepted`. `pending` requires
  `evidence` naming the exact outstanding human/device check; `accepted` requires
  `evidence` pointing to the observation. Tests alone cannot manufacture acceptance.
  Direct feature delivery with no slices requires accepted evidence.
- `dropped` closes a feature by ruling instead of delivery: `evidence` names the ruling
  (a `D-NN`, with its date), and `remaining` must be empty. Its slices stay listed, open or
  parked, as history. The row is struck so the milestone can close, but its Progress reads
  `F-NN: dropped; <ruling>` and the dashboard counts it as neither done nor owed. The ID
  stays, like every other: dropping is how a feature leaves scope, never deleting it.
- `slice_only` maps infrastructure slice IDs to reasons they have no roadmap feature.
  It is not an escape for a feature whose mapping has not been written.
