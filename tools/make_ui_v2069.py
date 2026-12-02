# UI images of the v2.069 portrait (Pillow). Run: python3 make_ui_v2069.py EXTENSION_DIR
import sys
from PIL import Image, ImageDraw
D = sys.argv[1] + "/ui/"
BK, DK, MD, LT, WH = 0, 68, 136, 221, 255
YEL, ORG = 238, 204  # warning bands: yellow, orange and red (light, for e-ink)
# Chrome: the v2.068 buttons (☰, light, ✕ at the top, localities at the bottom), nothing else.
c = Image.open(D + "p-simplu.png").convert("L")
ImageDraw.Draw(c).rectangle([0, 100, 757, 940], fill=WH)
c.save(D + "p-nou.png", optimize=True)
# Warning band 678 x 56: rounded (8), 3 px outline; light gray (yellow) or medium gray.
for n, fill in ((1, YEL), (2, ORG)):
    im = Image.new("L", (678, 56), WH)
    ImageDraw.Draw(im).rounded_rectangle([0, 0, 677, 55], 8, fill=fill, outline=BK, width=3)
    im.save(D + "p-avert-%d.png" % n, optimize=True)
    # Warning triangle 40 x 40 on the band's gray: white inside, black outline and "!".
    t = Image.new("L", (40, 40), fill); d = ImageDraw.Draw(t)
    cx, cy, s = 20, 21, 17
    d.polygon([(cx, cy - s), (cx - s * 1.1, cy + s * .8), (cx + s * 1.1, cy + s * .8)], outline=BK, width=3, fill=WH)
    d.line([cx, cy - s * .3, cx, cy + s * .25], fill=BK, width=3)
    d.ellipse([cx - 2, cy + s * .42, cx + 2, cy + s * .42 + 4], fill=BK)
    t.save(D + "p-triunghi-%d.png" % n, optimize=True)

