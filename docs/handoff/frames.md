# Handoff: frames

## Built
**Sample photos.** `ios/PhotoBooth/Resources/SamplePhotos/sample-01…12.jpg`: 12 real photos of friends, couples and selfies with varied skin tones. All are from Pexels (Pexels License). They are cropped to 4:3 (10 photos) or 3:4 (2 photos), resized to 1600 px on the long edge, JPEG q80, 2.4 MB in total. Sources are listed in `docs/design/PHOTO_CREDITS.md`, and the crop script is `tools/frames/prepare_samples.py`.

**FrameLibrary** (`FrameEngine/FrameLibrary.swift`). The public API is unchanged (`frames`, `reload()`, `previewImage(for:)`), and these were added:
- `init(bundleRoot:runtimeRoot:)`. The defaults are the bundled `Frames/` folder and `Paths.frames`.
- Runtime packs override bundled packs with the same id when their version is the same or higher.
- Invalid packs are skipped, and the reason is logged with `os.Logger` (category `frames`).
- Validation checks:
  - the id is safe to use as a folder name
  - the canvas is 100–10000 px per side
  - the background hex is valid
  - there are 1–16 slots, and every slot sits inside 0…1
  - `photoIndex` is between 0 and 15
  - overlay and preview are plain `.png` names (no path traversal)
  - the overlay exists and is exactly canvas size
- Frames are sorted by collection (Essentials → Film Club → Pop Club → Occasions → Venue, then any others A–Z), then by name.
- `previewImage(for:)` uses `preview.png` (downsampled to 900 px or less). If there isn't one, it renders the frame with the sample photos. Results are cached in `NSCache`.
- `install(from:)` uses security-scoped access, validates the folder, copies it to a staging folder, re-validates the copy, swaps it into `Paths.frames/<id>`, then reloads.
- `remove(id:)` only deletes runtime packs.
- `isRuntimeInstalled(_:)` tells admin which packs can be removed.

**Compositor** (`ImageCompositor/Compositor.swift`):
- **Render order:** background, then aspect-filled photos clipped to each slot (with clockwise rotation about the slot centre), then the overlay.
- **Memory:** every input is downsampled with ImageIO to the size it covers on the canvas, inside an `autoreleasepool`, and decoded one at a time. There is one shared `CIContext`.
- **`renderPreview`:** scales the canvas to `targetHeight`. Missing photos show as a faint paper tone.
- **`renderFinal`:** writes `strip.jpg` at canvas size, plus `photo-N.jpg` for every photo passed in, with the filter applied, at the captured resolution.
- **Filters:**
  - Mono: desaturated, slight contrast boost, soft S-curve
  - Film: warmer white balance, lifted blacks, softer highlights, 0.9 saturation, soft-light grain
  - Soft: lifted shadows, a touch warmer, slightly less saturation and contrast
- `Compositor.color(hex:)`, `downsample`, `pixelSize` and `writeJPEG` are available for reuse.

**11 frame packs** in `Resources/Frames/`. Each has `frame.json`, a transparent `overlay.png` at canvas size and a `preview.png` (600 px tall or less, 900 px wide or less).

| id | collection | layout | canvas |
|---|---|---|---|
| classic-mono | Essentials | vertical 4-cut, black | 1200×3600 |
| minimal-ivory | Essentials | vertical 4-cut, ivory | 1200×3600 |
| twin-cut | Essentials | two 2×6 strips on a 4×6 (8 slots, `photoIndex` repeats 0–3) | 1200×1800 |
| postcard-seoul | Essentials | single-photo postcard with stamp and postmark | 1800×1200 |
| vintage-film | Film Club | film strip: sprockets, frame numbers, edge print | 1200×3600 |
| contact-sheet | Film Club | 2×2 contact sheet with grease-pencil pick | 1800×1200 |
| pastel-grid | Pop Club | 2×2 rounded grid with side panel | 1800×1200 |
| y2k-polaroid | Pop Club | 4 rotated polaroids (±4–6°), stickers | 1200×1800 |
| birthday | Occasions | horizontal 4-cut, confetti | 3600×1200 |
| winter-holiday | Occasions | vertical 4-cut, pine and snowflakes | 1200×3600 |
| venue-seongsu | Venue | "Sajin House, Seongsu" branded 4-cut | 1200×3600 |

All slots are 4:3 landscape so camera frames crop very little. Each pack's `requiredPhotos` is 4 or fewer (the postcard needs 1).

**Generator.** `tools/frames/generate.py` rebuilds every pack, plus the review renders in `docs/design/frames/*.jpg`:
```sh
cd tools/frames && python3 -m venv .venv && .venv/bin/pip install pillow && .venv/bin/python generate.py
```
It is deterministic, draws at 2× and downsamples, and its composition matches Compositor.swift. The OFL fonts and their licences are in `tools/frames/fonts/` and the design agent may reuse them. They are: Instrument Serif, DM Serif Display, IBM Plex Mono, Archivo Black, Bebas Neue, Gowun Batang, Black Han Sans, Bagel Fat One and Gaegu.

## Verified
- `FrameEngineTests`, 8 tests, all passing on the shared iPad Air 11" (M3) simulator:
  - aspect-fill geometry
  - rotated-slot pixel check (45° slot: the centre and the rotated tip are photo, the old corner is background)
  - validation rejects bad packs
  - a minimal JSON gets the spec defaults
  - all bundled packs load, sort correctly, fit a 4-photo selection and produce previews
  - install overrides a bundled pack, remove restores it, and an invalid install leaves nothing behind
  - `renderFinal` with every filter gives `strip.jpg` at canvas size and `photo-1…4` at the input size
  - `renderPreview` hits the target height
- The whole suite passes (`BackendE2ETests` skipped) except one failure in `CameraFlowTests.swift:37`, which is not my code. `BackendE2ETests` need a running backend.
- I compared Swift-rendered strips (written to `<app tmp>/frames-review/` by the test) against the Python renders. They line up, and I checked the filters by eye.

## Coordinator: please merge
1. **Models.swift decoding bug.** `FrameDefinition` and `FrameSlot` use synthesized `Decodable`, which ignores property defaults. So `version`, `enabled`, `background` and slot `rotation` are actually required, even though the spec treats them as optional. Please add a tolerant `init(from:)` (as `AppConfig` has). Until then, `FrameLibrary.withDefaults()` fills in the missing keys; after the fix, delete it. The generated packs write `rotation` explicitly. This request is also logged in `docs/REQUESTS.md`.
2. Optional: the Python composition in `generate.py` is the reference for the backend if it ever needs to render previews.

## Known gaps
- Not tested on a real iPad Air 2. Memory is kept low by design (the largest buffer is the 1200×3600 RGBA canvas, about 17 MB, plus one slot-sized photo at a time), but I haven't measured it on the device.
- When a pack has no `preview.png`, `previewImage(for:)` renders it on the main actor, which takes about 50 ms per pack, and the result is cached. All bundled packs ship a preview.png, so this only affects runtime packs without one.
- Overlays are static artwork, so there is no dynamic date or session number on the strips.
- `tools/frames/fonts` is about 22 MB, mostly the Korean fonts. It is only used by the generator and is not bundled in the app.
