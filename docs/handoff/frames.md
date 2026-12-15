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

**Original 11 frame packs** in `Resources/Frames/` (classic-mono and venue-seongsu were later removed at the user's request; the current set is in "Final frame set" below). Each has `frame.json`, a transparent `overlay.png` at canvas size and a `preview.png` (600 px tall or less, 900 px wide or less).

| id | collection | layout | canvas |
|---|---|---|---|
| minimal-ivory | Essentials | vertical 4-cut, ivory | 1200×3600 |
| twin-cut | Essentials | two 2×6 strips on a 4×6 (8 slots, `photoIndex` repeats 0–3) | 1200×1800 |
| postcard-seoul | Essentials | single-photo postcard with stamp and postmark | 1800×1200 |
| vintage-film | Film Club | film strip: sprockets, frame numbers, edge print | 1200×3600 |
| contact-sheet | Film Club | 2×2 contact sheet with grease-pencil pick | 1800×1200 |
| pastel-grid | Pop Club | 2×2 rounded grid with side panel | 1800×1200 |
| y2k-polaroid | Pop Club | 4 rotated polaroids (±4–6°), stickers | 1200×1800 |
| birthday | Occasions | horizontal 4-cut, confetti | 3600×1200 |
| winter-holiday | Festive (moved from Occasions) | vertical 4-cut, pine and snowflakes | 1200×3600 |

All slots are 4:3 landscape so camera frames crop very little. Each pack's `requiredPhotos` is 4 or fewer (the postcard needs 1).

**Generator.** `tools/frames/generate.py` rebuilds every pack, plus the review renders in `docs/design/frames/*.jpg`:
```sh
cd tools/frames && python3 -m venv .venv && .venv/bin/pip install pillow && .venv/bin/python generate.py
```
It is deterministic, draws at 2× and downsamples, and its composition matches Compositor.swift. The OFL fonts and their licences are in `tools/frames/fonts/` and the design agent may reuse them. They are: Instrument Serif, DM Serif Display, IBM Plex Mono, Archivo Black, Bebas Neue, Gowun Batang, Black Han Sans, Bagel Fat One and Gaegu.

## Slot auto-detection (overlay-only packs)
- **`detectSlots(overlay:)`** (`FrameEngine/SlotDetector.swift`) implements the coordinator's spec exactly:
  - alpha at a 512 px long edge, hole = alpha < 128
  - 4-connected components of at least 0.5% of the canvas
  - the outside background is dropped only when the border has no opaque pixel
  - PCA orientation (under 1.5° counts as 0, giving an axis-aligned box); otherwise the extent along the principal axes
  - 1 px bleed on every side, normalized, in reading order

  Memory: only a ≤ 512 px RGBA scratch copy (about 1 MB, freed once alpha is read), an 8-bit alpha buffer and an Int32 label buffer. Every per-pixel loop is allocation-free. The Python twin is `tools/frames/detect_slots.py`.
- **Loading:**
  - A pack with no frame.json, or one whose frame.json has no `slots`, gets its definition from the overlay. Keys present in a partial frame.json (name, collection, background…) are kept.
  - Defaults: id = slugified folder name, name = its Title Case, collection "Custom", background `#FFFFFF`, version 1, canvas = overlay size.
  - Runtime packs (`Paths.frames`) get the generated frame.json and a missing preview.png written once. Bundled packs are only detected in memory, never written.
- **`install(from:)`** accepts a pack folder or a bare `.png` (which becomes `<slug>/overlay.png`). Detection, frame.json and preview.png all happen in the staging copy, and the staging copy is removed on any error. An opaque PNG with no holes is rejected.
- **Generator change:** all 11 sample overlays are now exported the way the guide says: background colour everywhere except fully transparent holes. Renders are unchanged.
- **Authoring guide:** `docs/FRAMES.md`.

**Detection vs hand-written frame.json** for the 11 bundled overlays. The max |Δ| over x, y, width and height is a fraction of the canvas, with nearest-centre matching. The Swift `SlotDetectorTests` and the Python `detect_slots.py --report` agree to within 0.05%.

| pack | slots | max error | in 512-px detection px | Δ rotation |
|---|---|---|---|---|
| minimal-ivory, winter-holiday | 4/4 | 1.47% | 2.5 | 0° |
| vintage-film | 4/4 | 1.43% | 2.4 | 0° |
| birthday | 4/4 | 1.30% | 2.5 | 0° |
| y2k-polaroid (rotated ±4–6°) | 4/4 | 0.82% | 3.0 | 0.12° |
| contact-sheet | 4/4 | 0.76% | 2.6 | 0° |
| twin-cut | 8/8 | 0.70% | 2.9 | 0° |
| postcard-seoul | 1/1 | 0.62% | 2.4 | 0° |
| pastel-grid | 4/4 | 0.61% | 2.1 | 0° |

The worst case is 3 detection pixels, and 2 of those are the spec's deliberate bleed (1 px each side, and one 512-scale px is 0.58% of a 1200 px strip width). Without the bleed, every pack is within about 1 px. Twin-cut slots come out in reading order (L1, R1, L2…) with no `photoIndex`, so an overlay-only version of it would need 8 photos. That's exactly the case FRAMES.md tells designers to solve with a `slots` array.

## Festive collection + more Y2K

- **New packs:** all are drawn from scratch by `tools/frames/generate.py` (no brand or character art, OFL fonts only). Research sources are in `docs/design/frames/CHRISTMAS_RESEARCH.md`, and review renders in `docs/design/frames/<id>.jpg`.
- **Festive collection:** "Festive" now holds the Christmas and New Year packs, plus winter-holiday, which moved out of Occasions (version 1 → 2). `FrameLibrary.collectionOrder` puts it second, after Essentials.
- **Y2K:** three new packs. y2k-chrome and y2k-flip-phone join y2k-polaroid in Pop Club; y2k-christmas is in Festive. Helpers:
  - `chrome_text`: bubble lettering with a chrome-gradient fill
  - `holo_background`: an iridescent gradient
  - `ui_window`: an early-2000s bevelled window with a title bar
- **American Christmas** (christmas-ugly-sweater, christmas-north-pole, christmas-fireplace):
  - pixel-knit Fair-Isle motifs, all three drawn for Sajin: a reindeer, a tree and a snowflake
  - C9 bulbs
  - a running-bond brick wall, a mantel with stockings and a "Milk & Cookies for Santa" note
- **Removed at the user's request:** christmas-gingerbread, christmas-snowy-night, classic-mono and venue-seongsu. Their folders, generator functions and review renders are gone.
  - FrameEngineTests' install/override test now uses minimal-ivory.
  - The backend README example now uses minimal-ivory.
  - No app code names a frame id: the welcome collage and the gallery default both use the loaded list.
  - Venue now has no packs, so it no longer shows up as a collection.
- **Checks:** every pack detects all its slots, with a worst error of 1.47% (2.6 px at 512).
  - Swift FrameEngineTests and SlotDetectorTests pass (17 of 17), including `testDetectionMatchesHandWrittenBundledPacks` over all 22 packs.
  - `detect_slots.py --report` and the backend's `app.slots.detect_slots` agree on every pack. twin-cut is the exception, but only in slot order: the backend reads its slots row by row, while the hand-written frame.json goes down each strip.
  - Backend `tests/test_slots.py`: 5 of 5 pass.
  - Regenerating leaves the other packs byte-identical.

## Final frame set (22 packs, about 10 MB in `Resources/Frames`)

- **Essentials:** minimal-ivory (1×4), twin-cut (2 × 2×6 strips), postcard-seoul (1 photo)
- **Festive, Christmas:**
  - christmas-classic (1×4, candy-cane border, holly)
  - christmas-cozy-plaid (2×2 landscape, tartan)
  - christmas-ribbon (2×2 portrait, ivory with a red bow)
  - christmas-pastel-ornament (1×4, pink and mint, tinsel and ornaments)
  - christmas-ugly-sweater (1×4, Fair-Isle knit)
  - christmas-north-pole (2×2 landscape, candy stripes, C9 lights, "Season's Greetings")
  - christmas-fireplace (1×4, brick, garland, stockings, note to Santa)
  - y2k-christmas (1×4, glitter, pink and silver tinsel, "xoxo merry xmas")
  - winter-holiday (1×4, pine and snowflakes)
- **Festive, New Year:**
  - newyear-midnight (1×4, ink and gold, "2027")
  - newyear-seollal (2×2 portrait, 색동, goat for 정미년)
  - newyear-confetti (2×2 landscape)
- **Film Club:** vintage-film (1×4 film strip), contact-sheet (2×2)
- **Pop Club:**
  - pastel-grid (2×2)
  - y2k-polaroid (4 rotated polaroids)
  - y2k-chrome (1×4, holographic, chrome "Y2K 4EVER", butterflies)
  - y2k-flip-phone (2×2 retro UI windows, flip phone "LOL :)")
- **Occasions:** birthday (3600×1200 horizontal 4-cut)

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

- `SlotDetectorTests`, 9 tests, all passing:
  - 4 vertical holes plus a tiny speck (ignored)
  - shuffled 2×2 grid comes back in reading order
  - an 8° rotated hole (rotation within 1°, centre within 1%)
  - a full-bleed hole touching 3 edges (kept, and it validates)
  - a floating card on a transparent canvas (background dropped, window kept)
  - all 11 bundled overlays match their frame.json within 3.5 detection px and 1°
  - a bare PNG install writes frame.json, overlay.png and a 600 px preview.png, and reloading gives identical slots
  - a partial frame.json keeps its overrides
  - an opaque PNG is rejected and leaves nothing behind
- `FrameEngineTests`: all 8 still pass.

## Coordinator: please merge
1. **Models.swift decoding bug.** `FrameDefinition` and `FrameSlot` use synthesized `Decodable`, which ignores property defaults. So `version`, `enabled`, `background` and slot `rotation` are actually required, even though the spec treats them as optional. Please add a tolerant `init(from:)` (as `AppConfig` has). Until then, `FrameLibrary.withDefaults()` fills in the missing keys; after the fix, delete it. The generated packs write `rotation` explicitly. This request is also logged in `docs/REQUESTS.md`.
2. In `ARCHITECTURE.md`, mark frame.json as optional and link `docs/FRAMES.md`. This request is also in REQUESTS.md.
3. The platform agent should let the admin import picker accept `.png` as well as folders. Requested in REQUESTS.md.
4. Optional: the Python composition in `generate.py` is the reference for the backend if it ever needs to render previews.

## Known gaps
- Not tested on a real iPad Air 2. Memory is kept low by design (the largest buffer is the 1200×3600 RGBA canvas, about 17 MB, plus one slot-sized photo at a time), but I haven't measured it on the device.
- When a pack has no `preview.png`, `previewImage(for:)` renders it on the main actor, which takes about 50 ms per pack, and the result is cached. All bundled packs ship a preview.png, so this only affects runtime packs without one.
- Overlays are static artwork, so there is no dynamic date or session number on the strips.
- Second moments can't determine how a square hole is rotated, so a rotated square falls back to its upright bounding box. The overlay still clips it correctly, with a little extra crop. This is documented in FRAMES.md.
- Detecting a runtime pack's slots on load runs on the main actor (about 50–100 ms, once per pack). Installs from admin go through `install(from:)` on the main actor too.
- `tools/frames/fonts` is about 22 MB, mostly the Korean fonts. It is only used by the generator and is not bundled in the app.
