# Croisquessein — Roadmap links

Stable feature IDs connect roadmap rows to their construction slices. The roadmap
keeps product scope and prose; this file records which work fulfils that scope.
IDs are never reused. Titles and milestone headings match ROADMAP.md after removing
completion marks. Several features may require the same slice.

v1.0.0's twenty-one features, F-01 to F-15 and F-19 to F-24, map to S-01..S-97 in [SLICES.md](SLICES.md) with no construction left
unsliced. Feature acceptance is `not-required` ([D-34](DECISIONS.md)): each feature closes as soon as its slices land. S-18
serves F-06 and F-08, and S-24 serves F-08 and F-09. S-77 to S-93 connect the engine to the running app; they reopened
six features whose slices had landed with their work reachable only from test scenarios (F-01, F-05, F-07, F-08, F-09
and F-11). S-94 to S-97 and F-24 follow Greg's merge-queue ruling of 2026-12-11 ([D-55](DECISIONS.md)); S-92 serves
F-12, F-20 and F-24. F-19 to F-24 belong to v1.0.0 although their IDs follow v1.1.0's, since
IDs are never reused or renumbered. v1.1.0's F-16 to F-18 are not cut yet and are left unmapped here; their roadmap
rows say "not sliced".

```json
{
  "version": 1,
  "features": [
    {
      "id": "F-01",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Native foundation",
      "slices": [
        "S-01",
        "S-08",
        "S-09",
        "S-10",
        "S-59",
        "S-86",
        "S-93"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-02",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Identity: mark and app icon",
      "slices": [
        "S-02",
        "S-07"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-03",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Design system",
      "slices": [
        "S-03",
        "S-04",
        "S-05"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-04",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "A beautiful README",
      "slices": [
        "S-06",
        "S-58"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-05",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Config rendering and canaries",
      "slices": [
        "S-11",
        "S-12",
        "S-13",
        "S-14",
        "S-15",
        "S-79"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-06",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "CLI adapters",
      "slices": [
        "S-16",
        "S-17",
        "S-18"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-07",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Worktrees, snapshots and hand-off",
      "slices": [
        "S-19",
        "S-20",
        "S-21",
        "S-22",
        "S-50",
        "S-85",
        "S-86"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-08",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Runaway detection and environment",
      "slices": [
        "S-18",
        "S-23",
        "S-24",
        "S-25",
        "S-81",
        "S-82"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-09",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Usage ledger and session rules",
      "slices": [
        "S-24",
        "S-26",
        "S-27",
        "S-28",
        "S-29",
        "S-30",
        "S-78"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-10",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Board, accounts and sessions",
      "slices": [
        "S-32",
        "S-33",
        "S-35",
        "S-36",
        "S-38",
        "S-39",
        "S-47",
        "S-57",
        "S-77",
        "S-84",
        "S-89"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-11",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Manual dispatch",
      "slices": [
        "S-34",
        "S-37",
        "S-80",
        "S-83"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-12",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "The unattended work loop",
      "slices": [
        "S-31",
        "S-40",
        "S-41",
        "S-42",
        "S-43",
        "S-44",
        "S-45",
        "S-46",
        "S-82",
        "S-87",
        "S-88",
        "S-92",
        "S-93"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-13",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Tiers, sizing and escalation",
      "slices": [
        "S-48",
        "S-49"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-14",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Inbox, notifications and morning summary",
      "slices": [
        "S-51",
        "S-52",
        "S-53",
        "S-54",
        "S-88",
        "S-90"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-15",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Metrics and config versioning",
      "slices": [
        "S-55",
        "S-56",
        "S-91"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-19",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Continuous improvement",
      "slices": [
        "S-60",
        "S-61",
        "S-62",
        "S-63",
        "S-64",
        "S-65",
        "S-66",
        "S-72",
        "S-91"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-20",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Pull request landings",
      "slices": [
        "S-67",
        "S-68",
        "S-92"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-21",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Remote CI capacity",
      "slices": [
        "S-69",
        "S-70",
        "S-71",
        "S-78"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-22",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Held results",
      "slices": [
        "S-73",
        "S-74"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-23",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Replay",
      "slices": [
        "S-75",
        "S-76"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-24",
      "milestone": "v1.0.0 \u2014 Claude and Codex, unattended",
      "title": "Merge queue landings",
      "slices": [
        "S-92",
        "S-94",
        "S-95",
        "S-96",
        "S-97"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-25",
      "milestone": "v1.2.0 \u2014 Native remote control",
      "title": "Private connection to the Studio",
      "slices": [
        "S-98",
        "S-99",
        "S-100"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-26",
      "milestone": "v1.2.0 \u2014 Native remote control",
      "title": "Live work on Mac and iPad",
      "slices": [
        "S-101",
        "S-102",
        "S-103"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
      }
    },
    {
      "id": "F-27",
      "milestone": "v1.2.0 \u2014 Native remote control",
      "title": "Remote pause and clean stop",
      "slices": [
        "S-104",
        "S-105"
      ],
      "remaining": [],
      "acceptance": {
        "state": "not-required"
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
