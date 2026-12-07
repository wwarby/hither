#!/usr/bin/env python3
"""Renders the background of Hither's disk image window in the Studio style:
a soft white-to-blue wash, a blue arrow from Hither (left) to the
Applications shortcut (right), and a line saying what to do. The standard
drag-to-Applications layout, as Gloaming and SpectraSpace use.

Writes scripts/dmg/background.png (660x400) and background@2x.png;
release.sh joins them into one HiDPI TIFF with tiffutil. The window size and
icon positions must match release.sh (WINDOW, APP_AT, APPS_AT).

Needs Pillow, numpy and the Inter typeface (or set HITHER_DMG_FONT_DIR).

    python3 scripts/make-dmg-background.py
"""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
W, H = 660, 400
APP_AT, APPS_AT = (180, 180), (480, 180)   # icon centres, in points
FONT_DIR = os.environ.get("HITHER_DMG_FONT_DIR", "/usr/share/fonts/opentype/inter")
TAIL, HEAD = np.array((70, 205, 255), np.float32), np.array((36, 98, 255), np.float32)


def font(name, size):
    for candidate in (os.path.join(FONT_DIR, name), os.path.expanduser(f"~/Library/Fonts/{name}"), f"/Library/Fonts/{name}"):
        if os.path.exists(candidate):
            return ImageFont.truetype(candidate, size)
    raise SystemExit(f"Can't find the font {name}; install Inter or set HITHER_DMG_FONT_DIR")


def wash(w, h):
    y = np.linspace(0, 1, h, dtype=np.float32)[:, None, None]
    x = np.linspace(0, 1, w, dtype=np.float32)[None, :, None]
    img = np.array((255, 255, 255), np.float32) * (1 - y) + np.array((226, 235, 252), np.float32) * y + 0 * x
    for cx, cy, r, col, a in ((0.1, 1.05, 0.55, (150, 220, 255), 0.55), (0.92, 1.1, 0.6, (170, 180, 255), 0.5)):
        d = np.clip(1 - np.sqrt(((x - cx) * w / h) ** 2 + (y - cy) ** 2) / r, 0, 1) ** 2 * a
        img = img * (1 - d) + np.array(col, np.float32) * d
    # Pale halos behind the two icons.
    for (px, py) in (APP_AT, APPS_AT):
        d = np.clip(1 - np.sqrt(((x - px / W) * w / h) ** 2 + (y - py / H) ** 2) / 0.24, 0, 1) ** 2 * 0.85
        img = img * (1 - d) + 255 * d
    return img


def arrow(w, h, s):
    """A gently arched arrow, sky to blue, between the two icons."""
    m = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(m)
    x0, x1, y = (APP_AT[0] + 90) * s, (APPS_AT[0] - 92) * s, APP_AT[1] * s
    lift = 24 * s

    def at(t):
        return x0 + (x1 - x0) * t, y - lift * 4 * t * (1 - t)

    head_len, head_w = 20 * s, 13 * s
    # Stop the stroke where the head starts.
    ts = np.linspace(0, 1, 400)
    end = next(t for t in ts if x1 - at(t)[0] <= head_len * 0.8)
    r = 4 * s
    for t in np.linspace(0, end, 300):
        px, py = at(t)
        d.ellipse([px - r, py - r, px + r, py + r], fill=255)
    bx, by = at(end)
    dx, dy = x1 - bx, at(1)[1] - by
    n = (dx * dx + dy * dy) ** 0.5
    ux, uy = dx / n, dy / n
    tip = (bx + ux * head_len, by + uy * head_len)
    d.polygon([tip, (bx - uy * head_w - ux * 2 * s, by + ux * head_w - uy * 2 * s),
               (bx + uy * head_w - ux * 2 * s, by - ux * head_w - uy * 2 * s)], fill=255)
    m = m.filter(ImageFilter.GaussianBlur(s * 0.6))
    cover = np.asarray(m, np.float32) / 255
    t = np.clip((np.arange(w, dtype=np.float32) - x0) / (tip[0] - x0), 0, 1)[None, :, None]
    colour = TAIL * (1 - t) + HEAD * t
    return cover, colour


def render(scale):
    w, h = W * scale, H * scale
    img = wash(w, h)
    cover, colour = arrow(w, h, scale)
    a = cover[..., None]
    img = img * (1 - a) + colour * a
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")
    draw = ImageDraw.Draw(im)
    s = scale
    title = "Drag Hither to Applications"
    f1 = font("InterDisplay-SemiBold.otf", 21 * s)
    draw.text(((w - draw.textlength(title, font=f1)) / 2, 292 * s), title, font=f1, fill=(29, 29, 31))
    sub = "Then open it from Applications. It lives in your menu bar."
    f2 = font("Inter-Regular.otf", 13 * s)
    draw.text(((w - draw.textlength(sub, font=f2)) / 2, 326 * s), sub, font=f2, fill=(110, 110, 115))
    return im


def main():
    out = os.path.join(ROOT, "scripts/dmg")
    os.makedirs(out, exist_ok=True)
    render(1).save(os.path.join(out, "background.png"))
    render(2).save(os.path.join(out, "background@2x.png"))
    print("wrote scripts/dmg/background.png and background@2x.png")


if __name__ == "__main__":
    main()
