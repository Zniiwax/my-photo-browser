# Trademark notice — brand logos in this directory

All brand names, logos, and marks in this directory are the property of their
respective trademark holders. They are **not** owned by PhotoBrowser.

- PhotoBrowser is a **personal, non-commercial** project.
- These logos are included only so a photographer can stamp the camera that took
  a photo onto their own image (a camera-info watermark). Their presence does
  **not** imply any affiliation with, sponsorship by, or endorsement from the
  trademark holders.
- PhotoBrowser claims **no rights** over these marks.
- **Removal on request:** if you are a rights holder (or authorized agent) and
  want a logo removed, open an issue or contact the maintainer and it will be
  taken down promptly.

This whole directory is **self-contained and disposable** — deleting
`Sources/PhotoBrowserCore/Resources/Logos/` and dropping the `Logos` entry from
`Package.swift` removes every bundled brand logo at once.
The frame/watermark feature then falls back to plain EXIF text (e.g. the camera
model string). No other code depends on the files here beyond `logos.json`.

Note on `apple/symbol.png`: it is rasterised from the Apple mark glyph (`U+F8FF`)
built into the macOS system font — see `Scripts/MakeAppleLogo.swift`. It is the
Apple-owned mark like every other file here, just with no separate `.svg` source.

> Reassess before any commercial release: at that point, switch to "no bundled
> trademarks + user-import only" or obtain licensing.
