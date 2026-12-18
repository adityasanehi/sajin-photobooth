"""Turn magenta photo areas into transparent holes, for frames designed in tools that can't cut holes
(Canva). The designer fills each photo area with #FF00FF and exports a plain PNG; this writes
`<name>-frame.png` next to it, ready for Admin › Frames › Import, and prints the slots the iPad will find.

    python3 canva_holes.py "Snow Day.png" [more.png ...]
"""
import sys
from pathlib import Path

from PIL import Image

from detect_slots import detect

TOLERANCE = 90  # RGB distance from pure magenta; covers JPEG-ish noise and anti-aliased edges


def key(path):
    im = Image.open(path).convert("RGBA")
    px = im.load()
    for y in range(im.height):
        for x in range(im.width):
            r, g, b, _ = px[x, y]
            if ((255 - r) ** 2 + g ** 2 + (255 - b) ** 2) ** 0.5 < TOLERANCE:
                px[x, y] = (0, 0, 0, 0)
    out = path.with_name(path.stem + "-frame.png")
    im.save(out)
    return out, im.size


if __name__ == "__main__":
    for arg in sys.argv[1:]:
        out, (w, h) = key(Path(arg))
        slots, _ = detect(out)
        print(f"{out.name}: {w}×{h}, {len(slots)} photo slot{'s' if len(slots) != 1 else ''}")
        for i, s in enumerate(slots, 1):
            print(f"  {i}. x={s['x'] * w:.0f} y={s['y'] * h:.0f} w={s['width'] * w:.0f} h={s['height'] * h:.0f}"
                  f" rotation={s.get('rotation', 0)}°")
        if not slots:
            print("  No holes found: fill photo areas with pure #FF00FF.")
