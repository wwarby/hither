#!/usr/bin/env python3
"""Renders Hither's icon in its "Studio" style: clean and Apple-native. A
white keycap like a Magic Keyboard key sits on a pale, cool tile, and a
bright blue arrow arcs over and lands on it ("come hither").

Writes the app icon set and the website's icon images. Needs Pillow and
numpy.

    python3 scripts/make-icon.py
"""
import json, os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
S = 2048           # supersampled canvas
K = S / 1024       # macOS icon grid is 1024

ARROW_TAIL = np.array((70, 205, 255), np.float32)   # sky
ARROW_HEAD = np.array((36, 98, 255), np.float32)    # Hither blue


def write_web_icons(big, docs):
    """Favicons and the touch icon fill their square: the macOS grid's
    margin and shadow would make them tiny in a browser tab. Favicons keep
    the rounded, transparent corners; the touch icon is square and opaque
    because iOS rounds it itself."""
    w = big.width
    tile = big.crop((round(w * 100 / 1024), round(w * 100 / 1024),
                     round(w * 924 / 1024), round(w * 924 / 1024)))
    for px in (48, 96, 192):
        tile.resize((px, px), Image.LANCZOS).save(os.path.join(docs, f"img/favicon-{px}.png"))
    tile.resize((48, 48), Image.LANCZOS).save(os.path.join(docs, "favicon.ico"), sizes=[(16, 16), (32, 32), (48, 48)])
    edge = tile.getpixel((tile.width // 2, round(tile.height * 0.04)))
    opaque = Image.new("RGBA", tile.size, edge[:3] + (255,))
    opaque.alpha_composite(tile)
    opaque.convert("RGB").resize((180, 180), Image.LANCZOS).save(os.path.join(docs, "apple-touch-icon.png"))


def u(v):
    return v * K


def mask():
    return Image.new("L", (S, S), 0)


def rrect(box, radius):
    m = mask()
    ImageDraw.Draw(m).rounded_rectangle([u(v) for v in box], radius=u(radius), fill=255)
    return m


def arr(img):
    return np.asarray(img, np.float32) / 255


def vgrad(top, bottom, y0=0, y1=1024):
    """Vertical gradient between two RGB colours over grid rows y0..y1."""
    t = np.clip((np.arange(S, dtype=np.float32) / K - y0) / (y1 - y0), 0, 1)[:, None, None]
    g = np.array(top, np.float32) * (1 - t) + np.array(bottom, np.float32) * t
    return np.broadcast_to(g, (S, S, 3)).copy()


def over(base, colour, alpha):
    a = alpha[..., None]
    return base * (1 - a) + np.asarray(colour, np.float32) * a


def soft(m, blur, strength=1.0, dy=0):
    a = arr(m.filter(ImageFilter.GaussianBlur(u(blur)))) * strength
    return np.roll(a, int(u(dy)), axis=0)


def cubic(p, t):
    p0, p1, p2, p3 = p
    return tuple((1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t ** 2 * c + t ** 3 * d
                 for a, b, c, d in zip(p0, p1, p2, p3))


def arrow():
    """The arc's coverage, and its colour: sky at the tail, blue at the head."""
    path = ((236, 712), (214, 262), (540, 176), (540, 352))
    width, steps = 62, 900
    pts = [cubic(path, i / steps) for i in range(steps + 1)]
    m = mask()
    d = ImageDraw.Draw(m)
    r = u(width / 2)
    for x, y in pts:
        d.ellipse([u(x) - r, u(y) - r, u(x) + r, u(y) + r], fill=255)
    # Head: a rounded triangle pointing straight down onto the key.
    tri = mask()
    hx, hy = 540, 338
    ImageDraw.Draw(tri).polygon([(u(hx - 100), u(hy)), (u(hx + 100), u(hy)), (u(hx), u(hy + 142))], fill=255)
    tri = tri.filter(ImageFilter.GaussianBlur(u(9))).point(lambda v: 255 if v > 128 else 0)
    stroke = Image.fromarray(np.maximum(np.asarray(m), np.asarray(tri)))
    cover = arr(stroke.filter(ImageFilter.GaussianBlur(K * 0.7)))
    # Colour each pixel by the nearest point along the arc.
    ys, xs = np.mgrid[0:S, 0:S].astype(np.float32) / K
    t = np.zeros((S, S), np.float32)
    best = np.full((S, S), np.inf, np.float32)
    for i in range(0, steps + 1, 15):
        x, y = pts[i]
        dist = (xs - x) ** 2 + (ys - y) ** 2
        closer = dist < best
        best[closer] = dist[closer]
        t[closer] = i / steps
    t = np.clip(t * 1.15, 0, 1)[..., None]
    return cover, ARROW_TAIL * (1 - t) + ARROW_HEAD * t


def render():
    tile = rrect((100, 100, 924, 924), 186)
    img = vgrad((253, 253, 255), (220, 228, 240), 100, 924)

    # Keycap: shadows, then the body, then the slightly dished top.
    key_box = (330, 404, 734, 808)
    key = rrect(key_box, 88)
    img = over(img, (60, 80, 120), soft(key, 34, 0.30, dy=34))
    img = over(img, (40, 55, 90), soft(key, 8, 0.22, dy=8))
    img = over(img, vgrad((255, 255, 255), (224, 228, 237), key_box[1], key_box[3]), arr(key.filter(ImageFilter.GaussianBlur(K * 0.6))))
    top_box = (364, 428, 700, 754)
    top = rrect(top_box, 64)
    img = over(img, (175, 186, 208), soft(top, 5, 0.25, dy=-3))
    img = over(img, vgrad((244, 246, 250), (255, 255, 255), top_box[1], top_box[3]), arr(top.filter(ImageFilter.GaussianBlur(K * 0.8))))

    # Arrow, with a blue-tinted shadow that falls on the key.
    cover, colour = arrow()
    cover_img = Image.fromarray((cover * 255).astype(np.uint8))
    img = over(img, (30, 80, 220), soft(cover_img, 14, 0.26, dy=14))
    img = over(img, colour, cover)

    rgb = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sh = Image.new("RGBA", (S, S), (20, 30, 50, 0))
    sh.putalpha(Image.fromarray((soft(tile, 18, 0.32, dy=14) * 255).astype(np.uint8)))
    canvas.alpha_composite(sh)
    face = rgb.convert("RGBA")
    face.putalpha(tile)
    canvas.alpha_composite(face)
    # Hairline edge, as macOS icons have.
    edge = arr(tile) - arr(tile.filter(ImageFilter.MinFilter(3)))
    ring = Image.new("RGBA", (S, S), (150, 160, 180, 0))
    ring.putalpha(Image.fromarray((edge * 90).astype(np.uint8)))
    canvas.alpha_composite(ring)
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
    write_web_icons(big, docs)
    print("wrote icons")


if __name__ == "__main__":
    main()
