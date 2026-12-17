# photobrowser-agent — workflows

## Setup

The CLI is already built at `./.build/release/photolayout`. Rebuild only if PhotoBrowserCore changed:

```bash
cd ~/Documents/ChatGPT/my-ai-flow/PhotoBrowser/photobrowser-agent
swift build -c release --disable-sandbox
```

`--disable-sandbox` is mandatory (SwiftPM internal manifest sandbox is denied on this machine). No other setup, no credentials, no network.

## Discovery (read-only, no confirmation needed)

```bash
./.build/release/photolayout --list
```

Prints all 8 layouts with input-count rules and all 22 frame templates with family and Chinese name. Use this to translate a vague request ("小红书封面") into a concrete layout + template.

## Job: framed photo (EXIF info bar)

Best for single shots the user wants to post with camera details.

```bash
./.build/release/photolayout \
  --photos /abs/path/IMG_6283.JPG \
  --layout frame --template bar-exif \
  --out ~/Documents/ChatGPT/my-ai-flow/PhotoBrowser/photobrowser-agent/output/<job>/
```

- 1:1 layout: one output per input, named `NNN_<source>.jpg`.
- Pick template by intent: `bar-exif` (aperture/shutter/ISO), `bar-id` (model only), `margin-logo` (clean), `mag-cover` (editorial), `overlay-exif` (text on photo), `corner-vert` (vertical bar).
- Output is **full source resolution** plus frame margins (e.g. a 3024×4567 photo → 3024×4567 canvas for `bar-exif`), not downscaled to 1080.
- Verify: open the output, confirm the EXIF text is legible and the logo matched the camera make.

## Job: multi-photo poster (N:1)

```bash
./.build/release/photolayout \
  --photos /abs/a.jpg,/abs/b.jpg,/abs/c.jpg,/abs/d.jpg \
  --layout three-band --ratio 3:4 \
  --out ~/Documents/ChatGPT/my-ai-flow/PhotoBrowser/photobrowser-agent/output/<job>/
```

Choose by input count and intent:

| Intent | Layout | Needs |
|---|---|---|
| One hero + small film strip | `three-band` | exactly 4 |
| Overlapping photo collage | `scatter-collage` | 2–7 (first = background) |
| Cinematic strip | `filmstrip` | 2–3, order = strip order |
| No-crop vertical long image | `stitch` | 2+, order = segment order |
| No-crop mixed-orientation mosaic | `mixed-pack` | 2–72, keeps every photo's aspect ratio |

- For `3:4` / `4:5` / `1:1` / `9:16`, default 1080-wide. Add `--scale 2` for 2× (2160/3840 depending on ratio).
- Verify dimensions with `sips -g pixelWidth -g pixelHeight` and open the image.

## Job: mixed frame-template comparison

When the user cannot decide which frame style fits:

1. Run `frame` once per candidate template into separate subdirectories of `output/<job>/`.
2. Keep source, template id and output path paired in `memory/layout-chain.md`.
3. Present 2–3 candidates; never dump all 22.

## Verification checklist (every job)

1. `RESULT {...}` line on stderr lists the written files — parse it, don't guess names.
2. `sips -g pixelWidth -g pixelHeight` on each output; report exact dimensions.
3. Open at least one output with the image viewer and describe what is actually visible (photo, text bar, background). If it looks wrong, say so and fix — do not report success on a structural signal alone.
4. Append to `memory/layout-chain.md`: input paths, layout, template, options, output paths, verification note.

## Handing off

- Need grading on the composed image → resolve-agent, with the composed image as a **new source** (never overwrite the original).
- Need a genuinely new image → image-agent.
- Need GUI-only features (rating, AI prompts, folder tidy, trash) → tell the user to do them in PhotoBrowser; no API exists.
