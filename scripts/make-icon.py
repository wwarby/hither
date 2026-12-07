#!/usr/bin/env python3
"""Renders Hither's icon: an ink-blue tile, a cream keycap, and an amber
arrow curling in towards it ("come hither"). Writes the app icon set and
the website images.

    python3 scripts/make-icon.py
"""
import json, math, os
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
S = 4096  # supersampled canvas; the macOS grid is 1024


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(len(a)))


def vertical_gradient(size, stops):
    w, h = size
    img = Image.new("RGBA", size)
    px = img.load()
    for y in range(h):
        t = y / (h - 1)
        for i in range(len(stops) - 1):
            (t0, c0), (t1, c1) = stops[i], stops[i + 1]
            if t0 <= t <= t1:
                c = lerp(c0, c1, (t - t0) / (t1 - t0))
                break
        for x in range(w):
            px[x, y] = c
    return img


def rounded_mask(size, box, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle(box, radius=radius, fill=255)
    return m


def arc_points(cx, cy, r, a0, a1, n=400):
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


def render():
    k = S / 1024
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    inset = 100 * k
    side = S - 2 * inset
    tile = (inset, inset, inset + side, inset + side)
    # Tile: ink blue, warming slightly at the bottom.
    grad = vertical_gradient((S // 8, S // 8), [(0, (24, 36, 66, 255)), (0.6, (31, 49, 92, 255)), (1, (54, 52, 96, 255))]).resize((S, S))
    img.paste(grad, (0, 0), rounded_mask((S, S), tile, side * 0.2237))

    # Warm glow behind the key.
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    cx, cy = S * 0.46, S * 0.56
    gd.ellipse((cx - 300 * k, cy - 260 * k, cx + 300 * k, cy + 260 * k), fill=(255, 176, 92, 90))
    glow = glow.filter(ImageFilter.GaussianBlur(120 * k))
    img.alpha_composite(Image.composite(glow, Image.new("RGBA", (S, S)), rounded_mask((S, S), tile, side * 0.2237)))

    # Keycap: a soft shadow, the skirt, then the dished top.
    kw, kh = 400 * k, 380 * k
    kx, ky = S * 0.46 - kw / 2, S * 0.585 - kh / 2
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((kx + 10 * k, ky + 40 * k, kx + kw + 10 * k, ky + kh + 50 * k), radius=70 * k, fill=(6, 10, 24, 170))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(40 * k)))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((kx, ky, kx + kw, ky + kh), radius=72 * k, fill=(214, 204, 188, 255))
    top = (kx + 34 * k, ky + 22 * k, kx + kw - 34 * k, ky + kh - 70 * k)
    topgrad = vertical_gradient((64, 64), [(0, (255, 250, 240, 255)), (1, (240, 231, 216, 255))]).resize((int(top[2] - top[0]), int(top[3] - top[1])))
    img.paste(topgrad, (int(top[0]), int(top[1])), rounded_mask(topgrad.size, (0, 0, topgrad.size[0] - 1, topgrad.size[1] - 1), 52 * k))

    # Amber arrow sweeping in from the right and curling down onto the key.
    amber = (255, 170, 76, 255)
    keycx = kx + kw / 2
    acx, acy, ar = keycx + 40 * k, ky - 40 * k, 200 * k
    width = 64 * k
    ring = Image.new("L", (S, S), 0)
    rd = ImageDraw.Draw(ring)
    ro, ri = ar + width / 2, ar - width / 2
    rd.ellipse((acx - ro, acy - ro, acx + ro, acy + ro), fill=255)
    rd.ellipse((acx - ri, acy - ri, acx + ri, acy + ri), fill=0)
    sector = Image.new("L", (S, S), 0)
    ImageDraw.Draw(sector).pieslice((acx - ro - 4, acy - ro - 4, acx + ro + 4, acy + ro + 4), start=180, end=380, fill=255)
    from PIL import ImageChops
    img.paste(Image.new("RGBA", (S, S), amber), (0, 0), ImageChops.multiply(ring, sector))
    d = ImageDraw.Draw(img)
    sx, sy = arc_points(acx, acy, ar, 20, 20, 1)[0]
    d.ellipse((sx - width / 2, sy - width / 2, sx + width / 2, sy + width / 2), fill=amber)
    # Arrowhead at the left end, pointing down onto the keycap.
    ex, ey = acx - ar, acy
    h = 130 * k
    d.polygon([(ex - h * 0.6, ey - 2 * k), (ex + h * 0.6, ey - 2 * k), (ex, ey + h)], fill=amber)
    return img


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
