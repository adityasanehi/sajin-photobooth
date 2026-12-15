"""Detect photo slots from the transparent holes of an overlay PNG. Same algorithm as
ios/PhotoBooth/FrameEngine/SlotDetector.swift (spec: docs/FRAMES.md).

    .venv/bin/python detect_slots.py path/to/overlay.png     # prints a frame.json you can edit
    .venv/bin/python detect_slots.py --report                # detection vs the bundled packs' frame.json
"""
import json
import math
import sys
from pathlib import Path

from PIL import Image

LONG_EDGE = 512


def detect(png):
    im = Image.open(png).convert("RGBA")
    scale = LONG_EDGE / max(im.size)
    w, h = max(1, round(im.width * scale)), max(1, round(im.height * scale))
    a = im.getchannel("A").resize((w, h), Image.BOX).tobytes()
    hole = [v < 128 for v in a]

    label = [-1] * (w * h)
    comps = []  # [n, sx, sy, sxx, syy, sxy, touches_border]
    for start in range(w * h):
        if label[start] >= 0 or not hole[start]:
            continue
        cid, c, stack = len(comps), [0, 0.0, 0.0, 0.0, 0.0, 0.0, False], [start]
        label[start] = cid
        while stack:
            i = stack.pop()
            x, y = i % w, i // w
            px, py = x + 0.5, y + 0.5
            c[0] += 1; c[1] += px; c[2] += py; c[3] += px * px; c[4] += py * py; c[5] += px * py
            if x == 0 or y == 0 or x == w - 1 or y == h - 1:
                c[6] = True
            for j, ok in ((i - 1, x > 0), (i + 1, x < w - 1), (i - w, y > 0), (i + w, y < h - 1)):
                if ok and label[j] < 0 and hole[j]:
                    label[j] = cid
                    stack.append(j)
        comps.append(c)

    border = [*range(w), *range((h - 1) * w, h * w), *range(0, h * w, w), *range(w - 1, h * w, w)]
    border_opaque = any(not hole[i] for i in border)
    kept = [k for k, c in enumerate(comps) if c[0] >= 0.005 * w * h and (border_opaque or not c[6])]

    geo = {}
    for k in kept:
        n, sx, sy, sxx, syy, sxy, _ = comps[k]
        cx, cy = sx / n, sy / n
        mu20, mu02, mu11 = sxx / n - cx * cx, syy / n - cy * cy, sxy / n - cx * cy
        t = 0.5 * math.atan2(2 * mu11, mu20 - mu02)
        while t > math.pi / 4:
            t -= math.pi / 2
        while t <= -math.pi / 4:
            t += math.pi / 2
        if abs(math.degrees(t)) < 1.5:
            t = 0.0
        geo[k] = [t, cx, cy, math.inf, math.inf, -math.inf, -math.inf]
    for i, k in enumerate(label):
        g = geo.get(k)
        if g is None:
            continue
        dx, dy = i % w + 0.5 - g[1], i // w + 0.5 - g[2]
        cs, sn = math.cos(g[0]), math.sin(g[0])
        u, v = dx * cs + dy * sn, -dx * sn + dy * cs
        g[3], g[4], g[5], g[6] = min(g[3], u), min(g[4], v), max(g[5], u), max(g[6], v)

    slots = []
    for t, cx, cy, u0, v0, u1, v1 in geo.values():
        uc, vc = (u0 + u1) / 2, (v0 + v1) / 2
        X, Y = cx + uc * math.cos(t) - vc * math.sin(t), cy + uc * math.sin(t) + vc * math.cos(t)
        sw, sh = u1 - u0 + 3, v1 - v0 + 3  # pixel extent + 1 px bleed per side
        x0, x1 = max(0, (X - sw / 2) / w), min(1, (X + sw / 2) / w)
        y0, y1 = max(0, (Y - sh / 2) / h), min(1, (Y + sh / 2) / h)
        slots.append({"x": round(x0, 5), "y": round(y0, 5), "width": round(x1 - x0, 5), "height": round(y1 - y0, 5),
                      "rotation": round(math.degrees(t), 2)})

    slots.sort(key=lambda s: s["y"])
    tol = 0.25 * sorted(s["height"] for s in slots)[len(slots) // 2] if slots else 0
    rows = []
    for s in slots:
        if rows and s["y"] - rows[-1][0]["y"] <= tol:
            rows[-1].append(s)
        else:
            rows.append([s])
    return [s for row in rows for s in sorted(row, key=lambda s: s["x"])], im.size


def slot_error(hand, found, size=(1, 1)):
    """Largest |Δ| over x, y, width, height as a fraction of canvas, the same in 512-px detection pixels,
    and Δrotation (deg). Slots are matched by nearest centre."""
    centre = lambda s: (s["x"] + s["width"] / 2, s["y"] + s["height"] / 2)
    scale = LONG_EDGE / max(size)
    dims = {"x": size[0] * scale, "width": size[0] * scale, "y": size[1] * scale, "height": size[1] * scale}
    worst, worst_px, worst_rot = 0.0, 0.0, 0.0
    for s in hand:
        cx, cy = centre(s)
        m = min(found, key=lambda f: (centre(f)[0] - cx) ** 2 + (centre(f)[1] - cy) ** 2)
        worst = max(worst, *(abs(s[k] - m[k]) for k in dims))
        worst_px = max(worst_px, *(abs(s[k] - m[k]) * dims[k] for k in dims))
        worst_rot = max(worst_rot, abs(s.get("rotation", 0) - m["rotation"]))
    return worst, worst_px, worst_rot


if __name__ == "__main__":
    if sys.argv[1:] == ["--report"]:
        root = Path(__file__).resolve().parents[2] / "ios/PhotoBooth/Resources/Frames"
        for pack in sorted(p for p in root.iterdir() if (p / "frame.json").exists()):
            spec = json.loads((pack / "frame.json").read_text())
            found, size = detect(pack / "overlay.png")
            err, px, rot = slot_error(spec["slots"], found, size)
            print(f"{pack.name:<16} slots {len(found)}/{len(spec['slots'])}  max error {err * 100:.2f}% of canvas "
                  f"({px:.1f} px at 512)  rotation {rot:.2f}°")
    else:
        path = Path(sys.argv[1])
        slots, (cw, ch) = detect(path)
        slug = "-".join("".join(c if c.isalnum() else " " for c in path.parent.name.lower()).split()) or "frame"
        print(json.dumps({"id": slug, "name": slug.replace("-", " ").title(), "collection": "Custom", "version": 1,
                          "enabled": True, "canvas": {"width": cw, "height": ch}, "background": "#FFFFFF",
                          "overlay": path.name, "slots": slots}, indent=2))
