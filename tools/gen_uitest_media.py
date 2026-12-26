"""Generate the placeholder art used by the iOS-Simulator screenshot loop.

Run with any Python that has Pillow (on Dan's PC: ComfyUI's python_embeded):

    python tools/gen_uitest_media.py

Writes into LanternLite/UITestMedia/ so the images are bundled with the DEBUG build and
copied into Documents/media by the `-lantern.uitest` fixture seeder. They are not real
Lantern art; they only give the simulator UI something to lay out (background, character
sprite with transparent margins, story cover).
"""
from pathlib import Path
import math

from PIL import Image, ImageDraw, ImageFilter

OUT = Path(__file__).resolve().parent.parent / "LanternLite" / "UITestMedia"
OUT.mkdir(parents=True, exist_ok=True)


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def gradient(size, stops):
    """Vertical multi-stop gradient. stops = [(pos 0..1, (r,g,b)), ...]."""
    w, h = size
    img = Image.new("RGB", (1, h))
    px = img.load()
    for y in range(h):
        t = y / max(1, h - 1)
        for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
            if p0 <= t <= p1:
                px[0, y] = lerp(c0, c1, (t - p0) / max(1e-6, p1 - p0))
                break
        else:
            px[0, y] = stops[-1][1]
    return img.resize((w, h))


def glow(img, center, radius, color, strength=1.0):
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    cx, cy = center
    steps = 26
    for i in range(steps, 0, -1):
        t = i / steps
        r = radius * t
        a = int(255 * strength * (1 - t) ** 2)
        d.ellipse([cx - r, cy - r * 0.72, cx + r, cy + r * 0.72], fill=color + (a,))
    layer = layer.filter(ImageFilter.GaussianBlur(radius * 0.12))
    return Image.alpha_composite(img.convert("RGBA"), layer)


def make_background(name, size, palette, sun):
    img = gradient(size, palette)
    img = glow(img, sun, size[0] * 0.42, (255, 190, 120), 0.85)
    img = glow(img, (size[0] * 0.18, size[1] * 0.12), size[0] * 0.3, (150, 110, 255), 0.55)
    d = ImageDraw.Draw(img, "RGBA")
    w, h = size
    # island / hills silhouette
    pts = [(0, h)]
    for i in range(0, 65):
        x = w * i / 64
        y = h * (0.66 - 0.05 * math.sin(i / 64 * math.pi * 1.4) - 0.02 * math.sin(i * 0.9))
        pts.append((x, y))
    pts.append((w, h))
    d.polygon(pts, fill=(18, 12, 34, 235))
    # water reflection
    d.rectangle([0, int(h * 0.70), w, h], fill=(14, 10, 28, 160))
    for i in range(14):
        y = h * 0.72 + i * (h * 0.02)
        rw = w * (0.10 + 0.035 * i)
        cx = w * 0.5 + math.sin(i * 1.7) * w * 0.015
        d.ellipse([cx - rw, y - 2, cx + rw, y + 2], fill=(255, 180, 110, max(0, 70 - i * 4)))
    # horizon lantern post
    d.rectangle([w * 0.72, h * 0.45, w * 0.72 + 6, h * 0.72], fill=(10, 8, 20, 255))
    img = glow(img, (w * 0.72 + 3, h * 0.44), w * 0.06, (255, 205, 130), 0.95)
    img.convert("RGB").save(OUT / name, optimize=True)


def make_character(name):
    w, h = 384, 768
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = w // 2
    # coat / body
    coat = [(cx - 92, 250), (cx + 92, 250), (cx + 118, 690), (cx - 118, 690)]
    d.polygon(coat, fill=(58, 42, 96, 255))
    d.polygon([(cx - 40, 250), (cx + 40, 250), (cx + 16, 690), (cx - 16, 690)], fill=(214, 150, 92, 255))
    # scarf / collar
    d.rounded_rectangle([cx - 80, 226, cx + 80, 292], radius=22, fill=(226, 160, 96, 255))
    # head
    d.ellipse([cx - 62, 96, cx + 62, 236], fill=(248, 214, 186, 255))
    # hair
    d.pieslice([cx - 74, 70, cx + 74, 230], 180, 360, fill=(38, 26, 62, 255))
    d.polygon([(cx - 74, 150), (cx - 96, 300), (cx - 54, 250), (cx - 46, 160)], fill=(38, 26, 62, 255))
    d.polygon([(cx + 74, 150), (cx + 96, 300), (cx + 54, 250), (cx + 46, 160)], fill=(38, 26, 62, 255))
    # eyes (simple)
    d.ellipse([cx - 30, 160, cx - 14, 176], fill=(40, 28, 58, 255))
    d.ellipse([cx + 14, 160, cx + 30, 176], fill=(40, 28, 58, 255))
    # buttons
    for i in range(3):
        y = 330 + i * 90
        d.ellipse([cx - 7, y - 7, cx + 7, y + 7], fill=(240, 190, 120, 255))
    # soft edge shadow on the alpha edge
    img = img.filter(ImageFilter.GaussianBlur(0.6))
    img.save(OUT / name, optimize=True)


if __name__ == "__main__":
    make_background("uitest_bg.png", (1280, 720),
                    [(0.0, (24, 16, 52)), (0.42, (86, 46, 110)), (0.68, (226, 132, 82)), (1.0, (22, 14, 38))],
                    (640, 420))
    make_background("uitest_cover.png", (768, 432),
                    [(0.0, (18, 14, 46)), (0.5, (64, 38, 104)), (0.8, (204, 120, 84)), (1.0, (18, 12, 32))],
                    (430, 250))
    make_character("uitest_char.png")
    for p in sorted(OUT.glob("*.png")):
        print(p.name, p.stat().st_size)
