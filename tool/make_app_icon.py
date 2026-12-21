"""Generates the Mac Hotspot Manager app icon at 1024 px and all macOS sizes."""
import math
import sys
from PIL import Image, ImageDraw, ImageFilter

OUT = sys.argv[1]
S = 4096            # supersampled canvas (4x of 1024)
k = S / 1024

def px(v): return int(round(v * k))

canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))

# --- macOS icon grid: 824 px body centred in 1024, continuous-corner radius ~185
body = (px(100), px(100), px(924), px(924))
radius = px(185)

# soft drop shadow
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(shadow).rounded_rectangle(
    (body[0], body[1] + px(12), body[2], body[3] + px(12)), radius, fill=(0, 0, 0, 110))
shadow = shadow.filter(ImageFilter.GaussianBlur(px(18)))
canvas.alpha_composite(shadow)

# diagonal gradient: sky blue -> indigo
top, bottom = (56, 152, 255), (76, 56, 214)
grad = Image.new("RGBA", (S, S))
gd = ImageDraw.Draw(grad)
for y in range(0, S, 4):
    t = y / S
    c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    gd.rectangle((0, y, S, y + 4), fill=c + (255,))
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle(body, radius, fill=255)
canvas.paste(grad, (0, 0), mask)

# subtle top highlight
hl = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(hl).ellipse((px(-80), px(-560), px(1104), px(420)), fill=(255, 255, 255, 30))
hl = hl.filter(ImageFilter.GaussianBlur(px(60)))
hl_mask = Image.new("L", (S, S), 0)
hl_mask.paste(mask)
canvas.paste(Image.alpha_composite(Image.new("RGBA", (S, S), (0, 0, 0, 0)), hl), (0, 0),
             Image.composite(hl.split()[3], Image.new("L", (S, S), 0), mask))

d = ImageDraw.Draw(canvas)
white = (255, 255, 255, 255)
soft = (150, 150, 236, 255)

# --- hotspot: centre node + two pairs of broadcast arcs
cx, cy = px(512), px(395)
node = px(44)
d.ellipse((cx - node, cy - node, cx + node, cy + node), fill=white)
for r, w, col in ((px(118), px(38), white), (px(205), px(38), white)):
    box = (cx - r, cy - r, cx + r, cy + r)
    d.arc(box, start=-50, end=50, fill=col, width=w)      # right waves
    d.arc(box, start=130, end=230, fill=col, width=w)     # left waves
# round the arc ends
def cap(r, ang, w):
    a = math.radians(ang)
    x, y = cx + (r - w / 2) * math.cos(a), cy + (r - w / 2) * math.sin(a)
    d.ellipse((x - w / 2, y - w / 2, x + w / 2, y + w / 2), fill=white)
for r in (px(118), px(205)):
    for ang in (-50, 50, 130, 230):
        cap(r, ang, px(38))

# --- bandwidth gauge underneath
gx, gy, gr = px(512), px(805), px(175)
gbox = (gx - gr, gy - gr, gx + gr, gy + gr)
d.arc(gbox, start=200, end=340, fill=soft, width=px(32))   # track
d.arc(gbox, start=200, end=290, fill=white, width=px(32))  # filled portion (the limit)
for ang, col in ((200, white), (290, white), (340, soft)):
    a = math.radians(ang)
    rr = gr - px(16)
    x, y = gx + rr * math.cos(a), gy + rr * math.sin(a)
    d.ellipse((x - px(16), y - px(16), x + px(16), y + px(16)), fill=col)
# needle pointing at the limit
a = math.radians(290)
nx, ny = gx + px(105) * math.cos(a), gy + px(105) * math.sin(a)
d.line((gx, gy, nx, ny), fill=white, width=px(24))
d.ellipse((nx - px(13), ny - px(13), nx + px(13), ny + px(13)), fill=white)
d.ellipse((gx - px(28), gy - px(28), gx + px(28), gy + px(28)), fill=white)

# keep everything inside the rounded body
final = Image.new("RGBA", (S, S), (0, 0, 0, 0))
final.alpha_composite(shadow)
clipped = Image.new("RGBA", (S, S), (0, 0, 0, 0))
clipped.paste(canvas, (0, 0), mask)
final.alpha_composite(clipped)

master = final.resize((1024, 1024), Image.LANCZOS)
for size in (1024, 512, 256, 128, 64, 32, 16):
    master.resize((size, size), Image.LANCZOS).save(f"{OUT}/app_icon_{size}.png")
print("ok")
