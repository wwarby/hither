#!/usr/bin/env python3
"""Renders the background of Hither's disk image window, in the Studio style:
a soft white-to-blue wash, a glow where the Hither icon sits, and a line
telling you what to do. There's no Applications shortcut, because Hither
installs itself when it's opened.

Writes scripts/dmg/background.png (660x400) and background@2x.png;
release.sh joins them into one HiDPI TIFF with tiffutil. The window size
and icon position here must match release.sh (WINDOW, ICON_AT).

Needs Pillow, numpy and the Inter typeface (or set HITHER_DMG_FONT_DIR).

    python3 scripts/make-dmg-background.py
"""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
W, H = 660, 400
ICON_AT = (330, 168)          # centre of the 128 pt icon in the window
FONT_DIR = os.environ.get("HITHER_DMG_FONT_DIR", "/usr/share/fonts/opentype/inter")


def font(name, size):
    for candidate in (os.path.join(FONT_DIR, name), os.path.expanduser(f"~/Library/Fonts/{name}"), f"/Library/Fonts/{name}"):
        if os.path.exists(candidate):
            return ImageFont.truetype(candidate, size)
    raise SystemExit(f"Can't find the font {name}; install Inter or set HITHER_DMG_FONT_DIR")


def render(scale):
    w, h = W * scale, H * scale
    y = np.linspace(0, 1, h, dtype=np.float32)[:, None, None]
    x = np.linspace(0, 1, w, dtype=np.float32)[None, :, None]
    top, bottom = np.array((255, 255, 255), np.float32), np.array((226, 235, 252), np.float32)
    img = top * (1 - y) + bottom * y + 0 * x
    # Soft blue glows in the corners, like the website's wallpaper.
    for (cx, cy, r, col, a) in ((0.12, 1.05, 0.55, (150, 220, 255), 0.55), (0.92, 1.1, 0.6, (170, 180, 255), 0.5)):
        d = np.sqrt(((x - cx) * w / h) ** 2 + (y - cy) ** 2) / r
        img = img * (1 - np.clip(1 - d, 0, 1) ** 2 * a) + np.array(col, np.float32) * np.clip(1 - d, 0, 1) ** 2 * a
    # A pale halo behind the icon.
    ix, iy = ICON_AT[0] / W, ICON_AT[1] / H
    d = np.sqrt(((x - ix) * w / h) ** 2 + (y - iy) ** 2) / 0.32
    img = img * (1 - np.clip(1 - d, 0, 1) ** 2 * 0.9) + 255 * np.clip(1 - d, 0, 1) ** 2 * 0.9
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")

    draw = ImageDraw.Draw(im)
    s = scale
    title = "Double-click Hither to install"
    f1 = font("InterDisplay-SemiBold.otf", 21 * s)
    tw = draw.textlength(title, font=f1)
    draw.text(((w - tw) / 2, 278 * s), title, font=f1, fill=(29, 29, 31))
    sub = "It moves itself into your Library and appears in the menu bar."
    f2 = font("Inter-Regular.otf", 13 * s)
    sw = draw.textlength(sub, font=f2)
    draw.text(((w - sw) / 2, 312 * s), sub, font=f2, fill=(110, 110, 115))
    sub2 = "There's nothing to drag to Applications."
    sw2 = draw.textlength(sub2, font=f2)
    draw.text(((w - sw2) / 2, 331 * s), sub2, font=f2, fill=(110, 110, 115))
    return im


def main():
    out = os.path.join(ROOT, "scripts/dmg")
    os.makedirs(out, exist_ok=True)
    render(1).save(os.path.join(out, "background.png"))
    render(2).save(os.path.join(out, "background@2x.png"))
    print("wrote scripts/dmg/background.png and background@2x.png")


if __name__ == "__main__":
    main()
