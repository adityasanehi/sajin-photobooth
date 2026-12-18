# Authoring frames

A frame is one PNG: the artwork with **fully transparent holes** where the photos go. Sajin finds the holes, works out the slots, and writes the frame.json for you.

## Export
- **Format:** PNG-24 with alpha (sometimes called "PNG-32" or "transparency on"). Don't use PNG-8 or JPEG.
- **Canvas:**

  | Print | Pixels |
  |---|---|
  | 2×6" strip @ 600 dpi | 1200 × 3600 |
  | 4×6" portrait @ 300 dpi | 1200 × 1800 |
  | 4×6" landscape @ 300 dpi | 1800 × 1200 |
  | 6×2" horizontal strip @ 600 dpi | 3600 × 1200 |

  Any size from 100 to 10000 px per side works. The final print is rendered at the PNG's size.
- **Holes:**
  - Make them 100% transparent. Erase or mask them; don't lower the opacity of a fill. Anything under 50% alpha counts as a hole.
  - Make each hole at least about 0.5% of the canvas. Smaller transparent specks are ignored.
  - Rotated holes are fine (polaroid style), and so are rounded corners.
  - Holes can touch the edge (full-bleed) as long as the artwork is opaque somewhere along the edge.
  - Aim for 4:3 landscape or 3:4 portrait holes, close to the camera's shape, so faces aren't cropped.
- **Everything else:** keep it opaque. Stickers may overlap a hole's edge, but a sticker that cuts a hole in two makes two slots.
- **Floating design:** if the artwork floats on a fully transparent canvas (no opaque pixel on any edge), the transparent area around it is treated as background, not a slot.
- **Bleed:** Sajin places each photo one detection pixel past the hole on every side, so you'll never see a hairline gap. Keep important artwork a few pixels away from the hole's edge.

## Tools that can't cut holes (Canva)
Fill each photo area with pure magenta `#FF00FF` and export a plain PNG at 1× with compression off. Then run:

```sh
cd tools/frames && python3 canva_holes.py "Snow Day.png"   # writes "Snow Day-frame.png", lists the slots found
```

The script turns the magenta into transparent holes and reuses the slot detection. Avoid colours close to magenta (for example `#FF33CC`) elsewhere in the design, because they're cut out too.

## Install
- **On the iPad:** Admin › Frames › Import, then pick either the PNG itself or a folder that contains `overlay.png`. The pack id comes from the file or folder name (`Summer Night.png` becomes `summer-night`, shown as "Summer Night" in the "Custom" collection). The first install writes `frame.json` and a `preview.png` into the installed copy, so detection runs only once.
- **Backend:** upload a zipped pack folder as usual.

## frame.json (optional)
You only need a frame.json to override what detection can't know. Keys you leave out keep their defaults:

```json
{ "name": "Café Postcard", "collection": "Venue", "background": "#F4EFE6" }
```

| Key | Default |
|---|---|
| `id` | folder or file name, slugified |
| `name` | Title Case of the id |
| `collection` | `Custom` (gallery order: Essentials, Festive, Film Club, Pop Club, Occasions, Venue, then others A–Z) |
| `background` | `#FFFFFF`, painted under the photos and shown through any semi-transparent art |
| `version` | 1. A higher or equal version replaces an installed pack with the same id |
| `enabled` | true |

To change the **slot order** or reuse a photo across slots (`photoIndex`, e.g. a twin strip that shows the same 4 photos twice), include a full `slots` array. Generate a starting point with:

```sh
cd tools/frames && .venv/bin/python detect_slots.py path/to/overlay.png > frame.json
```

The command prints the same slots the iPad would detect. Edit the order, or add `"photoIndex": n` to a slot. Slots are normalized 0–1, origin top-left, with `rotation` in degrees clockwise about the slot centre. Detected slots are numbered in reading order: top to bottom (holes whose tops are within a quarter of a slot height count as one row), then left to right.

## How detection works
This algorithm is identical in `FrameEngine/SlotDetector.swift` and `tools/frames/detect_slots.py`.
1. Read the alpha channel and downsample it to a 512 px long edge.
2. A pixel is a hole when its alpha is below 128.
3. Group hole pixels into 4-connected regions, and keep regions that cover at least 0.5% of the canvas.
4. Drop the region around the outside only when no edge pixel is opaque.
5. For each region, find its centroid and its orientation from second moments (PCA). An angle under 1.5° counts as 0, and the slot is then the bounding box. Otherwise the slot is rotated and sized by its extent along the principal axes.
6. Grow each slot by 1 px on every side, normalize to the canvas, and sort in reading order.

Limitation: second moments can't tell how a **square** hole is rotated, so a rotated square is placed as its upright bounding box. The overlay still clips the photo correctly, it's just cropped a little more. To get an exact rotation for a square hole, set `rotation` in frame.json.
