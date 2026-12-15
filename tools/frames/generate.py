"""Generates the bundled frame packs (frame.json + overlay.png + preview.png) and review renders.

    cd tools/frames && python3 -m venv .venv && .venv/bin/pip install pillow
    .venv/bin/python generate.py            # writes ios/PhotoBooth/Resources/Frames/* and docs/design/frames/*.jpg

Deterministic: same fonts + sample photos give identical output. Fonts (OFL) live in tools/frames/fonts.
Layout units are final canvas pixels; overlays are drawn at 2x and downsampled for clean edges.
"""
import json
import math
import random
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FONTS = HERE / "fonts"
OUT = ROOT / "ios/PhotoBooth/Resources/Frames"
SAMPLES = ROOT / "ios/PhotoBooth/Resources/SamplePhotos"
DOCS = ROOT / "docs/design/frames"
SS = 2  # supersampling

SERIF, SERIF_I = "InstrumentSerif-Regular.ttf", "InstrumentSerif-Italic.ttf"
DSERIF, DSERIF_I = "DMSerifDisplay-Regular.ttf", "DMSerifDisplay-Italic.ttf"
MONO, MONO_M, MONO_SB = "IBMPlexMono-Regular.ttf", "IBMPlexMono-Medium.ttf", "IBMPlexMono-SemiBold.ttf"
KR_SERIF, KR_SERIF_B = "GowunBatang-Regular.ttf", "GowunBatang-Bold.ttf"
KR_BLACK, POP, HAND = "BlackHanSans-Regular.ttf", "BagelFatOne-Regular.ttf", "Gaegu-Bold.ttf"
BLACK, COND = "ArchivoBlack-Regular.ttf", "BebasNeue-Regular.ttf"


@lru_cache(None)
def font(name, size):
    return ImageFont.truetype(str(FONTS / name), round(size * SS))


def hexrgba(h, a=255):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + ((int(h[6:8], 16),) if len(h) == 8 else (a,))


class Canvas:
    """RGBA drawing surface in canvas pixels, backed by a SS-times larger image."""

    def __init__(self, w, h, fill=(0, 0, 0, 0)):
        self.w, self.h = w, h
        self.im = Image.new("RGBA", (round(w * SS), round(h * SS)), fill)
        self.d = ImageDraw.Draw(self.im)
        self.texts = []  # (x0, y0, x1, y1, text) ink boxes in canvas px, for the layout audit in save_pack

    def note_text(self, x, y, s, fo, anchor, stroke=0, track=0):
        l, t, r, b = fo.getbbox(s, anchor=anchor, stroke_width=round(stroke * SS))
        if track:  # tracked text is laid out per glyph: widen the box by the tracking, keep it centred on the anchor
            extra = track * SS * (len(s) - 1)
            l, r = l - extra * {"l": 0, "m": 0.5, "r": 1}[anchor[0]], r + extra * {"l": 1, "m": 0.5, "r": 0}[anchor[0]]
        self.texts.append((x + l / SS, y + t / SS, x + r / SS, y + b / SS, s))

    @staticmethod
    def _c(c):
        return hexrgba(c) if isinstance(c, str) else c

    def rect(self, x, y, w, h, fill=None, outline=None, width=1, radius=0):
        box = [x * SS, y * SS, (x + w) * SS - 1, (y + h) * SS - 1]
        f, o = (self._c(fill) if fill else None), (self._c(outline) if outline else None)
        if radius:
            self.d.rounded_rectangle(box, radius * SS, fill=f, outline=o, width=round(width * SS))
        else:
            self.d.rectangle(box, fill=f, outline=o, width=round(width * SS))

    def punch(self, slots, radius=0):
        """Make slot areas fully transparent (the photo shows through)."""
        for s in slots:
            self.rect(s["x"] * self.w, s["y"] * self.h, s["width"] * self.w, s["height"] * self.h,
                      fill=(0, 0, 0, 0), radius=radius)

    def punch_rotated(self, slots):
        """Clear rotated slot windows (e.g. pattern drawn before the cards)."""
        for s in slots:
            cx, cy = (s["x"] + s["width"] / 2) * self.w, (s["y"] + s["height"] / 2) * self.h
            hw, hh, a = s["width"] * self.w / 2, s["height"] * self.h / 2, math.radians(s.get("rotation", 0))
            pts = [(cx + dx * math.cos(a) - dy * math.sin(a), cy + dx * math.sin(a) + dy * math.cos(a))
                   for dx, dy in ((-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh))]
            self.poly(pts, (0, 0, 0, 0))

    def ellipse(self, cx, cy, r, fill=None, outline=None, width=1):
        self.d.ellipse([(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS],
                       fill=self._c(fill) if fill else None, outline=self._c(outline) if outline else None,
                       width=round(width * SS))

    def line(self, pts, fill, width=1):
        self.d.line([(x * SS, y * SS) for x, y in pts], fill=self._c(fill), width=max(1, round(width * SS)), joint="curve")

    def oval(self, cx, cy, rx, ry, fill):
        self.d.ellipse([(cx - rx) * SS, (cy - ry) * SS, (cx + rx) * SS, (cy + ry) * SS], fill=self._c(fill))

    def poly(self, pts, fill):
        self.d.polygon([(x * SS, y * SS) for x, y in pts], fill=self._c(fill))

    def text(self, x, y, s, f, size, fill, anchor="ls", track=0, stroke=0, stroke_fill=None, audit=True):
        """audit=False marks a caption that belongs to a photo on purpose (frame numbers, window titles)."""
        fo, fill = font(f, size), self._c(fill)
        if audit:
            self.note_text(x, y, s, fo, anchor, stroke, track)
        if not track:
            self.d.text((x * SS, y * SS), s, font=fo, fill=fill, anchor=anchor, stroke_width=round(stroke * SS),
                        stroke_fill=self._c(stroke_fill) if stroke_fill else None)
            return
        widths = [fo.getlength(c) for c in s]
        total = sum(widths) + track * SS * (len(s) - 1)
        cx = x * SS - {"l": 0, "m": total / 2, "r": total}[anchor[0]]
        for c, w in zip(s, widths):
            self.d.text((cx, y * SS), c, font=fo, fill=fill, anchor="l" + anchor[1])
            cx += w + track * SS

    def text_width(self, s, f, size, track=0):
        return font(f, size).getlength(s) / SS + track * (len(s) - 1)

    def paste(self, layer, cx, cy, angle=0):
        """Composite another Canvas centred at (cx, cy), rotated clockwise by `angle` degrees."""
        im = layer.im.rotate(-angle, resample=Image.BICUBIC, expand=True) if angle else layer.im
        self.im.alpha_composite(im, (round(cx * SS - im.width / 2), round(cy * SS - im.height / 2)))

    def final(self):
        return self.im.resize((self.w, self.h), Image.LANCZOS)


# ---------- shapes ----------

def star(c, cx, cy, r, fill, points=5, inner=0.45, angle=-90):
    pts = []
    for i in range(points * 2):
        rr = r if i % 2 == 0 else r * inner
        a = math.radians(angle + i * 180 / points)
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    c.poly(pts, fill)


def sparkle(c, cx, cy, r, fill):
    """Four-point twinkle with pinched, concave sides."""
    pts = []
    for i in range(96):
        a = i / 96 * 2 * math.pi
        rr = r * (0.22 + 0.78 * abs(math.cos(2 * a)) ** 6)
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    c.poly(pts, fill)


def heart(c, cx, cy, r, fill):
    pts = []
    for i in range(80):
        t = i / 80 * 2 * math.pi
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        pts.append((cx + x * r / 16, cy - y * r / 16))
    c.poly(pts, fill)


def snowflake(c, cx, cy, r, fill, width=3):
    for k in range(6):
        a = math.radians(k * 60 - 90)
        ex, ey = cx + r * math.cos(a), cy + r * math.sin(a)
        c.line([(cx, cy), (ex, ey)], fill, width)
        for t in (0.55, 0.8):
            bx, by = cx + r * t * math.cos(a), cy + r * t * math.sin(a)
            for s in (-1, 1):
                b = a + s * math.radians(40)
                L = r * (0.32 if t < 0.7 else 0.2)
                c.line([(bx, by), (bx + L * math.cos(b), by + L * math.sin(b))], fill, width)


def triangle(c, x, y, size, fill, direction="right"):
    if direction == "right":
        c.poly([(x, y - size / 2), (x + size * 0.8, y), (x, y + size / 2)], fill)
    else:
        c.poly([(x - size / 2, y), (x + size / 2, y), (x, y + size * 0.8)], fill)


# ---------- layout helpers ----------

def slot(cw, ch, x, y, w, h, rotation=0, photo=None):
    s = {"x": round(x / cw, 5), "y": round(y / ch, 5), "width": round(w / cw, 5), "height": round(h / ch, 5)}
    s["rotation"] = rotation
    if photo is not None:
        s["photoIndex"] = photo
    return s


def column(cw, ch, x, top, w, h, gap, n=4, photo_offset=None):
    return [slot(cw, ch, x, top + i * (h + gap), w, h, photo=None if photo_offset is None else i)
            for i in range(n)]


def px(c, s):
    return s["x"] * c.w, s["y"] * c.h, s["width"] * c.w, s["height"] * c.h


def ink_box(s, f, size, track=0):
    """Ink box of a line drawn with anchor 'ls' at the origin: (left, top, right, bottom) in canvas px."""
    l, t, r, b = font(f, size).getbbox(s, anchor="ls")
    return l / SS, t / SS, r / SS + track * (len(s) - 1), b / SS


def line_at(c, cx, top, s, f, size, fill, track=0, **kw):
    """Draws a line with its ink centred on x = cx and its ink top at `top`; returns the ink bottom."""
    l, t, r, b = ink_box(s, f, size, track)
    c.text(cx - (l + r) / 2, top - t, s, f, size, fill, "ls", track=track, **kw)
    return top + b - t


def stack(c, cx, cy, groups, line_gap, group_gap):
    """Lines (s, font, size, fill[, track]) in groups, ink-centred on one axis, the whole block centred on cy."""
    heights = [[ink_box(*ln[:3], *ln[4:5])[3] - ink_box(*ln[:3], *ln[4:5])[1] for ln in g] for g in groups]
    total = sum(map(sum, heights)) + line_gap * sum(len(g) - 1 for g in groups) + group_gap * (len(groups) - 1)
    y = cy - total / 2
    for gi, g in enumerate(groups):
        for li, ln in enumerate(g):
            y = line_at(c, cx, y, *ln[:4], track=ln[4] if len(ln) > 4 else 0) + (line_gap if li < len(g) - 1 else 0)
        y += group_gap
    return cy - total / 2, cy + total / 2


def fit(s, f, size, max_w, track=0):
    """Largest size ≤ `size` whose ink fits in max_w."""
    while size > 8 and ink_box(s, f, size, track)[2] - ink_box(s, f, size, track)[0] > max_w:
        size -= 1
    return size


def footer(c, cx, top, bottom, s, f, size, fill, track=0):
    """One line, ink-centred horizontally on cx and vertically between top and bottom."""
    l, t, r, b = ink_box(s, f, size, track)
    line_at(c, cx, (top + bottom) / 2 - (b - t) / 2, s, f, size, fill, track)


# ---------- composition (mirrors Compositor.swift: background → aspect-filled photos → overlay) ----------

def compose(spec, overlay, photos):
    W, H = spec["canvas"]["width"], spec["canvas"]["height"]
    out = Image.new("RGBA", (W, H), hexrgba(spec["background"]))
    for i, s in enumerate(spec["slots"]):
        idx = s.get("photoIndex", i)
        w, h = round(s["width"] * W), round(s["height"] * H)
        ph = ImageOps.fit(photos[idx % len(photos)], (w, h), Image.LANCZOS).convert("RGBA")
        rot = s.get("rotation", 0)
        if rot:
            ph = ph.rotate(-rot, resample=Image.BICUBIC, expand=True)
        cx, cy = (s["x"] + s["width"] / 2) * W, (s["y"] + s["height"] / 2) * H
        out.alpha_composite(ph, (round(cx - ph.width / 2), round(cy - ph.height / 2)))
    out.alpha_composite(overlay)
    return out.convert("RGB")


TEXT_TO_PHOTO, TEXT_TO_EDGE = 24, 16  # minimum clear space around text, canvas px


def audit(spec, c, mat=0):
    """Flags text that crowds a photo window or the canvas edge (text drawn on pasted sub-layers is not tracked)."""
    W, H = c.w, c.h
    for x0, y0, x1, y1, t in c.texts:
        edge = min(x0, y0, W - x1, H - y1)
        if edge < TEXT_TO_EDGE:
            print(f"  AUDIT {spec['id']}: '{t}' is {edge:.0f}px from the canvas edge")
        for s in spec["slots"]:
            sx, sy, sw, sh = s["x"] * W, s["y"] * H, s["width"] * W, s["height"] * H
            gap = max(sx - x1, x0 - (sx + sw), sy - y1, y0 - (sy + sh))
            if gap - mat < TEXT_TO_PHOTO:
                print(f"  AUDIT {spec['id']}: '{t}' is {gap:.0f}px from a photo")


def save_pack(spec, overlay_canvas, sample_ids):
    pack = OUT / spec["id"]
    pack.mkdir(parents=True, exist_ok=True)
    spec = {"version": 1, "enabled": True, **spec, "overlay": "overlay.png", "preview": "preview.png"}
    # Overlays are authored like a designer would export them: background colour everywhere except fully
    # transparent photo holes, so slots can be detected from the PNG alone (docs/FRAMES.md).
    base = Canvas(overlay_canvas.w, overlay_canvas.h, hexrgba(spec["background"]))
    base.punch_rotated(spec["slots"])
    base.im.alpha_composite(overlay_canvas.im)
    overlay = base.final()
    assert overlay.size == (spec["canvas"]["width"], spec["canvas"]["height"])
    for s in spec["slots"]:
        assert 0 <= s["x"] and 0 <= s["y"] and s["x"] + s["width"] <= 1.0001 and s["y"] + s["height"] <= 1.0001, (spec["id"], s)
    audit(spec, overlay_canvas, spec.pop("mat", 0))
    overlay.save(pack / "overlay.png", optimize=True)
    photos = [Image.open(SAMPLES / f"sample-{n:02d}.jpg").convert("RGB") for n in sample_ids]
    full = compose(spec, overlay, photos)
    preview = full.copy()
    preview.thumbnail((900, 600), Image.LANCZOS)  # ≤ 600 tall, ≤ 900 wide
    preview.save(pack / "preview.png", optimize=True)
    DOCS.mkdir(parents=True, exist_ok=True)
    review = full.copy()
    review.thumbnail((1800, 1800), Image.LANCZOS)
    review.save(DOCS / f"{spec['id']}.jpg", quality=88)
    ordered = {k: spec[k] for k in ["id", "name", "collection", "version", "enabled", "canvas", "background",
                                    "overlay", "preview", "layout", "slots"]}
    (pack / "frame.json").write_text(json.dumps(ordered, indent=2, ensure_ascii=False) + "\n")
    print(f"{spec['id']:<18} {len(spec['slots'])} slots  {spec['canvas']['width']}x{spec['canvas']['height']}")


# ---------- packs ----------

STRIP = (1200, 3600)
FOURCUT = dict(x=72, w=1056, h=792)  # 4:3 cells on a 2x6" strip


def minimal_ivory():
    W, H = STRIP
    ink = "#161412"
    slots = column(W, H, FOURCUT["x"], 72, FOURCUT["w"], FOURCUT["h"], 32)
    c = Canvas(W, H)
    c.rect(72, 3372, 1056, 2, fill=ink)
    c.text(68, 3528, "Sajin", SERIF, 148, ink, "ls")
    c.text(1128, 3440, "오늘의 우리", KR_SERIF_B, 36, ink, "rs")
    c.text(1128, 3484, "SEOUL — 2026", MONO_M, 22, "#6E6A63", "rs", track=3)
    c.text(1128, 3524, "NO. 04 / 04", MONO_M, 22, "#6E6A63", "rs", track=3)
    save_pack(dict(id="minimal-ivory", name="Minimal Ivory", collection="Essentials", canvas=dict(width=W, height=H),
                   background="#F3EEE4", layout="strip-vertical", slots=slots), c, [3, 1, 4, 2])


def twin_cut():
    W, H = 1200, 1800
    ink = "#141414"
    slots = []
    for col in range(2):
        slots += [slot(W, H, col * 600 + 42, 42 + i * 411, 516, 387, photo=i) for i in range(4)]
    c = Canvas(W, H)
    for y in range(0, H, 28):  # cut guide between the two strips
        c.rect(599, y, 2, 14, fill="#D6D3CD")
    for col in range(2):
        cx = col * 600 + 300
        c.text(cx, 1738, "sajin", SERIF_I, 70, ink, "ms")
        c.text(cx, 1776, "TWIN CUT · 2×6", MONO_M, 15, "#7A7670", "ms", track=3)
    save_pack(dict(id="twin-cut", name="Twin Cut", collection="Essentials", canvas=dict(width=W, height=H),
                   background="#FFFFFF", layout="double-strip", slots=slots), c, [2, 3, 1, 4])


def vintage_film():
    W, H = STRIP
    base, light, amber, cream = "#16120E", "#E7DBC3", "#D98A2B", "#EADFC9"
    x, w, h, top, gap = 170, 860, 645, 160, 72
    slots = column(W, H, x, top, w, h, gap)
    c = Canvas(W, H, hexrgba(base))
    c.punch(slots, radius=14)
    for y in range(40, H - 30, 150):  # sprockets
        for sx in (48, 1088):
            c.rect(sx, y, 64, 92, fill=light, radius=13)
    for i, s in enumerate(slots):
        _, sy, _, sh = px(c, s)
        mid = sy + sh / 2
        for side, label in ((134, f"{i * 2 + 1}"), (1066, f"{i * 2 + 1}A")):
            lay = Canvas(160, 40)
            lay.text(80, 30, label, MONO_SB, 26, amber, "ms")
            c.paste(lay, side + 6, mid - 210, 90)
            tri = Canvas(40, 40)
            triangle(tri, 12, 20, 22, amber)
            c.paste(tri, side + 6, mid - 140, 90)
        edge = Canvas(360, 40)
        edge.text(180, 30, "SAJIN 400" if i % 2 == 0 else "SAFETY FILM", MONO_M, 22, amber, "ms", track=6)
        c.paste(edge, 134 + 6, mid + 120, 90)
        c.paste(edge, 1066 + 6, mid + 120, 90)
    # leader label
    c.rect(170, 3050, 860, 2, fill=amber)
    c.text(170, 3160, "FILM CLUB", COND, 120, cream, "ls", track=6)
    c.text(1030, 3160, "400", COND, 120, amber, "rs")
    c.text(170, 3224, "COLOUR NEGATIVE  ·  24 EXP  ·  SEOUL", MONO_M, 22, "#A59A86", "ls", track=4)
    c.text(170, 3420, "사진", KR_SERIF_B, 64, cream, "ls")
    c.text(1030, 3420, "DEVELOPED BY SAJIN", MONO_M, 20, "#A59A86", "rs", track=4)
    save_pack(dict(id="vintage-film", name="Vintage Film", collection="Film Club", canvas=dict(width=W, height=H),
                   background=base, layout="strip-vertical", slots=slots), c, [4, 8, 2, 12])


def contact_sheet():
    W, H = 1800, 1200
    paper, ink, red = "#EFE8DA", "#1B1915", "#B5372A"
    w, h, gap = 640, 480, 40
    slots = [slot(W, H, 96 + col * (w + gap), 84 + row * (h + gap), w, h) for row in range(2) for col in range(2)]
    c = Canvas(W, H)
    c.rect(56, 44, 1400, 1112, fill="#1A1714")
    c.punch(slots)
    for i, s in enumerate(slots):
        x, y, sw, sh = px(c, s)
        l, t, r, b = ink_box(f"{i + 1:02d}", MONO_SB, 18, 2)
        base = y + sh + 20 - (t + b) / 2  # ink centred in the 40 px gutter / bottom margin
        c.text(x, base, f"{i + 1:02d}", MONO_SB, 18, "#C9BFAE", "ls", track=2, audit=False)
        triangle(c, x + 44, base + (t + b) / 2, 14, "#C9BFAE")
    # grease-pencil pick on frame 2
    x, y, sw, sh = px(c, slots[1])
    for k in range(3):
        c.rect(x - 10 - k, y - 10 - k, sw + 20 + 2 * k, sh + 20 + 2 * k, outline=red + "B0", width=2)
    c.text(1494, 150, "CONTACT", COND, 92, ink, "ls", track=3)
    c.text(1494, 232, "SHEET", COND, 92, ink, "ls", track=3)
    c.text(1496, 282, "SAJIN FILM CLUB", MONO_M, 18, "#6F675B", "ls", track=3)
    c.rect(1496, 316, 250, 2, fill=ink)
    for j, (k, v) in enumerate([("ROLL", "No. 26"), ("STOCK", "400"), ("PLACE", "SEOUL"), ("FRAMES", "01–04")]):
        c.text(1496, 380 + j * 64, k, MONO_M, 16, "#6F675B", "ls", track=3)
        c.text(1746, 380 + j * 64, v, MONO_SB, 20, ink, "rs")
    c.text(1494, 1080, "필름", KR_SERIF_B, 96, red, "ls")
    save_pack(dict(id="contact-sheet", name="Contact Sheet", collection="Film Club", canvas=dict(width=W, height=H),
                   background=paper, layout="grid-2x2", slots=slots), c, [7, 5, 10, 6])


def pastel_grid():
    W, H = 1800, 1200
    pink, cherry, mint, sky, butter = "#F6D7DC", "#C23F5E", "#BFE3D0", "#C8DCF4", "#FBE7A7"
    w, h, gap = 680, 510, 36
    slots = [slot(W, H, 60 + col * (w + gap), 60 + row * (h + gap), w, h) for row in range(2) for col in range(2)]
    c = Canvas(W, H, hexrgba(pink))
    c.punch(slots, radius=34)
    px0 = 1476
    c.ellipse(1640, 250, 120, fill=mint)
    c.ellipse(1560, 950, 90, fill=sky)
    c.ellipse(1720, 1110, 56, fill=butter)
    c.text(1638, 220, "같이", POP, 112, cherry, "ms")
    c.text(1638, 340, "찍자!", POP, 112, cherry, "ms")
    lay = Canvas(900, 60)
    lay.text(450, 44, "TAKE ONE MORE · PASTEL CLUB", MONO_SB, 26, cherry, "ms", track=6)
    c.paste(lay, 1720, 690, 90)
    for sx, sy, r, col in [(1520, 470, 30, cherry), (1590, 560, 16, "#FFFFFF"), (1520, 700, 20, butter),
                           (1640, 1010, 26, "#FFFFFF"), (1460, 40, 18, sky)]:
        sparkle(c, sx, sy, r, col)
    heart(c, 1600, 820, 34, cherry)
    heart(c, 1770, 900, 18, "#FFFFFF")
    c.text(px0 + 4, 1172, "sajin", SERIF_I, 40, cherry, "ls")
    save_pack(dict(id="pastel-grid", name="Pastel Grid", collection="Pop Club", canvas=dict(width=W, height=H),
                   background=pink, layout="grid-2x2", slots=slots), c, [5, 11, 1, 6])


def y2k_polaroid():
    W, H = 1200, 1800
    bg, card, ink, hot, lilac = "#CFE0F5", "#FFFDF8", "#1F2A44", "#FF5FA2", "#B9A6F2"
    pw, ph, border, chin = 440, 330, 30, 120
    cw_, ch_ = pw + 2 * border, ph + border + chin
    cards = [(300, 400, -6, "best friends"), (900, 470, 5, "오늘 최고"), (300, 980, 4, "smile!!"), (900, 1050, -5, "ㅋㅋㅋ")]
    c = Canvas(W, H)
    for gx in range(0, W + 1, 60):  # notebook grid
        c.rect(gx, 0, 2, H, fill="#FFFFFF59")
    for gy in range(0, H + 1, 60):
        c.rect(0, gy, W, 2, fill="#FFFFFF59")
    slots = []
    for cx, cy, rot, _ in cards:
        # window centre relative to card centre, then rotated clockwise with the card
        ox, oy = 0, -ch_ / 2 + border + ph / 2
        a = math.radians(rot)
        wx, wy = cx + ox * math.cos(a) - oy * math.sin(a), cy + ox * math.sin(a) + oy * math.cos(a)
        slots.append(slot(W, H, wx - pw / 2, wy - ph / 2, pw, ph, rotation=rot))
    c.punch_rotated(slots)
    for cx, cy, rot, note in cards:
        shadow = Canvas(cw_ + 60, ch_ + 60)
        shadow.rect(30, 34, cw_, ch_, fill="#1F2A4430")
        shadow.im = shadow.im.filter(ImageFilter.GaussianBlur(10 * SS))
        c.paste(shadow, cx, cy, rot)
        cardc = Canvas(cw_, ch_)
        cardc.rect(0, 0, cw_, ch_, fill=card)
        cardc.rect(border, border, pw, ph, fill=(0, 0, 0, 0))
        cardc.text(cw_ / 2, ch_ - 46, note, HAND, 52, ink, "ms")
        c.paste(cardc, cx, cy, rot)
    # stickers
    star(c, 548, 160, 54, "#FFD23F")
    star(c, 548, 160, 54 * 0.5, "#FFF3B0")
    sparkle(c, 1100, 230, 44, hot)
    heart(c, 140, 700, 44, hot)
    sparkle(c, 640, 760, 30, "#FFFFFF")
    star(c, 1110, 1280, 40, lilac, points=4, inner=0.4)
    heart(c, 600, 1350, 26, "#FFFFFF")
    # wordmark band
    for dx, dy, col in [(8, 8, ink), (0, 0, hot)]:
        c.text(W / 2 + dx, 1560 + dy, "BEST DAY", POP, 150, col, "ms")
        c.text(W / 2 + dx, 1716 + dy, "EVER", POP, 150, col, "ms")
    sparkle(c, 214, 1460, 36, "#FFD23F")
    sparkle(c, 1000, 1690, 28, lilac)
    c.text(W / 2, 1772, "SAJIN POP CLUB  ·  2026", MONO_SB, 22, ink, "ms", track=6)
    half = c.text_width("SAJIN POP CLUB  ·  2026", MONO_SB, 22, track=6) / 2
    sparkle(c, W / 2 - half - 30, 1764, 14, hot)
    sparkle(c, W / 2 + half + 30, 1764, 14, hot)
    save_pack(dict(id="y2k-polaroid", name="Y2K Polaroid", collection="Pop Club", canvas=dict(width=W, height=H),
                   background=bg, layout="arbitrary", slots=slots), c, [7, 6, 11, 9])


def birthday():
    W, H = 3600, 1200
    cream, red, ink, gold, blue, pink = "#FFF3E4", "#E2462F", "#24201C", "#F2B33D", "#3E7CB1", "#F29CB0"
    w, h, gap, x0, top = 840, 630, 36, 66, 96
    slots = [slot(W, H, x0 + i * (w + gap), top, w, h) for i in range(4)]
    c = Canvas(W, H)
    rnd = random.Random(7)
    for _ in range(140):  # confetti, only outside photos
        x, y = rnd.uniform(20, W - 20), rnd.choice([rnd.uniform(8, 80), rnd.uniform(760, 1185)])
        if y > 700 and (x < 2380 or (2420 < x < 2820 and y > 880) or (2800 < x < 3560 and 790 < y < 980)):
            continue  # keep type and candles clean
        col = rnd.choice([red, gold, blue, pink])
        if rnd.random() < 0.5:
            c.ellipse(x, y, rnd.uniform(5, 10), fill=col)
        else:
            lay = Canvas(36, 12)
            lay.rect(0, 0, 36, 12, fill=col, radius=4)
            c.paste(lay, x, y, rnd.uniform(0, 180))
    c.text(66, 1010, "HAPPY BIRTHDAY", POP, 210, red, "ls")
    c.text(68, 1086, "MAKE A WISH  ·  SAJIN OCCASIONS  ·  2026", MONO_SB, 28, ink, "ls", track=6)
    c.text(3534, 940, "생일 축하해!", KR_BLACK, 130, ink, "rs")
    for i, col in enumerate([blue, pink, gold]):  # candles
        cx = 2560 + i * 70
        c.rect(cx - 12, 980, 24, 110, fill=col, radius=6)
        c.poly([(cx, 925), (cx + 16, 955), (cx, 975), (cx - 16, 955)], red)
    c.rect(2480, 1090, 290, 8, fill=ink, radius=4)
    save_pack(dict(id="birthday", name="Birthday Party", collection="Occasions", canvas=dict(width=W, height=H),
                   background=cream, layout="strip-horizontal", slots=slots), c, [11, 3, 1, 12])


def winter():
    W, H = STRIP
    pine, cream, red = "#1E3A2F", "#F2EADB", "#C8553D"
    slots = column(W, H, FOURCUT["x"], 300, FOURCUT["w"], FOURCUT["h"], 28)
    c = Canvas(W, H)
    for s in slots:
        x, y, w, h = px(c, s)
        c.rect(x - 12, y - 12, w + 24, h + 24, outline=cream + "A0", width=3)
    c.text(W / 2, 178, "Winter", SERIF_I, 190, cream, "ms")
    c.text(W / 2, 246, "HAPPY HOLIDAYS  ·  메리 크리스마스", KR_SERIF_B, 26, cream + "C8", "ms", track=5)
    for x, y, r in [(150, 110, 34), (1050, 130, 40), (250, 230, 18), (960, 240, 20), (80, 220, 14), (1130, 50, 16)]:
        snowflake(c, x, y, r, cream, 3 if r > 20 else 2)
    rnd = random.Random(3)
    for _ in range(40):
        c.ellipse(rnd.uniform(20, W - 20), rnd.uniform(14, 280), rnd.uniform(2, 4), fill=cream + "90")
    c.ellipse(W / 2, 3578, 6, fill=red)
    save_pack(dict(id="winter-holiday", mat=12, name="Winter Holiday", collection="Festive", version=2, canvas=dict(width=W, height=H),
                   background=pine, layout="strip-vertical", slots=slots), c, [8, 10, 5, 3])


def postcard():
    W, H = 1800, 1200
    paper, ink, terra = "#F4EFE6", "#1A1816", "#B4532A"
    slots = [slot(W, H, 60, 60, 1440, 1080)]
    c = Canvas(W, H)
    # stamp with perforated edge
    sx, sy, sw, sh = 1548, 60, 196, 240
    c.rect(sx, sy, sw, sh, fill="#FFFDF8")
    for t in range(0, sw + 1, 20):
        c.ellipse(sx + t, sy, 6, fill=paper)
        c.ellipse(sx + t, sy + sh, 6, fill=paper)
    for t in range(0, sh + 1, 20):
        c.ellipse(sx, sy + t, 6, fill=paper)
        c.ellipse(sx + sw, sy + t, 6, fill=paper)
    c.rect(sx + 16, sy + 16, sw - 32, sh - 32, fill=terra)
    c.text(sx + sw / 2, sy + 132, "서울", KR_SERIF_B, 64, "#F5EEE3", "ms")
    c.text(sx + sw / 2, sy + 184, "SEOUL  500", MONO_SB, 16, "#F5EEE3", "ms", track=3)
    for r in (58, 50):  # postmark
        c.ellipse(1556, 330, r, outline=ink + "99", width=2)
    for k in range(4):
        c.line([(1610, 300 + k * 18), (1760, 300 + k * 18)], ink + "88", 2)
    c.text(1556, 337, "SAJIN", MONO_SB, 16, ink + "AA", "ms", track=2)
    title, size = "Greetings from Seoul", 104
    while c.text_width(title, SERIF_I, size) > 660:
        size -= 2
    lay = Canvas(700, 140)
    lay.text(350, 100, title, SERIF_I, size, ink, "ms")
    c.paste(lay, 1600, 750, 90)
    for i in range(3):
        c.rect(1712, 460 + i * 200, 2, 150, fill=ink + "40")
    footer(c, 1650, 1080, 1140, "POST CARD · 엽서", KR_SERIF_B, 20, ink, track=3)
    save_pack(dict(id="postcard-seoul", name="Seoul Postcard", collection="Essentials", canvas=dict(width=W, height=H),
                   background=paper, layout="postcard", slots=slots), c, [3])


# ---------- Festive: Christmas + New Year (original artwork; see docs/design/frames/CHRISTMAS_RESEARCH.md) ----------

def clear_of(slots, c, x, y, pad):
    """True when (x, y) is at least `pad` px outside every slot, so scattered decoration never covers a photo."""
    return all(not (sx - pad < x < sx + sw + pad and sy - pad < y < sy + sh + pad) for sx, sy, sw, sh in (px(c, s) for s in slots))


def scatter(c, slots, rnd, n, pad, draw, keep_out=(), text_pad=28):
    """Random decoration that never lands on a photo (pad) or on text already drawn (text_pad)."""
    keep_out = list(keep_out) + [(x0 - text_pad, y0 - text_pad, x1 + text_pad, y1 + text_pad) for x0, y0, x1, y1, _ in c.texts]
    for _ in range(n):
        x, y = rnd.uniform(10, c.w - 10), rnd.uniform(10, c.h - 10)
        if clear_of(slots, c, x, y, pad) and not any(x0 < x < x1 and y0 < y < y1 for x0, y0, x1, y1 in keep_out):
            draw(x, y)


def leaf(c, cx, cy, length, width, angle, fill, spikes=4):
    """Holly leaf: pointed oval with scalloped spikes, rotated clockwise by `angle` degrees."""
    a, pts, n = math.radians(angle), [], spikes * 2
    for side in (1, -1):
        for i in range(n + 1):
            t = i / n if side == 1 else 1 - i / n
            hw = width / 2 * math.sin(math.pi * t) * (1.0 if i % 2 else 0.72)
            dx, dy = (t - 0.5) * length, side * hw
            pts.append((cx + dx * math.cos(a) - dy * math.sin(a), cy + dx * math.sin(a) + dy * math.cos(a)))
    c.poly(pts, fill)


def holly(c, cx, cy, s, green, red):
    leaf(c, cx - 0.55 * s, cy, 1.2 * s, 0.5 * s, -18, green)
    leaf(c, cx + 0.55 * s, cy, 1.2 * s, 0.5 * s, 18, green)
    for dx, dy in ((-0.14, -0.08), (0.14, -0.08), (0, 0.13)):
        c.ellipse(cx + dx * s, cy + dy * s, 0.13 * s, fill=red)


def bow(c, cx, cy, s, fill, knot):
    """Ribbon bow: two teardrop loops, two notched tails, round knot."""
    for side in (-1, 1):
        c.poly([(cx, cy)] + [(cx + side * s * (0.95 * math.sin(t) ** 0.8), cy + s * 0.42 * math.sin(2 * t) * -1)
                             for t in [i / 30 * math.pi for i in range(31)]], fill)
        c.poly([(cx + side * 0.06 * s, cy + 0.05 * s), (cx + side * 0.48 * s, cy + 0.95 * s),
                (cx + side * 0.34 * s, cy + 0.84 * s), (cx + side * 0.25 * s, cy + 0.98 * s),
                (cx - side * 0.04 * s, cy + 0.12 * s)], fill)
    c.ellipse(cx, cy, 0.15 * s, fill=knot)


def firework(c, cx, cy, r, fill, rays=18, rnd=None):
    for k in range(rays):
        a = math.radians(k * 360 / rays + (rnd.uniform(-4, 4) if rnd else 0))
        r0, r1 = r * 0.28, r * (0.82 + (0.18 if k % 2 else 0))
        c.line([(cx + r0 * math.cos(a), cy + r0 * math.sin(a)), (cx + r1 * math.cos(a), cy + r1 * math.sin(a))], fill, max(2, r / 45))
        c.ellipse(cx + (r1 + r * 0.09) * math.cos(a), cy + (r1 + r * 0.09) * math.sin(a), max(2.5, r / 32), fill=fill)


def goat(c, cx, cy, s, ink, wool, horn, cheek):
    """Front-facing goat head drawn from circles and curves: horns, floppy ears, beard."""
    for side in (-1, 1):  # horns sweep up and outward
        pts = [(cx + side * s * (0.18 + 0.42 * t ** 1.4), cy - s * (0.42 + 0.5 * math.sin(t * 2.4))) for t in [i / 20 for i in range(21)]]
        c.line(pts, ink, s * 0.2)
        c.line(pts, horn, s * 0.14)
        lay = Canvas(s * 0.7, s * 0.3)
        lay.ellipse(s * 0.35, s * 0.15, s * 0.14, fill=wool)
        lay.rect(s * 0.06, s * 0.05, s * 0.58, s * 0.2, fill=wool, radius=s * 0.1)
        lay.rect(s * 0.06, s * 0.05, s * 0.58, s * 0.2, outline=ink, width=max(2, s * 0.02), radius=s * 0.1)
        c.paste(lay, cx + side * s * 0.62, cy - s * 0.12, side * 25)
    c.ellipse(cx, cy, s * 0.5, fill=ink)
    c.ellipse(cx, cy, s * 0.47, fill=wool)
    for dx in (-0.22, 0, 0.22):  # woolly fringe
        c.ellipse(cx + dx * s, cy - s * 0.4, s * 0.16, fill=wool)
    c.poly([(cx - s * 0.12, cy + s * 0.42), (cx + s * 0.12, cy + s * 0.42), (cx, cy + s * 0.74)], ink)  # beard
    c.ellipse(cx, cy + s * 0.28, s * 0.22, fill=wool)
    for side in (-1, 1):
        c.ellipse(cx + side * s * 0.19, cy - s * 0.02, s * 0.055, fill=ink)
        c.ellipse(cx + side * s * 0.3, cy + s * 0.16, s * 0.08, fill=cheek)
    c.ellipse(cx - s * 0.06, cy + s * 0.26, s * 0.03, fill=ink)
    c.ellipse(cx + s * 0.06, cy + s * 0.26, s * 0.03, fill=ink)


def christmas_classic():
    W, H = STRIP
    cream, red, green, gold = "#F6EFE1", "#B5262E", "#1F5A3A", "#C9A24A"
    slots = column(W, H, FOURCUT["x"], 300, FOURCUT["w"], FOURCUT["h"], 24)
    c = Canvas(W, H)
    stripes = Canvas(W, H)
    for k in range(-H // 40, W // 40 + H // 40):  # candy-cane border
        x = k * 40
        stripes.poly([(x, 0), (x + 20, 0), (x + 20 + H, H), (x + H, H)], red)
    stripes.rect(26, 26, W - 52, H - 52, fill=(0, 0, 0, 0))
    c.im.alpha_composite(stripes.im)
    for s in slots:
        x, y, w, h = px(c, s)
        c.rect(x - 10, y - 10, w + 20, h + 20, outline=green, width=4)
    stack(c, W / 2, 172, [[("Merry Christmas", DSERIF_I, 118, red)], [("메리 크리스마스  ·  2026", KR_SERIF_B, 28, green, 6)]], 0, 22)
    holly(c, 120, 110, 70, green, red)
    holly(c, W - 120, 110, 70, green, red)
    star(c, W / 2, 80, 26, gold)
    save_pack(dict(id="christmas-classic", mat=10, name="Classic Christmas", collection="Festive", canvas=dict(width=W, height=H),
                   background=cream, layout="strip-vertical", slots=slots), c, [1, 8, 3, 10])


def christmas_cozy_plaid():
    W, H = 1800, 1200
    red, green, cream, ink = "#9E2229", "#1E3D2E", "#F5ECDC", "#2A1A16"
    w, h, gap = 680, 510, 36
    slots = [slot(W, H, 60 + col * (w + gap), 60 + row * (h + gap), w, h) for row in range(2) for col in range(2)]
    c = Canvas(W, H, hexrgba(red))
    for k in range(-1, 12):  # tartan: wide green bands, thin cream and dark lines, both directions
        for horiz in (True, False):
            o = k * 180 + 40
            band = (lambda a, b, col: c.rect(0, o + a, W, b, fill=col)) if horiz else (lambda a, b, col: c.rect(o + a, 0, b, H, fill=col))
            band(0, 70, green + "8C")
            band(100, 6, cream + "90")
            band(130, 3, ink + "80")
    for s in slots:
        x, y, w2, h2 = px(c, s)
        c.rect(x - 14, y - 14, w2 + 28, h2 + 28, fill=cream, radius=8)
    c.punch(slots)
    lx, ly, lw, lh = 1500, 140, 250, 920
    c.rect(lx, ly, lw, lh, fill=cream, radius=18)
    for row in (ly + 40, ly + lh - 40):  # knit stitches
        for i in range(8):
            x = lx + 30 + i * 27
            c.line([(x, row - 10), (x + 12, row + 8), (x + 24, row - 10)], red, 5)
    lay = Canvas(820, 220)
    lay.text(410, 120, "Cozy Christmas", DSERIF_I, 88, red, "ms")
    lay.text(410, 178, "포근한 연말  ·  WARM WISHES", KR_SERIF_B, 24, green, "ms", track=5)
    c.paste(lay, lx + lw / 2 + 6, ly + lh / 2, 90)
    holly(c, lx + lw / 2, ly + 100, 56, green, red)
    holly(c, lx + lw / 2, ly + lh - 100, 56, green, red)
    save_pack(dict(id="christmas-cozy-plaid", mat=14, name="Cozy Plaid", collection="Festive", canvas=dict(width=W, height=H),
                   background=red, layout="grid-2x2", slots=slots), c, [6, 1, 11, 3])


def christmas_ribbon():
    W, H = 1200, 1800
    ivory, ink, red, grey = "#F3EEE4", "#161412", "#B3262E", "#6E6A63"
    w, h, gap = 525, 700, 30
    slots = [slot(W, H, 60 + col * (w + gap), 60 + row * (h + gap), w, h) for row in range(2) for col in range(2)]
    c = Canvas(W, H)
    c.rect(60, 1546, 1080, 2, fill=ink)
    bow(c, W / 2, 1547, 60, red, "#8E1C23")
    c.text(56, 1730, "Noël", SERIF, 150, ink, "ls")
    c.text(1140, 1650, "12 . 25", MONO_M, 30, red, "rs", track=4)
    c.text(1140, 1692, "메리 크리스마스", KR_SERIF_B, 30, ink, "rs")
    c.text(1140, 1730, "SEOUL — 2026", MONO_M, 22, grey, "rs", track=3)
    save_pack(dict(id="christmas-ribbon", name="Red Ribbon", collection="Festive", canvas=dict(width=W, height=H),
                   background=ivory, layout="grid-2x2", slots=slots), c, [3, 5, 2, 12])


def newyear_midnight():
    W, H = STRIP
    ink, gold, pale = "#0E0E13", "#D8B56A", "#F3E6C4"
    slots = column(W, H, 120, 570, 960, 720, 20)
    c = Canvas(W, H)
    rnd = random.Random(27)
    for x, y, r, col in [(220, 170, 140, gold + "B0"), (980, 130, 110, pale + "90"), (1040, 420, 80, gold + "80"),
                         (130, 430, 70, pale + "70"), (600, 90, 60, gold + "60")]:
        firework(c, x, y, r, col, rnd=rnd)
    stack(c, W / 2, 290, [[("2027", DSERIF, 380, gold)], [("HAPPY NEW YEAR  ·  새해 복 많이 받으세요", KR_SERIF_B, 26, pale, 5)]], 0, 40)
    for s in slots:
        x, y, w, h = px(c, s)
        c.rect(x - 12, y - 12, w + 24, h + 24, outline=gold + "A0", width=2)
    footer(c, W / 2, 3522, H, "00 : 00  ·  SAJIN COUNTDOWN", MONO_SB, 20, gold, track=6)
    scatter(c, slots, rnd, 90, 20, lambda x, y: c.ellipse(x, y, rnd.uniform(1.5, 3.5), fill=gold + rnd.choice(["60", "A0"])))
    save_pack(dict(id="newyear-midnight", mat=12, name="Midnight 2027", collection="Festive", canvas=dict(width=W, height=H),
                   background=ink, layout="strip-vertical", slots=slots), c, [4, 7, 1, 9])


def newyear_seollal():
    W, H = 1200, 1800
    paper, ink, red, yellow, green, blue, pink = "#F7F0E3", "#1E1B18", "#C8372D", "#EDB93C", "#2F7A53", "#2C5AA0", "#E58FA3"
    saekdong = [red, yellow, green, pink, blue, "#FFFFFF", "#7B4A9C"]
    w, h, gap = 525, 700, 30
    slots = [slot(W, H, 60 + col * (w + gap), 330 + row * (h + gap), w, h) for row in range(2) for col in range(2)]
    c = Canvas(W, H)
    for i in range(W // 40 + 1):  # rainbow-sleeve stripes top and bottom
        col = saekdong[i % len(saekdong)]
        c.rect(i * 40, 0, 40, 34, fill=col)
        c.rect(i * 40, H - 34, 40, 34, fill=col)
    c.rect(0, 34, W, 4, fill=ink)
    c.rect(0, H - 38, W, 4, fill=ink)
    c.rect(60, 70, 1080, 220, fill=red, radius=6)  # jeogori-style colour block with a contrasting collar strip
    c.poly([(60, 70), (280, 70), (60, 290)], blue)
    c.rect(60, 266, 1080, 24, fill=yellow)
    goat(c, 190, 178, 140, ink, "#FFFFFF", yellow, pink)
    c.text(340, 168, "새해 복 많이 받으세요", KR_SERIF_B, 62, "#FFFFFF", "ls")
    c.text(342, 228, "2027 정미년  ·  YEAR OF THE GOAT", KR_SERIF_B, 26, "#FCEBC8", "ls", track=4)
    save_pack(dict(id="newyear-seollal", name="Seollal 2027", collection="Festive", canvas=dict(width=W, height=H),
                   background=paper, layout="grid-2x2", slots=slots), c, [5, 2, 6, 1])


def newyear_confetti():
    W, H = 1800, 1200
    cream, red, blue, yellow, pink, mint, ink_ = "#FFF5E6", "#E2462F", "#2747C9", "#F4B930", "#F29CB0", "#6CC4A1", "#1C1A17"
    w, h, gap = 664, 498, 40
    margin = (H - 2 * h - gap) // 2  # 82: same outer margin top, bottom and right
    x0 = W - margin - 2 * w - gap
    slots = [slot(W, H, x0 + col * (w + gap), margin + row * (h + gap), w, h) for row in range(2) for col in range(2)]
    c = Canvas(W, H)
    rnd = random.Random(2027)
    cx, max_w = x0 / 2, x0 - 2 * 60  # text column [0, x0], at least 60 px clear on each side
    word = min(fit(t, BLACK, 64, max_w) for t in ("HAPPY", "NEW", "YEAR"))
    stack(c, cx, H / 2, [[("HAPPY", BLACK, word, ink_), ("NEW", BLACK, word, ink_), ("YEAR", BLACK, word, ink_)],
                         [("2027", POP, fit("2027", POP, 118, max_w), red)],
                         [("새해 복 많이!", HAND, fit("새해 복 많이!", HAND, 46, max_w), blue)],
                         [("SAJIN · 01.01", MONO_SB, 18, ink_, 4)]], 16, 36)

    def bit(x, y):
        col = rnd.choice([red, blue, yellow, pink, mint])
        kind = rnd.random()
        if kind < 0.4:
            c.ellipse(x, y, rnd.uniform(4, 9), fill=col)
        elif kind < 0.8:
            lay = Canvas(30, 12)
            lay.rect(0, 0, 30, 12, fill=col, radius=3)
            c.paste(lay, x, y, rnd.uniform(0, 180))
        else:
            c.line([(x - 18 + i * 6, y + (6 if i % 2 else -6)) for i in range(7)], col, 4)
    scatter(c, slots, rnd, 420, 30, bit, text_pad=40)
    save_pack(dict(id="newyear-confetti", name="Confetti 2027", collection="Festive", canvas=dict(width=W, height=H),
                   background=cream, layout="grid-2x2", slots=slots), c, [11, 6, 3, 12])


def ornament(c, cx, cy, r, fill, cap, shine, band=None):
    c.rect(cx - r * 0.28, cy - r - r * 0.22, r * 0.56, r * 0.3, fill=cap, radius=r * 0.06)
    c.ellipse(cx, cy - r - r * 0.3, r * 0.12, outline=cap, width=3)
    c.ellipse(cx, cy, r, fill=fill)
    if band:
        c.rect(cx - r * 0.97, cy - r * 0.14, r * 1.94, r * 0.28, fill=band)
        for k in range(-2, 3):
            c.ellipse(cx + k * r * 0.36, cy, r * 0.06, fill=fill)
    c.ellipse(cx - r * 0.35, cy - r * 0.38, r * 0.18, fill=shine)


def christmas_pastel_ornament():
    W, H = STRIP
    pink, mint, cherry, lilac, butter, white = "#F8DCE2", "#BFE6D4", "#D2496A", "#CDB8EE", "#FBE3A0", "#FFFFFF"
    slots = column(W, H, 120, 572, 960, 720, 20)
    c = Canvas(W, H)
    def sag(x):  # two drooping swags of garland across the top
        return 70 + 90 * math.sin(math.pi * ((x % 600) / 600))
    rnd = random.Random(48)
    for x in range(0, W, 3):  # tinsel: short fringe strands along the swag
        y = sag(x)
        for _ in range(2):
            a = rnd.uniform(-1, 1)
            c.line([(x, y - 14 + rnd.uniform(-4, 4)), (x + a * 6, y + 14 + rnd.uniform(-4, 4))], rnd.choice([mint, white, lilac + "C0", mint]), 2.5)
    for x, drop, r, col, band in [(140, 90, 46, cherry, white), (300, 95, 34, mint, None), (470, 60, 40, lilac, butter),
                                  (740, 120, 42, butter, cherry), (900, 105, 34, white, mint), (1070, 80, 44, mint, lilac)]:
        top = sag(x)
        c.line([(x, top), (x, top + drop)], cherry + "B0", 2)
        ornament(c, x, top + drop + r * 1.35, r, col, "#C9A96A", "#FFFFFFB0", band)
    scatter(c, slots, rnd, 70, 12, lambda x, y: (star if rnd.random() < 0.5 else sparkle)(c, x, y, rnd.uniform(5, 11), rnd.choice([white, butter, mint, cherry])),
            keep_out=[(0, 0, W, 560)])
    c.text(W / 2, 470, "메리 크리스마스", POP, 92, cherry, "ms")
    c.text(W / 2, 528, "MERRY LITTLE CHRISTMAS  ·  2026", MONO_SB, 22, "#8A6F78", "ms", track=6)
    footer(c, W / 2, 3536, H, "sajin", SERIF_I, 40, cherry)
    save_pack(dict(id="christmas-pastel-ornament", name="Pastel Ornament", collection="Festive", canvas=dict(width=W, height=H),
                   background=pink, layout="strip-vertical", slots=slots), c, [5, 11, 2, 9])


# Pixel-knit motifs drawn for Sajin (X = stitch). Small grids so they read as Fair-Isle knitting.
REINDEER = ["X.X.X.........", ".XXX..........", "..X...........", ".XXX..........", "XXXX..........",
            "..XXXXXXXXX...", "..XXXXXXXXXXX.", "..XXXXXXXXX...", "...X.X...X.X..", "...X.X...X.X.."]
KNIT_TREE = ["....X....", "...XXX...", "..XXXXX..", "...XXX...", "..XXXXX..", ".XXXXXXX.", "XXXXXXXXX", "....X...."]
KNIT_FLAKE = ["X..X..X", ".X.X.X.", "..XXX..", "XXX.XXX", "..XXX..", ".X.X.X.", "X..X..X"]


def stitch(c, x, y, s, fill):
    """One knitted V stitch in an s×s cell."""
    c.poly([(x, y), (x + s / 2, y + s * 0.35), (x + s / 2, y + s), (x, y + s * 0.65)], fill)
    c.poly([(x + s, y), (x + s / 2, y + s * 0.35), (x + s / 2, y + s), (x + s, y + s * 0.65)], fill)


def knit(c, x, y, s, grid, fill, mirror=False):
    for r, row in enumerate(grid):
        for k, ch in enumerate(row[::-1] if mirror else row):
            if ch == "X":
                stitch(c, x + k * s, y + r * s, s, fill)


def knit_zigzag(c, y, s, fill, bg=None, rows=3):
    if bg:
        c.rect(0, y - s, c.w, (rows + 2) * s, fill=bg)
    for k in range(int(c.w / s) + 1):
        for r in range(rows):
            if (k + r) % (rows * 2 - 2 or 1) == 0 or (k - r) % (rows * 2 - 2 or 1) == 0:
                stitch(c, k * s, y + r * s, s, fill)


def christmas_ugly_sweater():
    W, H = STRIP
    red, green, white, gold = "#B5202E", "#1E5B38", "#F7F2E8", "#E9B949"
    slots = column(W, H, 120, 560, 960, 720, 28)
    c = Canvas(W, H)
    knit_zigzag(c, 22, 14, white, bg=green)
    s = 13
    knit(c, 40, 110, s, REINDEER, white)
    knit(c, W - 40 - 14 * s, 110, s, REINDEER, white, mirror=True)
    for x in (300, 830):
        knit(c, x, 114, s, KNIT_TREE, green)
    knit(c, W / 2 - 3.5 * s, 120, s, KNIT_FLAKE, gold)
    c.text(W / 2 + 6, 356, "UGLY SWEATER", BLACK, 112, green, "ms")
    c.text(W / 2, 350, "UGLY SWEATER", BLACK, 112, white, "ms")
    c.text(W / 2 + 6, 476, "PARTY!", BLACK, 120, green, "ms")
    c.text(W / 2, 470, "PARTY!", BLACK, 120, gold, "ms")
    for side_x in (18, W - 102):  # knitted side panels: snowflakes and dots down both edges
        for i, y in enumerate(range(600, 3480, 150)):
            knit(c, side_x, y, 12, KNIT_FLAKE, white if i % 2 else gold)
            stitch(c, side_x + 36, y + 110, 12, green)
    knit_zigzag(c, 3542, 14, white, bg=green)
    save_pack(dict(id="christmas-ugly-sweater", name="Ugly Sweater Party", collection="Festive", canvas=dict(width=W, height=H),
                   background=red, layout="strip-vertical", slots=slots), c, [1, 12, 7, 3])


def c9_bulb(c, x, y, r, fill):
    """Old-school C9 bulb hanging from a socket at (x, y): tapered glass with a highlight."""
    c.rect(x - r * 0.42, y - r * 0.1, r * 0.84, r * 0.7, fill="#2E4A2E", radius=r * 0.15)
    pts = []
    for i in range(41):
        t = i / 40 * 2 * math.pi
        bx, by = math.sin(t), -math.cos(t)
        k = 0.62 + 0.38 * (by + 1) / 2  # wide at the base, pointed tip downward
        pts.append((x + bx * r * k * 0.9, y + r * 1.6 + by * r * 1.25 * -1))
    c.poly(pts, fill)
    c.ellipse(x - r * 0.25, y + r * 1.25, r * 0.18, fill="#FFF6E0")


def christmas_north_pole():
    W, H = 1800, 1200
    red, cream, green, ink = "#C3262F", "#FBF4E6", "#1F5A3A", "#2A1A16"
    w, h, gap = 640, 480, 36
    slots = [slot(W, H, 60 + col * (w + gap), 176 + row * (h + gap), w, h) for row in range(2) for col in range(2)]
    c = Canvas(W, H, hexrgba(cream))
    for k in range(-H // 70 - 1, W // 70 + 2):  # candy-cane stripes
        x = k * 70
        c.poly([(x, 0), (x + 32, 0), (x + 32 + H, H), (x + H, H)], red)
    for s in slots:
        x, y, w2, h2 = px(c, s)
        c.rect(x - 16, y - 16, w2 + 32, h2 + 32, fill=cream, radius=10)
    c.punch(slots)
    c.rect(1430, 196, 320, 956, fill=cream, radius=24)
    c.rect(1446, 212, 288, 924, outline=green, width=4, radius=16)
    wire = lambda x: 34 + 34 * math.sin(math.pi * ((x % 360) / 360))
    c.line([(x, wire(x)) for x in range(0, W + 1, 6)], "#1F3A22", 5)
    cols = ["#E53935", "#2E9E4F", "#2F6FD6", "#F39A1E", "#F6CE2B"]
    for i, x in enumerate(range(45, W, 90)):
        c9_bulb(c, x, wire(x) + 4, 20, cols[i % len(cols)])
    lay = Canvas(900, 300)
    lay.text(450, 130, "Season's", DSERIF_I, 120, red, "ms")
    lay.text(450, 250, "Greetings", DSERIF_I, 120, red, "ms")
    c.paste(lay, 1590, 600, 90)
    star(c, 1590, 262, 22, "#E9B949")
    c.text(1590, 1090, "NORTH POLE", MONO_SB, 20, green, "ms", track=5)
    c.text(1590, 1118, "EST. 1225 · 북극 우체국", KR_SERIF_B, 18, green, "ms", track=2)
    save_pack(dict(id="christmas-north-pole", mat=16, name="North Pole", collection="Festive", canvas=dict(width=W, height=H),
                   background=cream, layout="grid-2x2", slots=slots), c, [3, 9, 6, 2])


def stocking(c, x, y, fill, cuff, trim):
    c.poly([(x, y + 30), (x + 78, y + 30), (x + 78, y + 140), (x + 122, y + 154), (x + 134, y + 186), (x + 108, y + 212),
            (x + 34, y + 212), (x + 4, y + 190), (x, y + 160)], fill)
    for k in range(3):
        c.rect(x + 4, y + 66 + k * 30, 70, 6, fill=trim)
    c.rect(x - 8, y, 94, 40, fill=cuff, radius=12)
    c.line([(x + 40, y - 26), (x + 40, y + 4)], "#3B2A20", 3)


def christmas_fireplace():
    W, H = STRIP
    brick, mortar, wood, cream, green, gold = "#9C3B2A", "#C98E73", "#4A2E1E", "#F7EEDD", "#24502F", "#E9B949"
    slots = column(W, H, 120, 236, 960, 720, 28)
    c = Canvas(W, H, hexrgba(mortar))
    bh, bw = 50, 120
    for r in range(H // bh + 1):  # running-bond brick wall
        off = 0 if r % 2 else -bw / 2
        for k in range(-1, W // bw + 2):
            shade = ["#9C3B2A", "#A6442F", "#8F3526"][(r * 7 + k * 3) % 3]
            c.rect(off + k * bw + 3, r * bh + 3, bw - 6, bh - 6, fill=shade, radius=3)
    c.punch(slots)
    rnd = random.Random(1224)
    gar = lambda x: 40 + 50 * math.sin(math.pi * ((x % 400) / 400))
    for x in range(0, W, 4):  # pine garland with berries and warm bulbs
        y = gar(x)
        for _ in range(3):
            a = rnd.uniform(0, 2 * math.pi)
            L = rnd.uniform(14, 26)
            c.line([(x, y), (x + L * math.cos(a), y + L * math.sin(a))], rnd.choice([green, "#2F6B3D", "#1B3F25"]), 3)
    for x in range(20, W, 60):
        c.ellipse(x + rnd.uniform(-8, 8), gar(x) + rnd.uniform(-10, 10), 7, fill="#D9343B" if (x // 60) % 2 else gold)
    c.rect(150, 112, 900, 96, fill=cream + "E8", radius=8)
    c.text(W / 2, 184, "Home for the Holidays", SERIF_I, 76, "#7A2A1E", "ms")
    top = 3300  # mantel
    c.rect(40, top, W - 80, 44, fill=wood, radius=6)
    c.rect(70, top + 44, W - 140, 16, fill="#3A2417")
    c.rect(110, top - 44, 270, 42, fill=cream, radius=4)  # little note to Santa
    c.text(245, top - 16, "Milk & Cookies for Santa", HAND, 24, "#7A2A1E", "ms")
    c.rect(930, top - 66, 46, 64, fill="#FFFFFF", radius=6)
    c.rect(930, top - 48, 46, 46, fill="#F3F0EA", radius=6)
    c.ellipse(1040, top - 8, 52, fill="#EDE6DA")
    c.rect(980, top - 10, 120, 10, fill="#EDE6DA")
    for dx in (-26, 0, 26):
        c.ellipse(1040 + dx, top - 22, 18, fill="#C58B4F")
        c.ellipse(1040 + dx - 5, top - 25, 3, fill="#4A2E1E")
        c.ellipse(1040 + dx + 6, top - 18, 3, fill="#4A2E1E")
    for i, x in enumerate([150, 390, 630, 870]):
        stocking(c, x, top + 84, ["#C3262F", green, "#C3262F", green][i], cream, [gold, cream, gold, cream][i] + "C0")
    save_pack(dict(id="christmas-fireplace", name="Fireplace", collection="Festive", canvas=dict(width=W, height=H),
                   background=brick, layout="strip-vertical", slots=slots), c, [10, 8, 4, 11])


# ---------- Y2K ----------

def gradient(stops, n=256):
    """1×n RGB strip interpolated through (t, hex) stops."""
    out = Image.new("RGB", (n, 1))
    for i in range(n):
        t = i / (n - 1)
        for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
            if t0 <= t <= t1:
                k = (t - t0) / (t1 - t0 or 1)
                a, b = hexrgba(c0), hexrgba(c1)
                out.putpixel((i, 0), tuple(round(a[j] + (b[j] - a[j]) * k) for j in range(3)))
                break
    return out


CHROME = [(0, "#FFFFFF"), (0.3, "#E4DCF7"), (0.47, "#B4BBCF"), (0.53, "#5E6380"), (0.7, "#F3D6EE"), (1, "#9FB0D8")]


def chrome_text(c, x, y, s, f, size, outline="#2B2F5A", stroke=7, anchor="ms", stops=CHROME):
    """Bubble lettering with a chrome gradient fill and a dark outline (drawn at SS for clean edges)."""
    fo, pos = font(f, size), (x * SS, y * SS)
    c.note_text(x, y, s, fo, anchor, stroke)
    outer = Image.new("L", c.im.size)
    ImageDraw.Draw(outer).text(pos, s, font=fo, fill=255, anchor=anchor, stroke_width=round(stroke * SS))
    inner = Image.new("L", c.im.size)
    ImageDraw.Draw(inner).text(pos, s, font=fo, fill=255, anchor=anchor)
    c.im.paste(hexrgba(outline), mask=outer)
    x0, y0, x1, y1 = inner.getbbox()
    g = gradient(stops).rotate(90, expand=True).transpose(Image.FLIP_TOP_BOTTOM).resize((x1 - x0, y1 - y0))
    c.im.paste(g.convert("RGBA"), (x0, y0), inner.crop((x0, y0, x1, y1)))


def holo_background(c, stops, seed=0):
    """Iridescent diagonal gradient with soft waves, rendered small and scaled up."""
    w, h = max(2, c.w // 8), max(2, c.h // 8)
    strip, im = gradient(stops, 512), Image.new("RGB", (w, h))
    for yy in range(h):
        for xx in range(w):
            t = (xx / w * 0.55 + yy / h * 0.9 + 0.12 * math.sin(xx / w * 9 + yy / h * 5 + seed)) % 1
            t = abs(2 * t - 1)  # ping-pong so the colours flow back and forth
            im.putpixel((xx, yy), strip.getpixel((round(t * 511), 0)))
    c.im = im.resize(c.im.size, Image.BICUBIC).convert("RGBA")
    c.d = ImageDraw.Draw(c.im)


def butterfly(c, cx, cy, s, wing, spot, body, angle=0):
    lay = Canvas(s * 2.4, s * 2.2)
    ox, oy = s * 1.2, s * 1.1
    for side in (-1, 1):
        lay.oval(ox + side * s * 0.52, oy - s * 0.32, s * 0.55, s * 0.42, wing)
        lay.oval(ox + side * s * 0.38, oy + s * 0.38, s * 0.36, s * 0.3, wing)
        lay.ellipse(ox + side * s * 0.6, oy - s * 0.36, s * 0.17, fill=spot)
        lay.ellipse(ox + side * s * 0.38, oy + s * 0.4, s * 0.1, fill=spot)
        lay.line([(ox, oy - s * 0.5), (ox + side * s * 0.28, oy - s * 0.95)], body, max(2, s * 0.05))
        lay.ellipse(ox + side * s * 0.28, oy - s * 0.95, s * 0.06, fill=body)
    lay.rect(ox - s * 0.07, oy - s * 0.55, s * 0.14, s * 1.15, fill=body, radius=s * 0.07)
    c.paste(lay, cx, cy, angle)


def y2k_chrome():
    W, H = STRIP
    ink, hot, lilac, sky, butter = "#2B2F5A", "#FF4FA3", "#B79CF7", "#8FD3FF", "#FFE066"
    slots = column(W, H, 120, 560, 960, 720, 28)
    c = Canvas(W, H)
    holo_background(c, [(0, "#FBD3EC"), (0.3, "#D9CCFB"), (0.55, "#C4ECF4"), (0.8, "#E9F8D4"), (1, "#FCE1F1")])
    for s in slots:
        x, y, w, h = px(c, s)
        c.rect(x - 8, y - 8, w + 16, h + 16, fill="#FFFFFF", radius=14)
        c.rect(x - 8, y - 8, w + 16, h + 16, outline=ink, width=3, radius=14)
    c.punch(slots)
    chrome_text(c, W / 2, 380, "Y2K", POP, 330, stroke=10)
    chrome_text(c, W / 2, 506, "4EVER", POP, 120, stroke=7)
    for x, y, r, col in [(120, 120, 46, butter), (1080, 150, 38, hot), (220, 470, 26, lilac), (990, 470, 30, sky)]:
        sparkle(c, x, y, r + 6, ink)
        sparkle(c, x, y, r, col)
    butterfly(c, 1030, 300, 62, hot, butter, ink, 18)
    butterfly(c, 150, 300, 50, sky, "#FFFFFF", ink, -16)
    rnd = random.Random(2000)
    for i, y in enumerate(range(640, 3480, 230)):  # stickers down the margins
        x = 60 if i % 2 else W - 60
        kind = i % 3
        if kind == 0:
            butterfly(c, x, y, 34, rnd.choice([hot, lilac, sky]), "#FFFFFF", ink, rnd.uniform(-25, 25))
        elif kind == 1:
            star(c, x, y, 38, ink)
            star(c, x, y, 30, butter)
        else:
            heart(c, x, y, 34, ink)
            heart(c, x, y, 27, hot)
        sparkle(c, W - x, y + 110, 16, "#FFFFFF")
    c.text(W / 2, 3578, "CYBER CUTIE  ·  SAJIN POP CLUB", MONO_SB, 20, ink, "ms", track=6)
    save_pack(dict(id="y2k-chrome", mat=8, name="Y2K Chrome", collection="Pop Club", canvas=dict(width=W, height=H),
                   background="#E7DDF8", layout="strip-vertical", slots=slots), c, [6, 9, 5, 12])


PIX_HEART = [".XX.XX.", "XXXXXXX", "XXXXXXX", ".XXXXX.", "..XXX..", "...X..."]


def pixels(c, x, y, s, grid, fill):
    for r, row in enumerate(grid):
        for k, ch in enumerate(row):
            if ch == "X":
                c.rect(x + k * s, y + r * s, s, s, fill=fill)


def ui_window(c, x, y, w, h, title, bar_stops):
    """Early-2000s desktop window around a photo hole at (x, y, w, h): bevelled frame, gradient title bar, buttons."""
    c.rect(x - 10, y - 54, w + 20, h + 64, fill="#DCD6EC")
    c.rect(x - 10, y - 54, w + 20, 3, fill="#FFFFFF")
    c.rect(x - 10, y - 54, 3, h + 64, fill="#FFFFFF")
    c.rect(x - 10, y + h + 7, w + 20, 3, fill="#6D6688")
    c.rect(x + w + 7, y - 54, 3, h + 64, fill="#6D6688")
    bar = gradient(bar_stops).resize((round((w + 8) * SS), round(38 * SS))).convert("RGBA")
    c.im.paste(bar, (round((x - 4) * SS), round((y - 48) * SS)))
    c.text(x + 8, y - 21, title, MONO_SB, 20, "#FFFFFF", "ls", audit=False)
    for i, sym in enumerate(["_", "o", "x"]):
        bx = x + w - 100 + i * 34
        c.rect(bx, y - 44, 28, 28, fill="#DCD6EC")
        c.rect(bx, y - 44, 28, 28, outline="#6D6688", width=2)
        if sym == "_":
            c.rect(bx + 7, y - 24, 14, 3, fill="#2B2F5A")
        elif sym == "o":
            c.rect(bx + 7, y - 37, 14, 14, outline="#2B2F5A", width=3)
        else:
            c.line([(bx + 8, y - 36), (bx + 20, y - 24)], "#2B2F5A", 3)
            c.line([(bx + 20, y - 36), (bx + 8, y - 24)], "#2B2F5A", 3)


def flip_phone(c, cx, top, ink, body, screen, accent):
    w = 230
    c.rect(cx - w / 2, top, w, 330, fill=ink, radius=40)  # upper half (lid)
    c.rect(cx - w / 2 + 8, top + 8, w - 16, 314, fill=body, radius=34)
    c.rect(cx - 80, top + 50, 160, 200, fill=ink, radius=10)
    c.rect(cx - 72, top + 58, 144, 184, fill=screen, radius=6)
    c.text(cx, top + 120, "LOL :)", MONO_SB, 34, ink, "ms")
    pixels(c, cx - 31, top + 140, 9, PIX_HEART, accent)
    c.text(cx, top + 228, "<3 xoxo", MONO_SB, 22, ink, "ms")
    c.ellipse(cx, top + 26, 6, fill=ink)
    c.rect(cx - w / 2 + 20, top + 330, w - 40, 26, fill="#9C95B8", radius=10)  # hinge
    c.rect(cx - w / 2, top + 356, w, 360, fill=ink, radius=40)  # base with keypad
    c.rect(cx - w / 2 + 8, top + 364, w - 16, 344, fill=body, radius=34)
    c.rect(cx - 40, top + 392, 80, 44, fill="#FFFFFF", radius=20)
    for r in range(4):
        for k in range(3):
            kx, ky = cx - 72 + k * 54, top + 460 + r * 58
            c.rect(kx, ky, 36, 40, fill="#FFFFFF", radius=10)
            c.text(kx + 18, ky + 29, "123456789*0#"[r * 3 + k], MONO_SB, 20, ink, "ms")
    c.line([(cx + w / 2 - 30, top + 10), (cx + w / 2 - 10, top - 50)], ink, 8)  # antenna nub
    c.ellipse(cx + w / 2 - 10, top - 52, 9, fill=accent)


def y2k_flip_phone():
    W, H = 1800, 1200
    pink, ink, hot, mint, blue = "#F9C9E2", "#2B2F5A", "#FF4FA3", "#C9F2E3", "#3B4BDB"
    w, h = 640, 480
    pos = [(70, 104), (760, 104), (70, 678), (760, 678)]
    slots = [slot(W, H, x, y, w, h) for x, y in pos]
    c = Canvas(W, H)
    rnd = random.Random(2001)
    for gy in range(0, H, 24):  # dotted pixel background
        for gx in range(12 if (gy // 24) % 2 else 0, W, 48):
            c.rect(gx, gy, 6, 6, fill="#FFFFFF99")
    titles = ["photo_01.jpg", "bff_02.jpg", "lol_03.jpg", "xoxo_04.jpg"]
    bars = [[(0, "#3B4BDB"), (1, "#B06CF0")], [(0, "#FF4FA3"), (1, "#FFB3D9")], [(0, "#14A38B"), (1, "#8FE3C8")], [(0, "#B06CF0"), (1, "#FF8AC4")]]
    for (x, y), t, b in zip(pos, titles, bars):
        ui_window(c, x, y, w, h, t, b)
    c.punch(slots)
    flip_phone(c, 1600, 120, ink, "#E7E0F7", mint, hot)
    for x, y, r in [(1460, 90, 22), (1760, 300, 16), (1450, 900, 18)]:
        sparkle(c, x, y, r, "#FFFFFF")
    pixels(c, 1446, 980, 10, PIX_HEART, hot)
    pixels(c, 1700, 1010, 7, PIX_HEART, blue)
    c.text(1600, 1150, "you've got a pic!", HAND, 38, ink, "ms")
    c.text(1600, 1182, "SAJIN POP CLUB", MONO_SB, 16, ink, "ms", track=5)
    save_pack(dict(id="y2k-flip-phone", mat=10, name="Flip Phone", collection="Pop Club", canvas=dict(width=W, height=H),
                   background=pink, layout="grid-2x2", slots=slots), c, [11, 2, 7, 4])


def y2k_christmas():
    W, H = STRIP
    pink, hot, silver, ink, white = "#FFC6E2", "#FF3D9A", "#C9CEDB", "#2B2F5A", "#FFFFFF"
    slots = column(W, H, 120, 580, 960, 720, 20)
    c = Canvas(W, H)
    rnd = random.Random(1999)
    scatter(c, slots, rnd, 700, 6, lambda x, y: c.ellipse(x, y, rnd.uniform(1.5, 3.5), fill=rnd.choice([white, silver, hot, "#FFE9F4"])))
    for x in range(0, W, 2):  # pink + silver tinsel swag
        y = 50 + 60 * math.sin(math.pi * ((x % 400) / 400))
        for _ in range(3):
            c.line([(x, y - 22 + rnd.uniform(-5, 5)), (x + rnd.uniform(-7, 7), y + 22 + rnd.uniform(-5, 5))],
                   rnd.choice([silver, white, hot, "#FF8CC6", silver]), 2.5)
    for x in range(80, W, 400):
        star(c, x + 120, 140, 24, ink)
        star(c, x + 120, 140, 18, white)
    c.text(W / 2 + 8, 352, "xoxo", POP, 190, ink, "ms", stroke=14, stroke_fill=ink)
    c.text(W / 2, 344, "xoxo", POP, 190, hot, "ms", stroke=14, stroke_fill=white)
    chrome_text(c, W / 2, 506, "merry xmas", POP, 132, stroke=8)
    for x, y, r in [(110, 430, 34), (1090, 300, 40), (160, 220, 20), (1060, 520, 22)]:
        sparkle(c, x, y, r + 6, ink)
        sparkle(c, x, y, r, white)
    for i, y in enumerate(range(700, 3450, 260)):  # sticker column down both margins
        x = 60 if i % 2 else W - 60
        if i % 3 == 0:
            heart(c, x, y, 34, ink)
            heart(c, x, y, 27, hot)
        elif i % 3 == 1:
            sparkle(c, x, y, 40, ink)
            sparkle(c, x, y, 33, white)
        else:
            star(c, x, y, 36, ink)
            star(c, x, y, 28, silver)
    footer(c, W / 2, 3520, H, "SAJIN  ·  MERRY Y2K-MAS  ·  2026", MONO_SB, 20, ink, track=6)
    save_pack(dict(id="y2k-christmas", name="Y2K Christmas", collection="Festive", canvas=dict(width=W, height=H),
                   background=pink, layout="strip-vertical", slots=slots), c, [5, 12, 6, 9])


if __name__ == "__main__":
    for make in [minimal_ivory, twin_cut, vintage_film, contact_sheet, pastel_grid, y2k_polaroid, birthday, winter, postcard,
                 christmas_classic, christmas_cozy_plaid, christmas_ribbon, christmas_pastel_ornament,
                 christmas_ugly_sweater, christmas_north_pole, christmas_fireplace, y2k_christmas, y2k_chrome, y2k_flip_phone,
                 newyear_midnight, newyear_seollal, newyear_confetti]:
        make()
