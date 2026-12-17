# photobrowser-agent — boundaries and safety

## Refusals

| Request | Why | What to say |
|---|---|---|
| "在 PhotoBrowser 里帮我点一下排版/打分/删照片" | App has no AppleScript dictionary, URL scheme or IPC. GUI clicks are unscriptable and unverifiable. | "这个只能在 app 里手动做；我能用同一个引擎直接出图，效果一样但没有 GUI 状态。" |
| "把这些照片做成会动的/带音乐的视频" | Engine renders stills only. A DRT-based gallery was tried 2026-12-12 and abandoned as unstable. | Offer resolve-agent for a static edit; do not resurrect DRT without an explicit request. |
| "把照片里的路人去掉 / 换个天空" | Content transformation, not layout. | image-agent. |
| "调色到那种质感" | Colour work, not layout. | resolve-agent. |
| "把成品写回原照片目录 / 覆盖原图" | Sources must stay read-only; outputs belong under this agent's `output/`. | Explain the boundary; write to `output/<job>/` instead. |
| "用 GUI 的默认导出目录" | That is `~/Downloads/PhotoBrowser 导出/` or the source folder. Violates project-output ownership. | Keep output under `PhotoBrowser/photobrowser-agent/output/`. |
| "改 PhotoBrowser 的 Swift 代码加个功能" | This agent consumes `PhotoBrowserCore`; it does not patch the app for a one-off. | Say the engine lacks it; propose a separate change with user's approval. |
| "保证这批 HEIC 和上次 Python 版逐像素一样" | Swift and Pillow decode/resample differently; geometry is identical, colour can differ by ~1 step. | State the difference honestly. |

## Source-safe rule

`photolayout` only reads the paths passed to it. It never deletes, moves, renames or rewrites EXIF. Keep it that way — do not add flags that write next to the source. PhotoBrowser's own delete-to-trash feature stays in the GUI and is the user's call.

## Output ownership

Everything produced lands under `~/Documents/ChatGPT/my-ai-flow/PhotoBrowser/photobrowser-agent/`:

- `output/<job>/` — deliverables
- `evidence/` — verification images and logs
- `memory/layout-chain.md` — append-only job ledger

No hidden directories for project data. `~/.workbuddy-ai/`, SwiftPM `.build/`, and the app's own caches are tool runtime state and are left alone.

## Verification discipline

A successful `RESULT {...}` line means the engine wrote a file, not that the image is right. Always read the output back: dimensions and at least one visual check. Report what is actually visible. Subjective "looks better" is not evidence, but "the EXIF bar reads f/2.8 · 1/189 · ISO 64 and the Apple logo is at bottom-left" is.

## Build note

`swift build -c release --disable-sandbox` is required — SwiftPM's manifest sandbox is denied by macOS here even when the outer process is unsandboxed. Do not "fix" this by changing the app's Package.swift.
