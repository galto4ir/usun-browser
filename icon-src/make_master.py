"""Build a 1024x1024 macOS app icon master from the source artwork.

- traces the icon's own outline (everything not connected to the white
  background), so its rounded corners are kept exactly
- scales the icon body to Apple's 824x824 grid, centered on a 1024 canvas
- transparent outside the body, plus the soft drop shadow macOS icons use
"""
import sys
from PIL import Image, ImageDraw, ImageFilter
import numpy as np

src, out = sys.argv[1], sys.argv[2]
img = Image.open(src).convert("RGB")
w, h = img.size

# 1. Background = near-white pixels connected to the image border (flood fill),
#    so white shapes inside the icon (the ">_" glyph) are kept.
a = np.asarray(img).astype(int)
whiteish = Image.fromarray(((a.min(axis=2) > 225) * 255).astype("uint8"))
bg = whiteish.copy()
for seed in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)]:
    ImageDraw.floodfill(bg, seed, 128)
inside = np.asarray(bg) != 128
mask = Image.fromarray((inside * 255).astype("uint8"))
# Shave the light halo at the rim and soften the edge.
mask = mask.filter(ImageFilter.MinFilter(5)).filter(ImageFilter.GaussianBlur(1.2))

# 2. Square crop around the icon body.
rows, cols = np.where(inside.any(axis=1))[0], np.where(inside.any(axis=0))[0]
top, bottom, left, right = rows[0], rows[-1], cols[0], cols[-1]
side = max(bottom - top, right - left) + 1
cx, cy = (left + right) / 2, (top + bottom) / 2
box = (round(cx - side / 2), round(cy - side / 2), round(cx + side / 2), round(cy + side / 2))
print("icon body", box, "side", side)

rgba = img.convert("RGBA")
rgba.putalpha(mask)
body = rgba.crop(box)

# 3. Place on Apple's grid: 824px body centered in 1024.
CANVAS, BODY = 1024, 824
body = body.resize((BODY, BODY), Image.LANCZOS)
off = (CANVAS - BODY) // 2
canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))

shadow_alpha = Image.new("L", (CANVAS, CANVAS), 0)
shadow_alpha.paste(body.getchannel("A").point(lambda v: int(v * 0.35)), (off, off + 10))
shadow = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 255))
shadow.putalpha(shadow_alpha.filter(ImageFilter.GaussianBlur(14)))
canvas.alpha_composite(shadow)
canvas.alpha_composite(body, (off, off))
canvas.save(out)
print("wrote", out, canvas.size)
