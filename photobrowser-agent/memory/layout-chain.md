# layout-chain — append-only job ledger

Each finished job: input paths, layout, template, options, output paths, verification note. Append only; never edit earlier entries.

## 2026-12-15 — smoke test (verification, not a deliverable)

- Input: `iPhone/IMG_6283.JPG` (3024×4567, iPhone EXIF)
- Run: `photolayout --photos IMG_6283.JPG --layout frame --template bar-exif --out evidence/smoke`
- Output: `evidence/smoke/001_IMG_6283.jpg` 3024×4567, 5,169,382 bytes
- Verified visually: EXIF bar at bottom reads `Aperture | f/2.8  Shutter | 1/189  ISO | 64`, Apple logo bottom-left, maple-leaf photo intact.
- Run 2: 4 photos → `--layout three-band --ratio 3:4` → `evidence/smoke/layout.jpg` 1080×1440, 874,372 bytes. Structure verified via RESULT line only; no visual check recorded.
- Build: `swift build -c release --disable-sandbox` passed in 25.8 s.
