# photobrowser-agent — capability card

Status **verified 2026-12-15**: build passes, 8 layouts and 22 frame templates listed, 1:1 and N:1 renders produced from real photos, EXIF text visually confirmed.

## What it does

Composes the user's existing photos into finished images using the **same Swift engine as their PhotoBrowser app** (`PhotoBrowserCore`). The GUI app cannot be scripted (no AppleScript dictionary / URL scheme / IPC), so this agent uses a headless CLI over that library. Geometry, frame templates, EXIF reading and bundled Outfit fonts are identical to the app.

## Verified capabilities

| Capability | Detail | Evidence |
|---|---|---|
| 8 layouts | `color-block-single`, `inset-photo`, `scatter-collage`, `three-band`, `filmstrip`, `stitch`, `frame`, `mixed-pack` | `photolayout --list`, 2026-12-15 |
| 22 frame templates | 6 families: bar / margin / overlay / editorial / dual / vertical | `photolayout --list`, 2026-12-15 |
| Real EXIF in frames | ImageIO reads TIFF make/model + EXIF lens/FNumber/ExposureTime/ISO/date; `bar-exif` on `IMG_6283.JPG` rendered `Aperture f/2.8 · Shutter 1/189 · ISO 64` + Apple mark | `evidence/smoke/001_IMG_6283.jpg` |
| 1:1 batch | `frame` and the other per-input layouts emit one file per source photo, named `NNN_<source>.<ext>` | smoke test |
| N:1 layouts | group → one `layout.<ext>`; `three-band` with 4 photos produced 1080×1440 | smoke test |
| Output formats | `png` (lossless) / `jpg` (quality 0.94) | `--format` flag |
| Canvas control | `--ratio auto\|3:4\|4:5\|1:1\|16:9\|9:16`, `--canvas WxH` override, `--scale 1..4` | `--list` + source |
| HEIC support | ImageIO decodes HEIC natively (no Python pillow-heif dependency) | PhotoBrowserCore design |

## Known limits — do not promise around these

- **No GUI control.** Rating, AI prompt workbench, folder tidying, delete-to-trash, drag-to-adjust crops and the "换一版" randomizer are GUI-only. There is no programmatic route; say so.
- **No animation.** Still images only. An animated/music gallery was attempted via DRT and abandoned as unstable on 2026-12-12.
- **No keyframe / motion.** Static composition only.
- **Engine is more permissive than the UI.** Layouts have fallbacks for too-few photos (slice one image, reuse photos). The GUI hides those results on purpose. If a job uses a fallback, say so explicitly.
- **`--canvas` must be given in pixels** (`WxH`), and `--scale` multiplies it. A canvas that does not match the target platform will letterbox downstream.
- **Build needs `--disable-sandbox`** — SwiftPM's internal manifest sandbox is denied on this machine.
- **Recipe persistence is not implemented.** `LayoutStudioModel` in the app also loses settings on close. Every job must state its options fully.

## Paths

```
PhotoBrowser/photobrowser-agent/
  AGENTS.md          role, boundaries, hard rules
  README.md          this file
  workflows.md       job playbooks
  boundaries.md      refusals and safety
  Package.swift      standalone SPM package
  Sources/photolayout/main.swift   CLI over PhotoBrowserCore
  output/            deliverables (create per job)
  evidence/          verification images / logs
  memory/layout-chain.md           append-only job ledger
```

Contract upstream: `../README.md`, `../Sources/PhotoBrowserCore/`. This package depends on the `PhotoBrowserCore` library product via `.package(path: "..")` — the app's own `Package.swift` is untouched.
