# PhotoBrowser

[中文](README.md) · English

A native macOS browser for photo folders. It is built around one idea: **your photos stay read-only**. PhotoBrowser scans folders, builds a fast local catalog, lets you rate and find photos, and turns selected images into high-resolution layouts — without moving, renaming, or rewriting your originals.

This English README follows the current code, including mixed pack, JPEG export, 1x–4x canvas scales, and exporting into the folder currently selected in the main window. For the original, more detailed Chinese document, see [README.md](README.md).

## Requirements

- macOS 14 or later
- Swift 6 tools / Swift language mode 5
- No third-party dependencies

System frameworks only: SwiftUI, AppKit, ImageIO, AVFoundation/AVKit, Vision, QuickLookThumbnailing, CoreServices/FSEvents, SQLite3, CoreText, CryptoKit.

## Run

```bash
cd PhotoBrowser
./Scripts/build_app.sh
open Dist/PhotoBrowser.app
```

Open a folder directly:

```bash
open -a "$PWD/Dist/PhotoBrowser.app" --args /path/to/photos
```

> On some macOS setups SwiftPM manifest compilation is blocked by the sandbox. If that happens, run tests with `swift test --disable-sandbox`. The build script can be wrapped so it appends the same flag automatically; the project script itself is intentionally left unchanged.

## Test and self-check

```bash
swift test --disable-sandbox
swift Scripts/GenerateFixtures.swift
swift run PhotoBrowser --selftest Fixtures
```

Fixtures are generated under `Fixtures/` and are git-ignored. You can pass another path:

```bash
swift Scripts/GenerateFixtures.swift ~/Desktop/PhotoBrowserFixtures
```

Diagnostic switches:

| Flag / environment | Purpose |
| --- | --- |
| `--selftest <folder>` | Headless scan → metadata → thumbnails → layout check |
| `--selftest-layout <folder>` | Headless run of all built-in layouts, writing samples to a temp directory |
| `--selftest-frames [folder]` | Health check for 22 frame templates × orientations × 11 brands × incomplete EXIF |
| `--selftest-sticker <handwriting> [folder]` | Local handwriting cutout → tint → frame placement check |
| `--selftest-organizer <folder> [target] [execute]` | Organizer dry run; `execute` performs and undoes a move on a copy |
| `--debug-log <file>` | Write key events to a log file |
| `PB_APPEARANCE=dark` / `light` | Force appearance |

## What is already working

- Recursive scan of JPG, PNG, HEIC, HEIF, HIF, RAW, and video files; damaged files show placeholders instead of crashing the gallery.
- Masonry grid with original aspect ratios, no cropping.
- Immersive viewer: zoom, pan, previous/next, ESC, video playback, EXIF panel.
- Multi-folder workspace with an expandable folder tree. Counts are real counts and do not change with filters.
- Keyboard-first culling: star ratings, pick/reject flags, search, AirDrop.
- Local content classification with Apple Vision; similar-photo search; burst/near-duplicate detection.
- Eight layout engines, including no-crop mixed pack and full-resolution camera frames.
- High-resolution export in PNG or JPEG, 1x–4x canvas scales, to the folder selected in the main window.
- AI editing workbench as a local prompt generator, with reusable custom presets.
- Organizer that classifies files by type/date and can undo.
- Deletion only moves files to Trash, with undo.
- Light/dark appearance, three grid densities, stable sorting, FSEvents-based filesystem watcher.

## Architecture

```
Sources/PhotoBrowser       SwiftUI app: state, gallery, viewer, menus, workbenches
Sources/PhotoBrowserCore   Pure logic: scanner, catalog, layout engine, organizer, workspace
Tests/PhotoBrowserCoreTests
```

`PhotoBrowserCore` is testable and independent of AppKit where possible. The UI layer holds state in `AppState`, with three workbench models: `LayoutStudioModel`, `AIStudioModel`, and `OrganizerModel`.

Main data flows:

1. **Scan** — `MediaScanner.scan` emits `AsyncStream<ScanEvent>` → `AppState.append` → throttled `rebuildDisplay` (250 ms) → `GalleryView`.
2. **Metadata** — `MediaMetadataReader` fills EXIF in small concurrent chunks; details are read on demand.
3. **Catalog** — `MediaCatalog` stores ratings, flags, tags, features, fingerprints, and custom AI presets in `catalog.sqlite`.
4. **Layout** — `LayoutPlanner.plan` produces pure geometry → `LayoutRenderer.render` draws it → `LayoutExporter` writes PNG/JPEG.

Important conventions:

1. Photos are read-only. Deletion goes through `FileManager.trashItem` and can be undone.
2. All paths go through `MediaPath.canonical` so `/private` prefixes never break the sidebar.
3. Sidebar and header counts are unaffected by the “show videos” switch.
4. Sorting is controlled by state (`shouldSortDisplay = !isScanning`), not by ad-hoc arguments at each call site.
5. Layout planning and drawing are separate. Export products are never treated as source material.
6. AI has two optional roles: an intent layer (text) and an image layer. The image layer is not connected yet.
7. Caching is memory-budgeted; source images are decoded at the resolution actually needed.

## Workspace and folder tree

A workspace is a **set of folders**, not just the currently open one. Photos are often spread across year folders, projects, and “to retouch” folders, so `⌘O` adds folders to the workspace instead of replacing it.

The sidebar mirrors Finder structure:

- The tree comes from directories visited during scanning, so empty folders are listed too.
- Counts come from the same scan result as the grid, so the sidebar never says 12 while the grid shows 9.
- A row’s number includes subdirectories.
- Hovering the root row reveals an ✕ that removes the root from the workspace only; it does not touch disk.

Counts always include photos and videos. The “show videos” toggle only affects the grid. If a folder contains only videos and videos are hidden, the grid shows a hint instead of a blank page.

## Selecting, rating, and culling

The main loop is: click → inspect → click next, without entering full screen.

| Action | Result |
| --- | --- |
| Click | Select; `⌘` adds/removes, `⇧` selects a range, `⌘A` selects all |
| Double-click / Return / Space | Open viewer |
| ← → / ↑ ↓ | Move selection in the grid; off-screen items are scrolled into view |
| ESC | Clear selection |
| `0`–`5` | Set rating on selected items (same key again clears) |
| `P` / `X` | Pick / reject |
| `U` | Clear flags |
| `⌘F` | Focus search |

Rejected photos are dimmed. Stars and flags are also visible in the inspector. Filters live in the “More” menu: minimum stars, picked only, hide rejected, clear all.

### Star filter and AirDrop

The star threshold sits next to the search box because culling by stars is a daily action, not a buried menu item. Two AirDrop paths are available:

- **More → AirDrop shared N items** shares the current filtered result, without requiring selection.
- The **AirDrop** button in the selection bar shares exactly the selected items.

AirDrop has no direct API, so the system share sheet is used and the user chooses the destination.

## Local AI classification and search

Searching for “sunset / flower / moon / snow / people” works fully offline. PhotoBrowser uses `VNClassifyImageRequest` Revision 2 from macOS Vision: 1,303 fixed categories, no network, no API key, no cost. On an M2, classification is roughly 20–40 ms per image.

- Entry: **More → Analyze photo content**.
- Runs in the background, can be interrupted, and is incremental.
- A 768-dimensional float16 feature vector is stored for later similarity and burst work.
- Chinese search terms are mapped to real Vision identifiers; tests verify every mapped identifier against `supportedIdentifiers()`.

Real boundaries:

- Vision has `sunset_sunrise`, not separate `sunset` and `sunrise`.
- It has `moon`, `flower`, `night_sky`, and `aurora`, but no `galaxy` and no `portrait`.
- Labels describe scenes, not “good photo” quality.
- The vocabulary is fixed; teaching new concepts would require a local SigLIP/CLIP-style model.
- Videos are not classified.

### Theme browsing

The sidebar has a Theme section with ten coarse buckets: People, Landscape, Sunset & sky, Stars, City & architecture, Food, Animals, Flowers & plants, Transport, and Signs & documents.

Themes and folders are independent dimensions and can be combined. Counts are workspace-wide and inclusive: one photo can be in several themes, so bucket counts may add up to more than the total.

`sky` is deliberately excluded because it fires on nearly every outdoor photo in real libraries; it would be a useless bucket.

### Similar photo search

Select a photo → **Find similar** in the inspector or context menu. The grid shows the 40 closest photos by L2 distance over stored 768-d features. No absolute threshold is used because distances are not comparable across images; ranking is what matters. The anchor image is included at distance 0.

### Burst and near-duplicate detection

More → **Find burst duplicates** groups photos by “close in time + visually almost identical”, then marks non-keeper shots as rejected.

- The primary signal is time, not just feature distance.
- The time window is 3 seconds; threshold is 0.8, calibrated against a real 451-photo library.
- `ShotIndex` first collapses RAW + compressed RAW / JPEG of the same shot into one unit, so RAW files are not all falsely rejected.
- Keeper order is rating → earliest capture time.
- Only flags are changed; files are never deleted.

## Local catalog

Ratings, flags, tags, features, content fingerprints, and custom AI presets live in:

```
~/Library/Application Support/PhotoBrowser/catalog.sqlite
```

The catalog is built with system SQLite. Deleting it loses metadata only, never photos.

If a file is renamed or moved, `MediaFingerprint` (file size plus SHA-256 of the first and last 64 KB) recognizes the old record and migrates its annotations to the new path. The primary key is still the path; fingerprint matching is incremental, so failure simply means “treat as a new photo”.

The inspector shows dimensions, ratio, size, time, camera, lens, exposure, GPS, and video details. EXIF is read on demand and cached, never eagerly for the whole library.

## Viewer

The viewer has three panes: a vertical thumbnail strip, the main image, and an inspector.

- ← / → browse; thumbnails follow automatically.
- `I` toggles the inspector; `T` toggles the thumbnail strip.
- `+` / `-` zoom; `0` fits to window; `1` is 100%; `F` is full screen.
- Scroll wheel or trackpad pinch zooms; drag pans when zoomed.
- `K` toggles video playback.
- Delete with ⌫ or the toolbar button.

Video playback uses AppKit’s `AVPlayerView`. SwiftUI’s `VideoPlayer` crashes in SPM-packaged apps because of `_AVKit_SwiftUI` type metadata, so it is intentionally not used.

## Appearance, density, and sorting

- Appearance follows system / light / dark, applied to `NSApp.appearance` and refreshed at window level.
- Grid density: compact (240 pt min column), standard (300 pt), large (380 pt).
- Sorting: filename ascending/descending, capture time ascending/descending. Descending filename reverses the current list rather than globally sorting Z→A, so folders stay coherent.

## Layout engine

Eight layouts are built into `PhotoBrowserCore/Layout/`. They are pure Swift and use ImageIO for HEIC decoding.

| # | Layout | Input | Order semantics |
| --- | --- | --- | --- |
| 01 | Color block + single photo | 1 image | — |
| 02 | Inset photo | 1 image | — |
| 03 | Scatter collage | 1 background + 1–6 small images | First image is the background |
| 04 | Three band | 1 large + 1–3 small | First image is the large one |
| 05 | Filmstrip | 1–3 images | Order is strip order |
| 06 | Stitch | 2+ images | Order is segment order |
| 07 | Camera frame | 1 image each | One full-resolution frame per source |
| 08 | Mixed pack | 2–72 images | Compact no-crop packing; order is placement order |

Two input contracts:

- **1:1** (01 / 02 / 07): one input → one output; selecting multiple photos means batch output.
- **N:1** (03 / 04 / 05 / 06 / 08): a group → one output, with recommended counts and limits.

The UI disables a layout below its reasonable minimum and explains how many more photos are needed. The engine itself is more tolerant and has fallbacks (derive tiles from one photo, reuse frames), but the UI does not offer results that are likely to look bad.

### Architecture

`LayoutPlanner` computes geometry only and emits `LayoutPlan` (canvas size, layers, sampled color, diagnostics). Sampling color is its only pixel operation. `LayoutRenderer` draws the plan, and `LayoutExporter` writes the result.

This split makes exact integer-geometry tests possible. Coordinates use a top-left origin, matching PIL and avoiding the classic vertical-flip bug.

### Layout studio

The studio has three panes: materials on the left, live preview in the center, layout list and parameters on the right.

- The left list order is the input order; drag or use the ⇅ buttons to reorder.
- The first image is labeled by role where that matters (“background” for scatter collage, “large image” for three band).
- `＋ Add photos` pulls more images from the current folder.
- Parameter changes are debounced and recomputed in roughly 10–30 ms.
- For cropped layouts, dragging a photo in the preview changes its crop focus; `Reset position` recenters it. Focus is stored per source image, so repeated uses of the same photo move together.
- Scatter collage tiles can be moved directly. Option-drag changes crop instead. Trackpad pinch scales a tile around the pinch point (0.4×–2.6×), affecting the exported result.
- Mixed pack tiles can be translated by drag. Scaling is intentionally not offered there because it would break the “no crop / original pixels” promise.

### Mixed pack

Mixed pack places landscape and portrait photos together without cropping or stretching them. It uses compact packing: photos are placed in input order into the uppermost-leftmost legal position around already placed rectangles, with configurable gap and padding.

Options:

- `packGap` — spacing as a fraction of canvas width.
- `packPadding` — margin around the canvas.
- `packBackground` — black or white.
- `packNativeSize` — lay out at source pixel size instead of scaling to a social canvas. This preserves 6K detail but produces a much larger image; export edge pixels are clamped for safety.

A fixed social ratio plus arbitrary source ratios plus zero cropping cannot fill a rectangle with no empty space. Mixed pack minimizes holes instead of pretending otherwise. Manual drag lets you further improve a specific arrangement.

### Stitch

Stitch stacks photos vertically into one long image. Each segment keeps its own aspect ratio and is never cropped. Width is fixed at 1080 px, with hard limits of 12,000 px per edge and 12 megapixels total. If limits are exceeded, the whole strip is scaled down proportionally. Segment gap is configurable at the 1080-px reference width.

### Camera frames

Photos are placed at original size inside a margin that carries camera and exposure data. Exports are full-resolution, not downscaled to 1080 px.

There are 22 templates in 6 families: bar, margin, overlay, editorial, dual, and vertical. Templates are declarative and use a “reference length” based on the photo’s short edge, so they scale consistently.

Notable mechanics:

- Anchors are band-relative (e.g. bottom-left), so they work for both landscape and portrait.
- Text lines with the same group stay centered together.
- Missing values remove the whole line instead of leaving `{lens_model}` literals.
- Font roles map to concrete fonts; Outfit is bundled under OFL.
- Brand logos are matched from EXIF `make`; 11 brands and 16 variants are supported.
- Opaque logos are marked `colorLocked` so tinting cannot turn them into black blocks.
- Text over photos automatically flips color based on local brightness.
- Horizontal wordmarks in vertical bars rotate 90°.
- `FrameAudit` checks overflow, missing logos, and text collisions in tests and CLI self-checks.

### Handwriting stickers

A white-background black-ink handwriting image can be locally cut out and placed into a frame. Ink darkness becomes alpha (`alpha = paper brightness − pixel brightness`), so dry-brush grayscale becomes real transparency instead of hard binary edges. Paper brightness is estimated from a histogram, not hard-coded to 255. The result is cropped to the ink bounds with a 1.5% margin.

Placement reuses the anchor system, rotates in vertical bars, and is pulled back inside the canvas if it overflows. Sources can be handwritten, generated elsewhere, or rendered from a calligraphy font.

### Export

Layout exports are newly composited images, not originals. They are 8-bit sRGB, flattened to no alpha channel, with no EXIF.

- **Format:** PNG (lossless) or JPEG (quality 0.94).
- **Scale:** 1x / 2x / 3x / 4x. Base canvases are 3:4 (1080×1440), 4:5 (1080×1350), 1:1 (1080×1080), 16:9 (1920×1080), and 9:16 (1080×1920).
- **Destination:** the folder currently selected in the main window. No extra `PhotoBrowser 导出` subfolder is created.
- **Naming:** `yyyy-MM-dd HHmmss <layout>.png|jpg`. 1:1 batch exports include the source filename instead of a meaningless `-3`. Names never overwrite existing files.
- **Product exclusion:** `ExportNaming.isExportProduct` recognizes the timestamp prefix and PNG/JPG extension. The scanner and organizer skip these files so exports never re-enter the library as source material.
- **Memory budget:** 1:1 batches keep finished images in memory for preview under a 1.5 GB budget. Over that, the button switches to streaming export: render one, write one, release one, with no per-image preview.
- **Source decoding:** cache keys include `item.id + maxPixelSize`, and decode is capped at 6144 px. This fixes the earlier bug where switching from 1x to 2x reused a small decoded image and made exports look blurry.

## AI editing

AI editing is a parallel branch to layout. Layout is N images → 1 geometric output. AI editing is N images → each image rewritten by the same prompt.

The workbench offers 12 built-in presets from GPT-Image-style playbooks (remove tourists, auto lighting, beauty, postcards, travel posters, and more) plus free-form input. Presets are data in `AIEditPresetLibrary`; adding one does not require UI changes.

Custom presets can be saved under “My presets” in `catalog.sqlite`, the same place as ratings and tags. Built-in presets can be modified and saved as your own.

There are two modes:

| | Per image (default) | Compose one group |
| --- | --- | --- |
| Output | N images | 1 image |
| Left pane | Processing queue | Material list with roles |
| Order | Processing order | Who is “image one” |

Multi-image presets automatically switch to compose mode and lock it. Free-form prompts can use either mode.

Comparison mode is declared by the preset: slider comparison for same-composition edits, side-by-side when output ratio differs.

**Image generation is not connected.** DeepSeek can understand images and write prompts but has no image output. The pipeline is:

```
photos + plain-language request → [intent layer, optional] → precise prompt → [image layer, required] → result
```

The two provider roles are independent. Until an image provider is configured, the workbench is an honest prompt generator: choose a preset, fill parameters, copy the final prompt, and use it in ChatGPT or another tool. Results are never written to disk automatically; exporting uses the same naming and directory rules as layout.

## Deletion and trash

Deletion always moves files to Trash, never permanent deletion. A toast offers Undo, which moves files back and restores their original index.

Entry points:

- Hover the thumbnail’s trash button, or right-click → Move to Trash.
- Select several items and use the selection bar.
- In the viewer, use the toolbar button or ⌫ / `⌘⌫`.

RAW/JPEG paired deletion is on by default: if a RAW and a bitmap with the same basename both exist, deleting one deletes both. It can be turned off in the More or View menu.

After deletion and undo, the list is re-sorted. This prevents the whole grid from falling back to scan order — a bug that once moved 19 of the first 20 photos after deleting one.

## Organizer

The Organizer classifies a messy export folder into **Photos/Videos → Date → (photo type)**.

1. Pick a source folder, defaulting to the first workspace root.
2. Pick a destination, defaulting to `整理结果/` inside the source.
3. Preview every final path read-only.
4. Confirm to move or copy.
5. Undo the last run from the log inside `.整理日志/`.

Classification rules:

- Photos and videos are separated; videos are not subdivided.
- Photos are grouped into HIF / RAW / iPhone / ordinary photos.
- The type layer is skipped when a day contains only one type.
- Date comes from EXIF → filename → file timestamp. Sony ARW EXIF is parsed with a small pure-Swift TIFF reader because ImageIO cannot open it.
- Name conflicts can auto-rename, skip, or overwrite.

Exported layout products are skipped by the organizer and scanner.

## Filesystem watcher

FSEvents watches workspace roots recursively without polling or one file descriptor per directory. Events are coalesced for 1.2 seconds, then only changed directories are snapshotted and reconciled with the in-memory list. New files are added with background metadata reads; removed files disappear; size changes are updated. No full rescan.

## App icon

```bash
swift Scripts/GenerateIcon.swift
iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
swift Scripts/GenerateIcon.swift --classic
```

The icon is drawn in code. The default is an opaque square because macOS 26 applies its own shape and shadow; adding built-in rounded corners and transparency creates a double-outline effect.

## Implementation map

| Requirement | Where |
| --- | --- |
| Drop / choose folders | `RootView.onDrop`, `AppState.chooseFolder` |
| Recursive scan | `MediaScanner` |
| JPG / PNG / HEIC / HIF / RAW / video | `SupportedFormats`, `MediaMetadataReader` |
| Masonry grid, no crop | `MasonryLayoutEngine`, `GalleryView` |
| Viewer and video | `ViewerView`, `ZoomableImageView`, `AVPlayerView` |
| Persistence | `AppPersistence`, `AppState` |
| Trash and undo | `TrashService`, `MediaPairing`, `ViewerAdvance` |
| Path canonicalization | `MediaPath` |
| Local catalog | `MediaCatalog`, `SQLiteDatabase` |
| Offline classification | `PhotoClassifier`, `SearchQuery` |
| Layout engine | `LayoutPlanner`, `LayoutRenderer`, `LayoutExporter`, `MixedPackLayout` |
| Organizer | `OrganizerPlanner`, `OrganizerRunner` |
| Filesystem watcher | `FolderWatcher`, `DirectorySnapshot` |

## Shortcuts

| Key | Action |
| --- | --- |
| `⌘O` | Choose folders |
| `⌘R` | Rescan |
| `⌘⇧O` | Organize folder |
| `⌘⇧W` | Close workspace |
| `⌘⌥S` / `⌘⌥I` | Toggle sidebar / inspector |
| `⌘A` | Select all |
| `⌘⌫` | Move selection or current image to Trash |
| Click / double-click | Select / open viewer |
| ESC | Clear selection / leave viewer |
| ← → ↑ ↓ | Move selection / browse viewer |
| Return / Space | Open viewer |
| `0`–`5` / `P` / `X` / `U` | Rate / pick / reject / clear flag |
| `⌘F` | Focus search |
| `K` | Play/pause video |
| `I` / `T` | Toggle inspector / thumbnail strip |
| `+` / `-` | Zoom in / out |
| `0` / `1` | Fit to window / 100% |
| `F` | Full screen |
| Scroll / pinch | Zoom |
| Horizontal trackpad swipe | Previous / next |

## License

MIT. See [LICENSE](LICENSE).
