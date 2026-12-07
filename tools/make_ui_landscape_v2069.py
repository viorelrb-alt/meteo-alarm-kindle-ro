# UI images of the v2.069 landscape screen (Pillow). Run: python3 make_ui_landscape_v2069.py EXTENSION_DIR
# Needs the v2.068 ui/l-simplu.png and ui/l-5zile.png in EXTENSION_DIR/ui/.
import sys
from PIL import Image, ImageDraw
D = sys.argv[1] + "/ui/"
BK, DK, MD, LT, WH = 0, 68, 136, 221, 255
YEL, ORG = 238, 204  # warning bands: yellow, orange and red (light, for e-ink)
# ---- Landscape (v2.069 step 6), 1024 x 758 --------------------------------------------------
def rr(d, box, r=10, fill=None, outline=BK, width=3):
    d.rounded_rectangle(box, r, fill=fill, outline=outline, width=width)

def cap_frame(im, x0, y0, x1, y1, head):
    """Rounded 3 px frame; with HEAD > 0 a light gray title band of that height (rounded top)."""
    d = ImageDraw.Draw(im)
    rr(d, [x0, y0, x1, y1], 10, fill=WH)
    if head:
        t = Image.new("L", im.size, WH)
        ImageDraw.Draw(t).rounded_rectangle([x0, y0, x1, y1], 10, fill=LT)
        im.paste(t.crop((x0 + 2, y0 + 2, x1 - 1, y0 + head)), (x0 + 2, y0 + 2))
        d.rectangle([x0 + 2, y0 + head, x1 - 2, y0 + head + 1], fill=BK)
        rr(d, [x0, y0, x1, y1], 10, fill=None)

def l_base(lines=True):
    """Chrome shared by the landscape screens: the four v2.068 buttons, the divider under the
    clock, the framed left panel with its two light lines."""
    src = Image.open(D + "l-simplu.png").convert("L")
    im = Image.new("L", (1024, 758), WH)
    for box in ((838, 16, 996, 98), (838, 672, 996, 752)):
        im.paste(src.crop(box), box[:2])
    d = ImageDraw.Draw(im)
    d.rectangle([516, 103, 983, 105], fill=BK)
    rr(d, [40, 40, 496, 719], 12, fill=WH)
    if lines:
        d.rectangle([58, 484, 478, 485], fill=LT)
        d.rectangle([58, 624, 478, 625], fill=LT)
    return im

im = l_base(False); im.save(D + "l-nou.png", optimize=True)
# Simple view: two 3-hour boxes, the good-hours row, three boxes at the bottom.
im = l_base()
cap_frame(im, 516, 147, 740, 322, 38)
cap_frame(im, 759, 147, 983, 322, 38)
cap_frame(im, 516, 337, 983, 390, 0)
for x0, x1 in ((516, 663), (674, 821), (832, 983)):
    cap_frame(im, x0, 405, x1, 664, 0)
    ImageDraw.Draw(im).rectangle([x0 + 12, 447, x1 - 12, 448], fill=LT)
im.save(D + "l-nou-simplu.png", optimize=True)
# 5-day view: the v2.068 day cards on the right, the new left panel.
old = Image.open(D + "l-5zile.png").convert("L")
im = l_base()
im.paste(old.crop((505, 106, 1024, 672)), (505, 106))
im.save(D + "l-nou-5zile.png", optimize=True)
# Warning band 424 x 74 (landscape): light gray (yellow) or medium gray (orange, red).
for n, fill in ((1, YEL), (2, ORG)):
    b = Image.new("L", (424, 74), WH)
    ImageDraw.Draw(b).rounded_rectangle([0, 0, 423, 73], 8, fill=fill, outline=BK, width=3)
    b.save(D + "l-avert-%d.png" % n, optimize=True)
# Barometer glyph 56 x 40.
g = Image.new("L", (56, 40), WH); d = ImageDraw.Draw(g)
d.arc([2, 2, 53, 53], 180, 360, fill=BK, width=4)
d.line([28, 28, 40, 10], fill=BK, width=4)
d.ellipse([24, 24, 32, 32], fill=BK)
d.line([2, 28, 8, 28], fill=BK, width=3); d.line([48, 28, 54, 28], fill=BK, width=3)
g.save(D + "ic-presiune.png", optimize=True)
