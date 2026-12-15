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

    def poly(self, pts, fill):
        self.d.polygon([(x * SS, y * SS) for x, y in pts], fill=self._c(fill))

    def text(self, x, y, s, f, size, fill, anchor="ls", track=0):
        fo, fill = font(f, size), self._c(fill)
        if not track:
            self.d.text((x * SS, y * SS), s, font=fo, fill=fill, anchor=anchor)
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


def classic_mono():
    W, H = STRIP
    slots = column(W, H, FOURCUT["x"], 72, FOURCUT["w"], FOURCUT["h"], 32)
    c = Canvas(W, H)
    c.text(W / 2, 3462, "sajin", SERIF_I, 150, "#F4F1EA", "ms")
    c.text(W / 2, 3538, "FOUR CUTS  ·  네 컷의 순간", KR_SERIF, 24, "#8C8A85", "ms", track=4)
    c.ellipse(W / 2 + c.text_width("sajin", SERIF_I, 150) / 2 + 14, 3452, 7, fill="#F4F1EA")
    save_pack(dict(id="classic-mono", name="Classic Mono", collection="Essentials", canvas=dict(width=W, height=H),
                   background="#0E0E0E", layout="strip-vertical", slots=slots), c, [1, 3, 2, 4])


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
        c.text(x, y + sh + 30, f"{i + 1:02d}", MONO_SB, 18, "#C9BFAE", "ls", track=2)
        triangle(c, x + 44, y + sh + 23, 14, "#C9BFAE")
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
    save_pack(dict(id="winter-holiday", name="Winter Holiday", collection="Festive", version=2, canvas=dict(width=W, height=H),
                   background=pine, layout="strip-vertical", slots=slots), c, [8, 10, 5, 3])


def venue_seongsu():
    W, H = STRIP
    greige, ink, terra = "#DDD6CB", "#1E1B18", "#B4532A"
    slots = column(W, H, FOURCUT["x"], 272, FOURCUT["w"], FOURCUT["h"], 28)
    c = Canvas(W, H)
    c.text(72, 146, "SAJIN HOUSE", BLACK, 84, ink, "ls", track=2)
    c.text(74, 208, "성수  ·  SEONGSU, SEOUL", KR_SERIF_B, 30, ink, "ls", track=4)
    c.ellipse(1060, 136, 70, fill=terra)
    c.text(1060, 150, "사진", KR_SERIF_B, 44, "#F5EEE3", "ms")
    c.rect(72, 240, 1056, 2, fill=ink)
    c.text(72, 3572, "EST. 2026  ·  OPEN DAILY 11—22", MONO_M, 20, "#5E5850", "ls", track=4)
    c.text(1128, 3572, "@sajinhouse", MONO_SB, 20, terra, "rs", track=2)
    save_pack(dict(id="venue-seongsu", name="Sajin House Seongsu", collection="Venue", canvas=dict(width=W, height=H),
                   background=greige, layout="strip-vertical", slots=slots), c, [2, 9, 4, 1])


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
    c.text(1620, 1140, "POST CARD · 엽서", KR_SERIF_B, 20, ink, "ms", track=3)
    save_pack(dict(id="postcard-seoul", name="Seoul Postcard", collection="Essentials", canvas=dict(width=W, height=H),
                   background=paper, layout="postcard", slots=slots), c, [3])


# ---------- Festive: Christmas + New Year (original artwork; see docs/design/frames/CHRISTMAS_RESEARCH.md) ----------

def clear_of(slots, c, x, y, pad):
    """True when (x, y) is at least `pad` px outside every slot, so scattered decoration never covers a photo."""
    return all(not (sx - pad < x < sx + sw + pad and sy - pad < y < sy + sh + pad) for sx, sy, sw, sh in (px(c, s) for s in slots))


def scatter(c, slots, rnd, n, pad, draw, keep_out=()):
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
    c.text(W / 2, 214, "Merry Christmas", DSERIF_I, 132, red, "ms")
    c.text(W / 2, 278, "메리 크리스마스  ·  2026", KR_SERIF_B, 30, green, "ms", track=6)
    holly(c, 120, 110, 70, green, red)
    holly(c, W - 120, 110, 70, green, red)
    star(c, W / 2, 80, 26, gold)
    save_pack(dict(id="christmas-classic", name="Classic Christmas", collection="Festive", canvas=dict(width=W, height=H),
                   background=cream, layout="strip-vertical", slots=slots), c, [1, 8, 3, 10])


def christmas_snowy_night():
    W, H = STRIP
    navy, snow, warm, roof = "#16213E", "#F3F1EA", "#F2C46B", "#0D1428"
    slots = column(W, H, 120, 72, 960, 720, 28)
    c = Canvas(W, H)
    rnd = random.Random(12)
    scatter(c, slots, rnd, 260, 6, lambda x, y: c.ellipse(x, y, rnd.uniform(1.5, 4), fill=snow + rnd.choice(["70", "A0", "E0"])),
            keep_out=[(0, 3060, W, H)])
    base = 3600
    houses = [(40, 210, 110), (230, 170, 150), (380, 240, 90), (600, 190, 130), (770, 230, 100), (980, 200, 140)]
    for x, w, h in houses:  # skyline with snowy roofs and lit windows
        top = base - 60 - h
        c.rect(x, top, w - 16, h + 60, fill=roof)
        c.poly([(x - 14, top + 2), (x + (w - 16) / 2, top - 70), (x + w - 2, top + 2)], roof)
        c.poly([(x - 14, top + 2), (x + (w - 16) / 2, top - 70), (x + w - 2, top + 2), (x + w - 14, top + 14),
                (x + (w - 16) / 2, top - 50), (x - 2, top + 14)], snow)
        for wx in range(int(x + 22), int(x + w - 50), 54):
            c.rect(wx, top + 34, 26, 30, fill=warm if (wx // 54) % 3 else warm + "60")
    c.rect(0, base - 40, W, 40, fill=snow)
    c.ellipse(1060, 3130, 46, fill=snow)
    c.ellipse(1040, 3116, 44, fill=navy)
    c.text(W / 2, 3200, "Silent Night", SERIF_I, 120, snow, "ms")
    c.text(W / 2, 3250, "고요한 밤  ·  SNOWY SEOUL", KR_SERIF_B, 26, snow + "C0", "ms", track=6)
    for x, y, r in [(120, 3120, 24), (300, 3100, 14), (200, 3240, 14)]:
        snowflake(c, x, y, r, snow, 2)
    save_pack(dict(id="christmas-snowy-night", name="Snowy Night", collection="Festive", canvas=dict(width=W, height=H),
                   background=navy, layout="strip-vertical", slots=slots), c, [9, 2, 12, 4])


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
    save_pack(dict(id="christmas-cozy-plaid", name="Cozy Plaid", collection="Festive", canvas=dict(width=W, height=H),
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
    slots = column(W, H, 120, 590, 960, 720, 28)
    c = Canvas(W, H)
    rnd = random.Random(27)
    for x, y, r, col in [(220, 170, 140, gold + "B0"), (980, 130, 110, pale + "90"), (1040, 420, 80, gold + "80"),
                         (130, 430, 70, pale + "70"), (600, 90, 60, gold + "60")]:
        firework(c, x, y, r, col, rnd=rnd)
    scatter(c, slots, rnd, 90, 8, lambda x, y: c.ellipse(x, y, rnd.uniform(1.5, 3.5), fill=gold + rnd.choice(["60", "A0"])))
    c.text(W / 2, 470, "2027", DSERIF, 400, gold, "ms")
    c.text(W / 2, 545, "HAPPY NEW YEAR  ·  새해 복 많이 받으세요", KR_SERIF_B, 26, pale, "ms", track=5)
    for s in slots:
        x, y, w, h = px(c, s)
        c.rect(x - 12, y - 12, w + 24, h + 24, outline=gold + "A0", width=2)
    c.text(W / 2, 3580, "00 : 00  ·  SAJIN COUNTDOWN", MONO_SB, 20, gold, "ms", track=6)
    save_pack(dict(id="newyear-midnight", name="Midnight 2027", collection="Festive", canvas=dict(width=W, height=H),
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
    cream, red, blue, yellow, pink, mint, ink = "#FFF5E6", "#E2462F", "#2747C9", "#F4B930", "#F29CB0", "#6CC4A1", "#1C1A17"
    w, h, gap = 680, 510, 36
    x0 = W - 60 - 2 * w - gap
    slots = [slot(W, H, x0 + col * (w + gap), 60 + row * (h + gap), w, h) for row in range(2) for col in range(2)]
    c = Canvas(W, H)
    rnd = random.Random(2027)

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
    scatter(c, slots, rnd, 420, 22, bit, keep_out=[(40, 330, 340, 900)])
    c.text(190, 420, "HAPPY", BLACK, 64, ink, "ms")
    c.text(190, 494, "NEW", BLACK, 64, ink, "ms")
    c.text(190, 568, "YEAR", BLACK, 64, ink, "ms")
    c.text(190, 720, "2027", POP, 118, red, "ms")
    c.text(190, 800, "새해 복 많이!", HAND, 46, blue, "ms")
    c.text(190, 860, "SAJIN · 01.01", MONO_SB, 18, ink, "ms", track=4)
    save_pack(dict(id="newyear-confetti", name="Confetti 2027", collection="Festive", canvas=dict(width=W, height=H),
                   background=cream, layout="grid-2x2", slots=slots), c, [11, 6, 3, 12])


def wavy_rect(c, x, y, w, h, fill, amp=6, period=36, width=5):
    """Hand-piped icing line around a rectangle: a sine wobble along each edge's outward normal."""
    pts = []
    for (x0, y0, x1, y1, nx, ny) in ((x, y, x + w, y, 0, -1), (x + w, y, x + w, y + h, 1, 0),
                                     (x + w, y + h, x, y + h, 0, 1), (x, y + h, x, y, -1, 0)):
        L = math.hypot(x1 - x0, y1 - y0)
        for i in range(int(L / 4)):
            t, o = i * 4 / L, amp * math.sin(2 * math.pi * i * 4 / period)
            pts.append((x0 + (x1 - x0) * t + nx * o, y0 + (y1 - y0) * t + ny * o))
    c.line(pts + pts[:1], fill, width)


def ginger_cookie(c, cx, cy, s, dough, icing, button):
    """Round-headed cookie person: head, body and four rounded limbs, piped face and buttons."""
    for (dx, dy, a) in ((-0.42, -0.02, -35), (0.42, -0.02, 35), (-0.2, 0.55, 15), (0.2, 0.55, -15)):
        lay = Canvas(s * 0.34, s * 0.62)
        lay.rect(0, 0, s * 0.34, s * 0.62, fill=dough, radius=s * 0.17)
        c.paste(lay, cx + dx * s, cy + dy * s, a + (90 if dy < 0.3 else 0))
    c.ellipse(cx, cy + s * 0.12, s * 0.33, fill=dough)
    c.ellipse(cx, cy - s * 0.38, s * 0.27, fill=dough)
    c.ellipse(cx - s * 0.09, cy - s * 0.42, s * 0.035, fill=icing)
    c.ellipse(cx + s * 0.09, cy - s * 0.42, s * 0.035, fill=icing)
    c.line([(cx - s * 0.1 + i * s * 0.02, cy - s * 0.3 + s * 0.04 * math.sin(i / 10 * math.pi)) for i in range(11)], icing, s * 0.025)
    for k in range(3):
        c.ellipse(cx, cy - s * 0.02 + k * s * 0.15, s * 0.045, fill=button[k % len(button)])
    for (dx, dy) in ((-0.55, -0.02), (0.55, -0.02), (-0.25, 0.78), (0.25, 0.78)):
        c.line([(cx + dx * s + (j % 2) * s * 0.04 - s * 0.02, cy + dy * s - s * 0.08 + j * s * 0.04) for j in range(5)], icing, s * 0.022)


def gingerbread_house(c, cx, base, s, dough, dark, icing, candy):
    w, h = s, s * 0.62
    x0, top = cx - w / 2, base - h
    c.rect(x0, top, w, h, fill=dough)
    c.poly([(x0 - s * 0.1, top + 4), (cx, top - s * 0.48), (x0 + w + s * 0.1, top + 4)], dark)
    for side in (-1, 1):  # icing scallops along both roof edges
        for i in range(9):
            t = (i + 0.5) / 9
            ex, ey = cx + side * t * (w / 2 + s * 0.1), top - s * 0.48 + t * (s * 0.48 + 4)
            c.ellipse(ex, ey, s * 0.035, fill=icing)
    c.rect(cx - s * 0.11, base - s * 0.3, s * 0.22, s * 0.3, fill=dark, radius=s * 0.1)
    for wx in (x0 + s * 0.13, x0 + w - s * 0.29):
        c.rect(wx, top + s * 0.12, s * 0.16, s * 0.16, fill="#FBD77A")
        c.line([(wx + s * 0.08, top + s * 0.12), (wx + s * 0.08, top + s * 0.28)], icing, 4)
        c.line([(wx, top + s * 0.2), (wx + s * 0.16, top + s * 0.2)], icing, 4)
    c.line([(x0 + i * w / 12, top + (8 if i % 2 else 0)) for i in range(13)], icing, 6)
    for i, col in enumerate(candy):  # gumdrops on the ridge
        c.ellipse(cx + (i - 1) * s * 0.12, top - s * 0.48 + s * 0.02 + abs(i - 1) * s * 0.11, s * 0.045, fill=col)


def christmas_gingerbread():
    W, H = 1200, 1800
    dough, dark, icing, cherry, mint, butter = "#B8743F", "#7A4524", "#FFF7EC", "#D9474B", "#7CCBB0", "#F5C855"
    w, h, gap = 520, 690, 40
    slots = [slot(W, H, 60 + col * (w + gap), 60 + row * (h + gap), w, h) for row in range(2) for col in range(2)]
    c = Canvas(W, H)
    rnd = random.Random(1225)
    scatter(c, slots, rnd, 140, 22, lambda x, y: c.ellipse(x, y, rnd.uniform(2, 4), fill=icing + "70"), keep_out=[(0, 1500, W, H)])
    for s in slots:
        x, y, w2, h2 = px(c, s)
        wavy_rect(c, x - 18, y - 18, w2 + 36, h2 + 36, icing)
    gingerbread_house(c, 1050, 1760, 200, "#C9864C", dark, icing, [cherry, mint, butter])
    ginger_cookie(c, 140, 1652, 130, "#C9864C", icing, [cherry, mint, butter])
    c.text(250, 1650, "Gingerbread Cafe", HAND, 76, icing, "ls")
    c.text(254, 1712, "진저브레드 카페  ·  달콤한 크리스마스", KR_SERIF_B, 26, "#FBE3C8", "ls", track=3)
    star(c, 880, 1560, 18, butter)
    sparkle(c, 1160, 1560, 16, icing)
    save_pack(dict(id="christmas-gingerbread", name="Gingerbread Café", collection="Festive", canvas=dict(width=W, height=H),
                   background=dough, layout="grid-2x2", slots=slots), c, [6, 4, 7, 2])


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
    slots = column(W, H, 120, 580, 960, 720, 28)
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
    c.text(W / 2, 3578, "sajin", SERIF_I, 44, cherry, "ms")
    save_pack(dict(id="christmas-pastel-ornament", name="Pastel Ornament", collection="Festive", canvas=dict(width=W, height=H),
                   background=pink, layout="strip-vertical", slots=slots), c, [5, 11, 2, 9])


if __name__ == "__main__":
    for make in [classic_mono, minimal_ivory, twin_cut, vintage_film, contact_sheet, pastel_grid, y2k_polaroid,
                 birthday, winter, venue_seongsu, postcard, christmas_classic, christmas_snowy_night,
                 christmas_cozy_plaid, christmas_ribbon, newyear_midnight, newyear_seollal, newyear_confetti,
                 christmas_gingerbread, christmas_pastel_ornament]:
        make()
