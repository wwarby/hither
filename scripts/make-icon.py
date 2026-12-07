#!/usr/bin/env python3
"""Renders Hither's icon in its risograph style: two inks, riso blue and
fluorescent pink, printed on warm paper. A blue keycap with a halftone face
and a pink dotted hop landing in it ("come hither"). Where the inks
overlap they multiply to purple, the pink plate is a touch out of register,
and both inks carry a little grain, as a real riso print does.

Writes the app icon set and the website's icon images.

    python3 scripts/make-icon.py
"""
import json, math, os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
S = 2048           # supersampled canvas
K = S / 1024       # macOS icon grid is 1024

PAPER = (246, 238, 224)
BLUE = (34, 78, 224)      # riso "medium blue"
PINK = (255, 72, 150)     # riso "fluorescent pink"

rng = np.random.default_rng(7)


def u(v):
    return v * K


def mask():
    return Image.new("L", (S, S), 0)


def grain(strength, blur):
    """Ink density that wanders a little, like a riso drum."""
    n = rng.random((S, S)).astype(np.float32)
    img = Image.fromarray((n * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(blur))
    n = np.asarray(img, dtype=np.float32) / 255
    n = (n - n.mean()) / (n.std() + 1e-6)
    return np.clip(1 - strength + strength * (0.5 + 0.25 * n), 0, 1)


def halftone(box, radius, angle=math.radians(22), pitch=26):
    """Dots on a rotated grid, getting bigger towards the bottom of box."""
    m = mask()
    d = ImageDraw.Draw(m)
    x0, y0, x1, y1 = [u(v) for v in box]
    p = u(pitch)
    ca, sa = math.cos(angle), math.sin(angle)
    span = int((x1 - x0 + y1 - y0) / p) + 4
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    for i in range(-span, span):
        for j in range(-span, span):
            x = cx + (i * ca - j * sa) * p
            y = cy + (i * sa + j * ca) * p
            if not (x0 - p < x < x1 + p and y0 - p < y < y1 + p):
                continue
            t = min(max((y - y0) / (y1 - y0), 0), 1)
            r = p * (0.16 + 0.30 * t)
            d.ellipse([x - r, y - r, x + r, y + r], fill=255)
    clip = mask()
    ImageDraw.Draw(clip).rounded_rectangle(box_px(box), radius=u(radius), fill=255)
    return Image.fromarray(np.minimum(np.asarray(m), np.asarray(clip)))


def box_px(box):
    return [u(v) for v in box]


def blue_plate():
    m = mask()
    d = ImageDraw.Draw(m)
    # Keycap: the solid skirt, then a knocked-out face with halftone dots.
    d.rounded_rectangle(box_px((372, 432, 812, 852)), radius=u(78), fill=255)
    face = (420, 452, 764, 760)
    d.rounded_rectangle(box_px(face), radius=u(54), fill=0)
    return Image.fromarray(np.maximum(np.asarray(m), np.asarray(halftone(face, 54))))


def bezier(p0, p1, p2, p3, t):
    return tuple((1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t ** 2 * c + t ** 3 * e
                 for a, b, c, e in zip(p0, p1, p2, p3))


def pink_plate():
    """A dotted hop from the far side of the tile, landing in the key."""
    m = mask()
    d = ImageDraw.Draw(m)
    p0, p1, p2, p3 = (226, 690), (210, 150), (592, 130), (592, 505)
    # Arc length table, so the dots are evenly spaced.
    ts = np.linspace(0, 1, 2000)
    pts = [bezier(p0, p1, p2, p3, t) for t in ts]
    lens = np.concatenate([[0], np.cumsum([math.dist(pts[i], pts[i + 1]) for i in range(len(pts) - 1)])])
    total = lens[-1]
    # A trail of dots that grow as they near the key, like a ball's path.
    n, stop = 7, 240
    for i in range(n):
        sd = (total - stop) * i / (n - 1)
        x, y = pts[int(np.searchsorted(lens, sd))]
        r = u(19 + 17 * i / (n - 1))
        d.ellipse([u(x) - r, u(y) - r, u(x) + r, u(y) + r], fill=255)
    # Arrowhead along the final tangent.
    tip = pts[-1]
    back = pts[int(np.searchsorted(lens, total - 40))]
    ang = math.atan2(tip[1] - back[1], tip[0] - back[0])
    L, W = 140, 96
    bx, by = tip[0] - L * math.cos(ang), tip[1] - L * math.sin(ang)
    nx, ny = -math.sin(ang), math.cos(ang)
    tipx, tipy = tip[0] + 20 * math.cos(ang), tip[1] + 20 * math.sin(ang)
    d.polygon([(u(tipx), u(tipy)), (u(bx + nx * W), u(by + ny * W)), (u(bx - nx * W), u(by - ny * W))], fill=255)
    return m


def tile_mask():
    m = mask()
    ImageDraw.Draw(m).rounded_rectangle(box_px((100, 100, 924, 924)), radius=u(186), fill=255)
    return m


def render():
    paper = np.empty((S, S, 3), np.float32)
    paper[:] = PAPER
    # Paper fibres: faint speckle.
    paper *= (0.985 + 0.03 * grain(1, 0.6))[..., None]
    out = paper / 255
    shift = (int(u(7)), int(u(-5)))  # pink plate out of register
    for plate, ink, offset in ((blue_plate(), BLUE, (0, 0)), (pink_plate(), PINK, shift)):
        a = np.asarray(plate.filter(ImageFilter.GaussianBlur(K * 0.8)), np.float32) / 255
        a = np.roll(a, offset, axis=(1, 0))
        a *= grain(0.22, K * 1.2) * 0.96
        inkf = np.array(ink, np.float32) / 255
        out *= 1 - a[..., None] * (1 - inkf)
    rgb = Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8), "RGB")

    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow = Image.new("RGBA", (S, S), (20, 20, 40, 0))
    sm = tile_mask().filter(ImageFilter.GaussianBlur(u(14)))
    sm = Image.fromarray((np.asarray(sm, np.float32) * 0.35).astype(np.uint8))
    shadow.putalpha(sm)
    canvas.alpha_composite(shadow, (0, int(u(12))))
    tile = rgb.convert("RGBA")
    tile.putalpha(tile_mask())
    canvas.alpha_composite(tile)
    return canvas


def main():
    big = render().resize((1024, 1024), Image.LANCZOS)
    iconset = os.path.join(ROOT, "App/Assets.xcassets/AppIcon.appiconset")
    images = []
    for pt in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
            big.resize((pt * scale, pt * scale), Image.LANCZOS).save(os.path.join(iconset, name))
            images.append({"idiom": "mac", "size": f"{pt}x{pt}", "scale": f"{scale}x", "filename": name})
    with open(os.path.join(iconset, "Contents.json"), "w") as f:
        json.dump({"images": images, "info": {"version": 1, "author": "xcode"}}, f, indent=2, sort_keys=True)
    docs = os.path.join(ROOT, "docs")
    os.makedirs(os.path.join(docs, "img"), exist_ok=True)
    big.resize((512, 512), Image.LANCZOS).save(os.path.join(docs, "img/icon.png"))
    big.resize((512, 512), Image.LANCZOS).save(os.path.join(docs, "img/icon.webp"), quality=90)
    big.resize((180, 180), Image.LANCZOS).save(os.path.join(docs, "apple-touch-icon.png"))
    big.save(os.path.join(docs, "favicon.ico"), sizes=[(48, 48), (96, 96)])
    print("wrote icons")


if __name__ == "__main__":
    main()
