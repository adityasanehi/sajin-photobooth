"""Slot detection from an overlay's transparent holes.

Shared spec with the Swift detector in FrameEngine: change both together.
1. Alpha channel, box-downsampled so the long edge is 512 px (never upscaled).
2. Hole pixel: alpha < 128. 4-connected components.
3. Keep components with area >= 0.5% of the downsampled canvas.
4. If no border pixel is opaque, the component touching the border is the outside background: drop it.
   Otherwise keep everything (holes touching the edge are full-bleed slots).
5. Per component (pixel centres): centroid + covariance. Angle = 0.5*atan2(2*sxy, sxx-syy) in degrees,
   folded into (-45, 45]. |angle| < 1.5 -> rotation 0, axis-aligned bounding box. Otherwise rotation = angle
   (clockwise, y-down) and the rect is the extent of the pixel centres along the rotated axes, +0.5 px each side,
   centred on the midpoint of that extent.
6. Grow 1 downsampled px on every side, clamp to the canvas, normalize to 0..1 (4 decimals).
7. Reading order: sort by top; a slot starts a new row when its top is more than 25% of the median slot
   height below the first slot of the current row; within a row sort by left. photoIndex = position.
"""
import io
import math
import statistics

from PIL import Image

TARGET_EDGE = 512
HOLE_ALPHA = 128
MIN_AREA = 0.005
FLAT_DEGREES = 1.5
ROW_TOLERANCE = 0.25


def detect_slots(png: bytes) -> tuple:
    """-> (canvas width, canvas height, [slot dicts in reading order])."""
    im = Image.open(io.BytesIO(png))
    W, H = im.size
    alpha = im.convert("RGBA").getchannel("A")
    scale = min(1.0, TARGET_EDGE / max(W, H))
    w, h = max(1, round(W * scale)), max(1, round(H * scale))
    if (w, h) != (W, H):
        alpha = alpha.resize((w, h), Image.BOX)
    hole = bytes(1 if v < HOLE_ALPHA else 0 for v in alpha.tobytes())

    border = [*range(w), *range((h - 1) * w, h * w), *range(0, h * w, w), *range(w - 1, h * w, w)]
    drop_border = all(hole[i] for i in border)

    seen = bytearray(w * h)
    slots = []
    for start in range(w * h):
        if not hole[start] or seen[start]:
            continue
        seen[start] = 1
        stack, px, touches = [start], [], False
        while stack:
            i = stack.pop()
            px.append(i)
            x, y = i % w, i // w
            touches |= x == 0 or y == 0 or x == w - 1 or y == h - 1
            for j, ok in ((i - 1, x > 0), (i + 1, x < w - 1), (i - w, y > 0), (i + w, y < h - 1)):
                if ok and hole[j] and not seen[j]:
                    seen[j] = 1
                    stack.append(j)
        if len(px) >= MIN_AREA * w * h and not (drop_border and touches):
            slots.append(_slot(px, w, h))
    return W, H, _reading_order(slots)


def _slot(px: list, w: int, h: int) -> dict:
    n = len(px)
    xs = [i % w + 0.5 for i in px]
    ys = [i // w + 0.5 for i in px]
    cx, cy = sum(xs) / n, sum(ys) / n
    sxx = sum((x - cx) ** 2 for x in xs) / n
    syy = sum((y - cy) ** 2 for y in ys) / n
    sxy = sum((x - cx) * (y - cy) for x, y in zip(xs, ys)) / n
    deg = math.degrees(0.5 * math.atan2(2 * sxy, sxx - syy))
    if deg > 45:
        deg -= 90
    elif deg <= -45:
        deg += 90

    if abs(deg) < FLAT_DEGREES:
        deg = 0.0
        x0, x1, y0, y1 = min(xs) - 0.5, max(xs) + 0.5, min(ys) - 0.5, max(ys) + 0.5
    else:
        c, s = math.cos(math.radians(deg)), math.sin(math.radians(deg))
        us = [(x - cx) * c + (y - cy) * s for x, y in zip(xs, ys)]
        vs = [-(x - cx) * s + (y - cy) * c for x, y in zip(xs, ys)]
        u0, u1, v0, v1 = min(us) - 0.5, max(us) + 0.5, min(vs) - 0.5, max(vs) + 0.5
        mu, mv = (u0 + u1) / 2, (v0 + v1) / 2
        mx, my = cx + mu * c - mv * s, cy + mu * s + mv * c
        bw, bh = u1 - u0, v1 - v0
        x0, x1, y0, y1 = mx - bw / 2, mx + bw / 2, my - bh / 2, my + bh / 2

    x0, y0, x1, y1 = max(0, x0 - 1), max(0, y0 - 1), min(w, x1 + 1), min(h, y1 + 1)
    return {"x": round(x0 / w, 4), "y": round(y0 / h, 4), "width": round((x1 - x0) / w, 4),
            "height": round((y1 - y0) / h, 4), "rotation": round(deg, 2)}


def _reading_order(slots: list) -> list:
    if not slots:
        return []
    tol = ROW_TOLERANCE * statistics.median(s["height"] for s in slots)
    rows = []
    for s in sorted(slots, key=lambda s: s["y"]):
        if rows and s["y"] - rows[-1][0]["y"] <= tol:
            rows[-1].append(s)
        else:
            rows.append([s])
    ordered = [s for row in rows for s in sorted(row, key=lambda s: s["x"])]
    for i, s in enumerate(ordered):
        s["photoIndex"] = i
    return ordered
