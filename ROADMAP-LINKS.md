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
  "features": [],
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

[Feature mapping records](docs/features/). Edit the corresponding feature file when scope or acceptance changes.

<!-- tracker-records: docs/features/F-*.md all -->
