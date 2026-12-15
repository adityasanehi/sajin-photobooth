import io
import json
import math
import zipfile

from PIL import Image, ImageDraw

from app.slots import detect_slots
from tests.test_api import ADM, DEV, client  # noqa: F401  (fixture)


def overlay(size, holes=(), polys=(), fill=(17, 17, 17, 255), bg=None):
    im = Image.new("RGBA", size, bg or fill)
    d = ImageDraw.Draw(im)
    if bg:
        d.rectangle((100, 100, size[0] - 101, size[1] - 101), fill=fill)
    for box in holes:
        d.rectangle(box, fill=(0, 0, 0, 0))
    for p in polys:
        d.polygon(p, fill=(0, 0, 0, 0))
    b = io.BytesIO()
    im.save(b, "PNG")
    return b.getvalue()


STRIP = [(60, 80 + i * 870, 1139, 80 + i * 870 + 759) for i in range(4)]


def near(a, b, tol=0.015):
    return abs(a - b) <= tol


def test_four_vertical_holes():
    w, h, slots = detect_slots(overlay((1200, 3600), STRIP[::-1]))
    assert (w, h) == (1200, 3600) and len(slots) == 4
    for i, s in enumerate(slots):
        assert s["photoIndex"] == i and s["rotation"] == 0
        assert near(s["x"], 0.05) and near(s["width"], 0.9, 0.02)
        assert near(s["y"], (80 + i * 870) / 3600) and near(s["height"], 760 / 3600)
        assert s["x"] < 0.05 and s["width"] > 0.9  # bleed: grown by a pixel each side


def test_rotated_hole():
    cx, cy, hw, hh, t = 500, 500, 250, 150, math.radians(12)
    poly = [(cx + dx * math.cos(t) - dy * math.sin(t), cy + dx * math.sin(t) + dy * math.cos(t))
            for dx, dy in ((-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh))]
    _, _, [s] = detect_slots(overlay((1000, 1000), polys=[poly]))
    assert near(s["rotation"], 12, 0.5)
    assert near(s["width"], 0.5, 0.02) and near(s["height"], 0.3, 0.02)
    assert near(s["x"] + s["width"] / 2, 0.5, 0.005) and near(s["y"] + s["height"] / 2, 0.5, 0.005)


def test_speck_ignored_and_grid_order():
    holes = [(50, 50, 450, 450), (550, 60, 950, 450), (50, 550, 450, 950), (550, 550, 950, 950), (480, 480, 484, 484)]
    _, _, slots = detect_slots(overlay((1000, 1000), holes))
    assert [(round(s["x"], 1), round(s["y"], 1)) for s in slots] == [(0.0, 0.0), (0.5, 0.1), (0.0, 0.5), (0.5, 0.5)]


def test_background_and_full_bleed():
    # Transparent surround with an opaque card: the surround is dropped, the card's hole kept.
    _, _, slots = detect_slots(overlay((1000, 1000), [(300, 300, 700, 700)], bg=(0, 0, 0, 0)))
    assert len(slots) == 1 and near(slots[0]["x"], 0.3)
    # Opaque border elsewhere: a hole touching the edge is a full-bleed slot.
    _, _, slots = detect_slots(overlay((1000, 1000), [(0, 0, 999, 600)]))
    assert len(slots) == 1 and slots[0]["x"] == 0 and slots[0]["width"] == 1


def test_upload_png_and_zip_without_frame_json(client):  # noqa: F811
    png = overlay((1200, 3600), STRIP)
    r = client.post("/api/v1/frames", headers=ADM, files={"file": ("x.png", png, "image/png")},
                    data={"id": "Lobby Strip", "collection": "Venue"})
    assert r.status_code == 201, r.text
    fj = client.get(r.json()["files"]["frame.json"].replace("http://testserver", ""), headers=DEV).json()
    assert fj["id"] == "lobby-strip" and fj["name"] == "Lobby Strip" and fj["collection"] == "Venue"
    assert fj["canvas"] == {"width": 1200, "height": 3600} and len(fj["slots"]) == 4 and fj["background"] == "#FFFFFF"

    b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z:
        z.writestr("Summer Fun/overlay.png", png)
        z.writestr("Summer Fun/frame.json", json.dumps({"slots": [], "background": "#FFEEDD"}))
    r = client.post("/api/v1/frames", headers=ADM, files={"file": ("p.zip", b.getvalue(), "application/zip")})
    assert r.status_code == 201, r.text
    assert r.json()["id"] == "summer-fun"
    fj = client.get(r.json()["files"]["frame.json"].replace("http://testserver", ""), headers=DEV).json()
    assert fj["name"] == "Summer Fun" and fj["collection"] == "Custom" and fj["background"] == "#FFEEDD"

    solid = overlay((400, 400))
    assert client.post("/api/v1/frames", headers=ADM, files={"file": ("s.png", solid, "image/png")},
                       data={"id": "solid"}).status_code == 422
