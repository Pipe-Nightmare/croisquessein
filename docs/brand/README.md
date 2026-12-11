# Croisquessein identity


The mark is the **pit-lane C**: a thick track curled into a C, open on the right where the pit lane
leaves it, with one car sitting in the gap. The track is the run; the car is one agent, brought in
off the track before it runs dry and sent back out. *Every agent on track. None of them running
dry.* The direction was chosen from three by an unattended agent, not by Greg: see
[D-10](../../DECISIONS.md) for the other two and where they are.

## Variants

SVG is the source of truth; every PNG is an export of the SVG beside it. All are 1024 × 1024.

| Variant | Source | Export | Use |
| --- | --- | --- | --- |
| Mark, light | [croisquessein-mark-light.svg](croisquessein-mark-light.svg) | [croisquessein-light.png](croisquessein-light.png) | The mark on a light page; clear background |
| Mark, dark | [croisquessein-mark-dark.svg](croisquessein-mark-dark.svg) | [croisquessein-dark.png](croisquessein-dark.png) | The mark on a dark page; clear background |
| App icon, light (default) | [croisquessein-icon-light.svg](croisquessein-icon-light.svg) | [croisquessein-icon-light.png](croisquessein-icon-light.png) | macOS default icon appearance |
| App icon, dark | [croisquessein-icon-dark.svg](croisquessein-icon-dark.svg) | [croisquessein-icon-dark.png](croisquessein-icon-dark.png) | macOS dark icon appearance |
| Menu bar glyph | [croisquessein-glyph.svg](croisquessein-glyph.svg) | (none: the app's asset catalog holds it as a template image, see [In the app](#in-the-app)) | The menu bar item, light and dark bars |

The two marks differ only in the car: a deeper blue on light pages, a brighter cyan on dark ones.
The track keeps one pink in both. A README picks the matching mark with a `prefers-color-scheme`
picture source and the light mark as its fallback (S-06).

The glyph is the mark drawn larger and heavier (track 190 units wide on a 1024 grid, against the
mark's 170), so it holds at 16 to 18 points in a 24-point menu bar. It is black on clear and nothing
else, as a template image must be.

## Palette

Each hex has one role. S-04 builds the app's palette from these: the account and tier hues come from
the pink, blue, green and orange.

| Role | Hex | Used for |
| --- | --- | --- |
| Track pink (mark main) | `#F0206E` | The track in the mark and both icons; Croisquessein's lead hue. 3.73:1 on the light ground, 3.77:1 on the dark |
| Car blue (light) | `#0096D6` | The car on light grounds |
| Car cyan (dark) | `#00C2FF` | The car on dark grounds |
| Fuel green | `#3DDC84` | Full tank, landed, healthy |
| Reserve orange | `#FF6B35` | Running low, reserve reached |
| Ground light | `#F6F3FF` | The calm ground of the light icon and light surfaces: a lavender white |
| Ground dark | `#221A5A` | The calm ground of the dark icon and dark surfaces: deep indigo, never near-black |
| Glyph ink | `#000000` | The template glyph only; macOS replaces it with the menu bar's own colour |

Against the README's first badge colours: `#FF2D78` became `#F0206E`, because the brighter pink
fell to 3.25:1 on the light ground; `#00C2FF` and `#3DDC84` stay; amber `#FFB000` is dropped for
orange `#FF6B35`, because amber sits too close to Signalbox's hazard yellow. Croisquessein never uses
Signalbox's `#FFD400` on `#111315`, or anything that reads as it; `test/check_brand.py` refuses both
and any colour near them.

## Apple's guidance, as checked

Checked on 2026-12-10 against Apple's Human Interface Guidelines,
[App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons) (its change log's
latest entry is October 28, 2026) and
[The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar):

- **Shape and grid.** A macOS icon is a square 1024 × 1024 layout that the system masks to a rounded
  rectangle. Layers are supplied square and unmasked, with the main content centred so masking never
  cuts it. The icon masters here are full-bleed squares with no corners drawn; the mark spans the
  middle 770 units and stays clear of the mask's corners. Apple's production grids are in Apple
  Design Resources.
- **Layers.** Icons are a background layer and foreground layers that the system renders with Liquid
  Glass. The background here is one flat ground; the foreground is the track and the car, the same
  geometry as the mark SVGs. Apple prefers a layered Icon Composer file to a flat PNG, which the
  system would otherwise try to segment itself; S-07 builds that from these masters.
- **Appearances.** macOS offers default, dark, clear light, clear dark, tinted light and tinted dark,
  and generates any variant not supplied. This slice supplies default and dark; clear and tinted
  are generated from the layers. Apple asks that the dark icon keep the default's features, avoid
  excessive brightness and prefer a colour background, which is why the dark ground is indigo.
- **Simplicity.** Few, large, filled shapes; no thin lines, sharp corners, text, or drawn shadows and
  glows. The track has round ends for that reason.
- **Menu bar extras.** The menu bar is 24 points tall. An icon there uses black and clear only, and
  the system colours the black for light, dark and selected bars.

## In the app

The app carries the icon as an Icon Composer document and the glyph in its asset catalog (S-07,
[D-11](../../DECISIONS.md)). Both draw the masters above unchanged; `test/check_brand.py` compares
their shapes and colours with the masters on every run.

| Asset | Built from | What the app does with it |
| --- | --- | --- |
| [AppIcon.icon](../../App/Croisquessein/AppIcon.icon/icon.json) | Background fill: the light and dark grounds. One group, `mark`, of two layers: [1-track.svg](../../App/Croisquessein/AppIcon.icon/Assets/1-track.svg) and the car, [2-car-light.svg](../../App/Croisquessein/AppIcon.icon/Assets/2-car-light.svg) by default and [2-car-dark.svg](../../App/Croisquessein/AppIcon.icon/Assets/2-car-dark.svg) in dark. Each layer is its master's shape on the 1024 canvas | The app icon, named by `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` |
| [MenuBarGlyph](../../App/Croisquessein/Assets.xcassets/MenuBarGlyph.imageset/MenuBarGlyph.svg) | The glyph's shapes unchanged, sized 18 × 18 points, vector preserved, marked *template* | The `MenuBarExtra` label's image; macOS tints it for light, dark and selected bars |

The group keeps Icon Composer's default Liquid Glass (specular highlight, neutral shadow) with
translucency off, so the track and car keep their palette colours: rendered, the track's body stays
within two levels of `#F0206E`. Edit the icon in Icon Composer (Xcode → Open Developer Tool) or
by hand; render it with `ictool` from `Icon Composer.app/Contents/Executables`.

**What Apple's documentation says, checked on 2026-12-10.**
[Creating your app icon using Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer):
an Icon Composer file represents the icon on every platform and appearance; when the app's minimum
deployment is a release without Liquid Glass icons, Xcode generates icon images for those releases
from the file at build time; and the file replaces any `AppIcon` asset catalog. Icon Composer
previews macOS in default, dark and mono (clear and tinted) appearances.

**What the build holds**, read from the Debug bundle with `assetutil --info` (Xcode 27.2; CI builds
with Xcode 26.6 on GitHub's `macos-latest`, macOS 26):

- `Info.plist` names `CFBundleIconName = AppIcon` and `CFBundleIconFile = AppIcon`, and
  `Contents/Resources/AppIcon.icns` exists.
- `Assets.car` holds the Liquid Glass icon as three stacks (light `NSAppearanceNameAqua`, dark
  `NSAppearanceNameDarkAqua`, and tintable) for macOS 26 and later, which shows the dark icon in a
  dark Dock and generates clear and tinted variants from the layers.
- For macOS 14 and 15, which have no dark app icons, `Assets.car` also holds flat generated images
  at 16, 32, 64, 128, 256 and 512 points @2x and 1024 pixels, with Apple's margin (the shape spans
  824 of 1024 pixels). They show the default (light) appearance, so macOS 14 gets a complete icon.
- `MenuBarGlyph` is compiled at 1x and 2x with *Template Mode: template*.

## Exports

[export.swift](export.swift) draws each SVG with AppKit into an sRGB bitmap, so a hex in the SVG is
the same value in the PNG. It needs only Apple's tools. From the repository root:

```sh
swift docs/brand/export.swift                    # the four 1024 × 1024 masters, beside their SVGs
swift docs/brand/export.swift preview <dir>      # the icon at 16, 32, 128 and 512 points, the glyph on bars
swift docs/brand/export.swift svg <in> <out> <px>
```

If `swift` stops with "redefinition of module", an inherited `CPATH` points at a second SDK: run it
as `env -u CPATH swift docs/brand/export.swift`.

`python3 test/check_brand.py`, run by `./test/run.sh`, checks that every file linked here exists,
that each PNG is 1024 pixels a side, that each SVG is square, that the glyph uses one colour, that
the palette parses as hex with roles and holds every colour the SVGs use, that nothing is or sits
near Signalbox's yellow or is a colourless near-black (the glyph's template black aside), and that
the track pink has 3:1 contrast on each ground.

Preserve this geometry when preparing platform icon assets.

## The README's board

The repository [README](../../README.md) shows the light or dark mark above its name, and below it
the board as the capture tool draws it, light and dark, each chosen by a `prefers-color-scheme`
picture source with the light image as the fallback (S-58, replacing S-06's designed banner). The
queue is invented (`Tests/Fixtures/state/readme-board.json`, a bakery's ordering app): no real
repository or person appears. It shows every tier and the untiered mark, items waiting on items and
on decisions, a defect placed first, and two landings confirmed and at rest in the Landed column.

| Board | Capture |
| --- | --- |
| Light | [board-light.png](../images/board-light.png) |
| Dark | [board-dark.png](../images/board-dark.png) |

Redraw both after the board's look changes:

```sh
swift run croisquessein-dev capture --view board --state Tests/Fixtures/state/readme-board.json \
  --size 1600x1000 --appearance light --out docs/images
swift run croisquessein-dev capture --view board --state Tests/Fixtures/state/readme-board.json \
  --size 1600x1000 --appearance dark --out docs/images
```

`python3 test/check_brand.py` checks that every `src` and `srcset` in the README exists, that each
picture has a dark source, a light source and one `<img>` fallback, with alt text, that is the light
source, that every badge colour (message and `labelColor`) is in the palette above, and that the
README's hero picture is the board's capture pair, each a PNG at 3200 × 2000.
