"""Run with Python 3 and Pillow on macOS."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

OUT = Path(__file__).resolve().parent
RES = OUT.parents[2] / "ios/PhotoBooth/Resources"
ICON = RES / "Assets.xcassets/AppIcon.appiconset/AppIcon.png"
PROFILE = Path("/System/Library/ColorSync/Profiles/sRGB Profile.icc").read_bytes()
PAPER, INK, RED = "#F4EFE6", "#151311", "#C2361F"
S = 4


def canvas(color=PAPER):
    return Image.new("RGB", (1024*S, 1024*S), color)


def polygon(im, points, color):
    ImageDraw.Draw(im).polygon([(round(x*S), round(y*S)) for x, y in points], color)


def bar(im, x, y, w, h, color):
    polygon(im, [(x,y), (x+w,y), (x+w,y+h), (x,y+h)], color)


def strip(im, x, y, width, sine, cosine, selected=False):
    # Coordinates in strip widths, measured from the top edge midpoint.
    def block(u, v, w, h, color):
        polygon(im, [(x + width*(a*cosine - b*sine), y + width*(a*sine + b*cosine))
                     for a, b in [(u,v), (u+w,v), (u+w,v+h), (u,v+h)]], color)
    block(-.5, 0, 1, 3, INK)
    for i in range(4):
        block(-.34, .15 + .71*i, .68, .55, RED if selected and i == 3 else PAPER)


def save(im, path):
    im = im.resize((1024, 1024), Image.Resampling.LANCZOS)
    im.save(path, icc_profile=PROFILE)
    return im


def preview(icon):
    sheet = Image.new("RGB", (2304, 1536))
    draw = ImageDraw.Draw(sheet)
    font = ImageFont.truetype(str(RES / "Fonts/DMMono-Medium.ttf"), 23)
    for offset, bg, fg, name in [(0, "#D8D5CE", INK, "LIGHT"), (1152, "#252422", PAPER, "DARK")]:
        draw.rectangle((offset, 0, offset+1151, 1535), bg)
        draw.text((offset+64, 62), "SAJIN   /   " + name, fg, font, anchor="lm")
        draw.text((offset+1088, 62), "1024 px", fg, font, anchor="rm")
        for n, cx, cy in [(1024,576,632), (180,192,1312), (120,448,1312),
                          (80,704,1312), (40,960,1312)]:
            # Approximate the home screen mask on the sheet only.
            mask = Image.new("L", (4*n, 4*n))
            ImageDraw.Draw(mask).rounded_rectangle((0,0,4*n-1,4*n-1), .89*n, 255)
            sheet.paste(icon.resize((n,n), Image.Resampling.LANCZOS),
                        (offset+cx-n//2, cy-n//2), mask.resize((n,n), Image.Resampling.LANCZOS))
            if n != 1024:
                draw.text((offset+cx, 1460), f"{n} px", fg, font, anchor="mm")
    sheet.save(OUT / "preview.png", icc_profile=PROFILE)


sa = canvas()
polygon(sa, [(282,422), (411,349), (620,705), (491,780)], INK)
strip(sa, 417, 214, 196, .4, .916515)
bar(sa, 752, 424, 178, 136, RED)
bar(sa, 656, 158, 146, 708, INK)
preview(save(sa, ICON))

flash = canvas()
strip(flash, 586, 121, 275, .28, .96, True)
polygon(flash, [(225,167),(256,260),(349,291),(256,322),
                (225,415),(194,322),(101,291),(194,260)], INK)
save(flash, OUT / "flash.png")

contact = canvas(INK)
for i in range(4):
    x, y = 168 + 366*(i%2), 168 + 366*(i//2)
    bar(contact, x, y, 322, 322, RED if i == 3 else PAPER)
ImageDraw.Draw(contact).ellipse((308*S,308*S,716*S,716*S), INK)
save(contact, OUT / "contact.png")

with Image.open(ICON) as check:
    check.load()
    assert check.size == (1024, 1024) and check.mode == "RGB"
    assert check.info["icc_profile"] == PROFILE and "transparency" not in check.info
