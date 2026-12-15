"""Crop downloaded Pexels originals to 4:3 / 3:4 and write SamplePhotos/sample-NN.jpg (1600px long edge, q80).
Usage: .venv/bin/python -I prepare_samples.py <dir with <pexels-id>.jpg> <out dir>
Sources: docs/design/PHOTO_CREDITS.md. Originals fetched from images.pexels.com/photos/<id>/pexels-photo-<id>.jpeg?w=2400"""
import sys
from PIL import Image, ImageOps

# (pexels id, horizontal centre, vertical centre) of the crop window
PHOTOS = [
    (4350315, 0.50, 0.45), (3758100, 0.50, 0.40), (5253943, 0.50, 0.40), (27087200, 0.55, 0.45),
    (12979857, 0.50, 0.30), (4858873, 0.50, 0.35), (31255962, 0.52, 0.50), (6579978, 0.50, 0.45),
    (4178725, 0.48, 0.40), (36697531, 0.55, 0.50), (5935239, 0.50, 0.40), (7149169, 0.50, 0.50),
]

def crop(im, aspect, cx, cy):
    w, h = im.size
    cw, ch = (w, round(w / aspect)) if w / h < aspect else (round(h * aspect), h)
    x = min(max(round(cx * w - cw / 2), 0), w - cw)
    y = min(max(round(cy * h - ch / 2), 0), h - ch)
    return im.crop((x, y, x + cw, y + ch))

src, out = sys.argv[1], sys.argv[2]
for n, (pid, cx, cy) in enumerate(PHOTOS, 1):
    im = ImageOps.exif_transpose(Image.open(f"{src}/{pid}.jpg")).convert("RGB")
    im = crop(im, 3 / 4 if im.height > im.width else 4 / 3, cx, cy)
    im.thumbnail((1600, 1600), Image.LANCZOS)
    im.save(f"{out}/sample-{n:02d}.jpg", quality=80, optimize=True, progressive=False)
    print(f"sample-{n:02d}.jpg", im.size)
