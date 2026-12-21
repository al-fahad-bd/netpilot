"""Frames the raw README screenshots as macOS windows and builds the hero banner.

    python3 tool/screenshots/compose_readme_images.py

Input:  tool/screenshots/out/readme/*.png (from readme_shots_test.dart)
Output: docs/images/*.png
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
RAW = ROOT / "tool/screenshots/out/readme"
OUT = ROOT / "docs/images"
ICON = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png"
SF = "/System/Library/Fonts/SFNS.ttf"


def font(size, weight="Regular"):
    f = ImageFont.truetype(SF, size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def window(shot: Image.Image, dark: bool, radius=22) -> Image.Image:
    """Screenshot inside a macOS window: traffic lights, rounded corners, hairline border."""
    w, h = shot.size
    win = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    win.paste(shot.convert("RGBA"), (0, 0))
    d = ImageDraw.Draw(win)
    # Traffic lights in the transparent title bar area (the app leaves room for them).
    for i, col in enumerate([(255, 95, 87), (254, 188, 46), (40, 200, 64)]):
        cx, cy, r = 40 + i * 40, 40, 12
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=col + (255,))
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, w - 1, h - 1), radius, fill=255)
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    out.paste(win, (0, 0), mask)
    ImageDraw.Draw(out).rounded_rectangle(
        (0, 0, w - 1, h - 1), radius,
        outline=(255, 255, 255, 40) if dark else (0, 0, 0, 45), width=2)
    return out


def with_shadow(img: Image.Image, pad=90, blur=40, offset=24, alpha=150) -> Image.Image:
    w, h = img.size
    canvas = Image.new("RGBA", (w + pad * 2, h + pad * 2), (0, 0, 0, 0))
    sh = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle(
        (pad, pad + offset, pad + w, pad + h + offset), 24, fill=(0, 0, 0, alpha))
    canvas.alpha_composite(sh.filter(ImageFilter.GaussianBlur(blur)))
    canvas.alpha_composite(img, (pad, pad))
    return canvas


def backdrop(size, top, bottom) -> Image.Image:
    w, h = size
    bg = Image.new("RGBA", size)
    d = ImageDraw.Draw(bg)
    for y in range(h):
        t = y / h
        d.line([(0, y), (w, y)], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,))
    return bg


def framed(name: str, dark: bool, width=1600):
    shot = Image.open(RAW / f"{'dark' if dark else 'light'}_{name}.png")
    img = with_shadow(window(shot, dark), alpha=110 if dark else 70)
    bg = backdrop(img.size, (24, 26, 34), (14, 15, 20)) if dark else backdrop(img.size, (238, 241, 248), (225, 229, 238))
    bg.alpha_composite(img)
    return bg.resize((width, round(bg.height * width / bg.width)), Image.LANCZOS).convert("RGB")


def hero(width=1600):
    W, H = 2560, 1720
    bg = backdrop((W, H), (20, 24, 40), (10, 11, 16))
    # soft accent glow behind the title
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse((W / 2 - 700, -420, W / 2 + 700, 520), fill=(40, 110, 255, 70))
    bg.alpha_composite(glow.filter(ImageFilter.GaussianBlur(160)))

    icon = Image.open(ICON).convert("RGBA").resize((200, 200), Image.LANCZOS)
    title_f, tag_f = font(118, "Bold"), font(46, "Regular")
    d = ImageDraw.Draw(bg)
    title, tag = "NetPilot", "See and control every device on your Mac's hotspot."
    tw = d.textlength(title, font=title_f)
    gap = 36
    x0 = (W - (200 + gap + tw)) / 2
    bg.alpha_composite(icon, (int(x0), 110))
    d.text((x0 + 200 + gap, 210), title, font=title_f, fill=(245, 246, 250), anchor="lm")
    d.text((W / 2, 395), tag, font=tag_f, fill=(170, 176, 192), anchor="mm")

    shot = Image.open(RAW / "dark_dashboard.png")
    win = with_shadow(window(shot, True).resize((2080, round(shot.height * 2080 / shot.width)), Image.LANCZOS),
                      pad=80, blur=50, offset=30, alpha=170)
    bg.alpha_composite(win, ((W - win.width) // 2, 470))
    # fade the bottom of the window into the backdrop
    fade = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    fd = ImageDraw.Draw(fade)
    for y in range(H - 420, H):
        a = int(255 * ((y - (H - 420)) / 420) ** 1.6)
        fd.line([(0, y), (W, y)], fill=(10, 11, 16, a))
    bg.alpha_composite(fade)
    return bg.resize((width, round(H * width / W)), Image.LANCZOS).convert("RGB")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    hero().save(OUT / "hero.png", optimize=True)
    # Three light, two dark; the README grid alternates them.
    for name, out in [("devices", "devices"), ("traffic_analytics", "analytics"),
                      ("dashboard", "dashboard-light")]:
        framed(name, dark=False).save(OUT / f"{out}.png", optimize=True)
    for name, out in [("bandwidth_control", "bandwidth"), ("schedules", "schedules")]:
        framed(name, dark=True).save(OUT / f"{out}.png", optimize=True)
    for p in sorted(OUT.glob("*.png")):
        print(f"{p.name}: {p.stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()
