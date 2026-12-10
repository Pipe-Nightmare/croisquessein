# Croisquessein design system

Read this before building a view. Views draw **roles**, never raw colours, and use the four type
styles, never a font of their own. The roles live in
[`Palette.swift`](../Sources/CroisquesseinUI/Design/Palette.swift), the styles in
[`TypeScale.swift`](../Sources/CroisquesseinUI/Design/TypeScale.swift) and the surface levels in
[`Surfaces.swift`](../Sources/CroisquesseinUI/Design/Surfaces.swift). This page lists every
value; `PaletteTests` fails if it and `Palette.swift` disagree.

**Approval:** Greg's look at the specimen is owed ([D-09](../DECISIONS.md)). Nothing here is
approved yet.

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

One vivid hue per account. Version 1 uses the first two; the other three are kept for the
accounts version 1.1 adds ([SPEC.md](../SPEC.md#version-11)).

| Role | Light | Dark | Use |
| --- | --- | --- | --- |
| `accountClaudeCode` | `#D2421A` | `#FF7F57` | Claude Code: coral orange |
| `accountCodex` | `#0070F0` | `#4DA0FF` | Codex: blue |
| `account3` | `#4F8500` | `#B3F03C` | The third account (1.1): lime |
| `account4` | `#008775` | `#2EE6CF` | The fourth account (1.1): teal |
| `account5` | `#4F40FF` | `#8A7FFF` | The fifth account (1.1): indigo |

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

## Changing a value

Edit `Palette.swift` and this page together, then run
`swift test --filter "PaletteTests|SpecimenTests|TypeScaleTests"` and capture the specimen pair.
A changed colour must still pass every rule above in both appearances; a new view's look is
Greg's to approve.
