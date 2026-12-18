#!/usr/bin/env python3
"""Render the background for the Thoughts installer DMG window.

Writes background.png (1x) and background@2x.png into the directory given as the
first argument. The layout matches scripts/release-mac.sh: 660x420 of window content with
the app icon centred at (180, 222) and the Applications link at (480, 222), 104pt icons.

    python3 DesignSources/dmg_background.py build/dmg
"""

import math
import random
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

W, H = 660, 420
APP_X, LINK_X, ICON_Y = 180, 480, 222
ICON_SIZE = 104
WELL_W, WELL_H = 152, 184  # tall enough to hold the icon and its Finder label
FONT = "/System/Library/Fonts/SFNS.ttf"

INK = (24, 25, 29)
BASE = (252, 250, 248)

# Colours lifted from the app icon's mesh gradient, kept soft so icon labels stay legible.
BLOBS = [
    # (x, y, radius, colour, opacity) in 1x points
    (640, 40, 260, (250, 196, 160), 0.55),   # peach, top right
    (700, 300, 230, (244, 132, 82), 0.28),   # orange, right edge
    (520, 470, 260, (236, 140, 178), 0.30),  # pink, bottom right
    (190, 500, 280, (140, 118, 236), 0.34),  # violet, bottom left
    (-40, 330, 220, (226, 206, 246), 0.55),  # lilac, left edge
    (60, -40, 240, (255, 255, 255), 0.90),   # highlight, top left
]


def font(size, weight):
    f = ImageFont.truetype(FONT, size)
    f.set_variation_by_name(weight)
    return f


def mesh(scale):
    w, h = W * scale, H * scale
    img = Image.new("RGB", (w, h), BASE)
    for x, y, r, colour, alpha in BLOBS:
        layer = Image.new("RGB", (w, h), colour)
        mask = Image.new("L", (w, h), 0)
        d = ImageDraw.Draw(mask)
        cx, cy, rr = x * scale, y * scale, r * scale
        d.ellipse((cx - rr, cy - rr, cx + rr, cy + rr), fill=int(255 * alpha))
        mask = mask.filter(ImageFilter.GaussianBlur(rr * 0.55))
        img = Image.composite(layer, img, mask)
    return img


def grain(img, scale, amount=5):
    """Fine monochrome noise so the gradient doesn't band on wide-gamut displays."""
    rnd = random.Random(7)
    w, h = img.size
    noise = Image.frombytes("L", (w, h), bytes(rnd.randint(128 - amount, 128 + amount) for _ in range(w * h)))
    return Image.blend(img, ImageChops.overlay(img, noise.convert("RGB")), 0.6)


def glass_well(img, cx, cy, scale):
    """A frosted card that sits behind each icon and its label."""
    x0 = (cx - WELL_W / 2) * scale
    y0 = (cy - ICON_SIZE / 2 - 24) * scale
    box = (int(x0), int(y0), int(x0 + WELL_W * scale), int(y0 + WELL_H * scale))
    radius = int(30 * scale)

    shadow = Image.new("L", img.size, 0)
    ImageDraw.Draw(shadow).rounded_rectangle(
        (box[0], box[1] + 10 * scale, box[2], box[3] + 10 * scale), radius, fill=46
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(18 * scale))
    img = Image.composite(Image.new("RGB", img.size, (92, 72, 120)), img, shadow)

    frost = img.crop(box).filter(ImageFilter.GaussianBlur(10 * scale))
    frost = Image.blend(frost, Image.new("RGB", frost.size, (255, 255, 255)), 0.55)
    mask = Image.new("L", frost.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, frost.size[0] - 1, frost.size[1] - 1), radius, fill=255)
    img.paste(frost, box[:2], mask)

    d = ImageDraw.Draw(img, "RGBA")
    d.rounded_rectangle(box, radius, outline=(255, 255, 255, 230), width=max(1, int(1.5 * scale)))
    inner = (box[0] + scale, box[1] + scale, box[2] - scale, box[3] - scale)
    d.rounded_rectangle(inner, radius - scale, outline=(120, 100, 150, 28), width=max(1, scale))
    return img


def arrow(img, scale):
    """A gently arched, gradient-stroked arrow from the app to Applications."""
    w, h = img.size
    x0, x1 = (APP_X + WELL_W / 2 + 16) * scale, (LINK_X - WELL_W / 2 - 16) * scale
    y = ICON_Y * scale
    lift = 22 * scale
    steps = 400
    pts = []
    for i in range(steps + 1):
        t = i / steps
        x = x0 + (x1 - x0) * t
        pts.append((x, y - lift * math.sin(math.pi * t)))

    c0, c1 = (140, 118, 236), (244, 132, 82)
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    width = int(3 * scale)
    dash, gap = 9 * scale, 7 * scale
    run = 0.0
    for (ax, ay), (bx, by) in zip(pts, pts[1:]):
        seg = math.hypot(bx - ax, by - ay)
        on = (run % (dash + gap)) < dash
        run += seg
        if not on:
            continue
        t = (ax - x0) / (x1 - x0)
        col = tuple(int(c0[k] + (c1[k] - c0[k]) * t) for k in range(3)) + (255,)
        d.line((ax, ay, bx, by), fill=col, width=width)

    # Chevron head, aligned to the curve's end tangent.
    (ax, ay), (bx, by) = pts[-6], pts[-1]
    ang = math.atan2(by - ay, bx - ax)
    L = 12 * scale
    for da in (math.radians(150), math.radians(-150)):
        hx, hy = bx + L * math.cos(ang + da), by + L * math.sin(ang + da)
        d.line((bx, by, hx, hy), fill=c1 + (255,), width=width)
    r = width / 2
    d.ellipse((bx - r, by - r, bx + r, by + r), fill=c1 + (255,))

    layer = layer.filter(ImageFilter.GaussianBlur(0.35 * scale))
    img = img.convert("RGBA")
    img.alpha_composite(layer)
    return img.convert("RGB")


def text(img, scale):
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    title = font(24 * scale, "Semibold")
    sub = font(13 * scale, "Regular")
    foot = font(11 * scale, "Medium")

    def centred(s, f, y, fill):
        tw = d.textlength(s, font=f)
        d.text(((W * scale - tw) / 2, y * scale), s, font=f, fill=fill)

    centred("Install Thoughts", title, 44, INK + (255,))
    centred("Drag the app into your Applications folder.", sub, 80, INK + (150,))
    centred("Then open it from Launchpad or Spotlight.", foot, 378, INK + (110,))
    img = img.convert("RGBA")
    img.alpha_composite(layer)
    return img.convert("RGB")


def render(scale):
    img = mesh(scale)
    img = grain(img, scale)
    img = glass_well(img, APP_X, ICON_Y, scale)
    img = glass_well(img, LINK_X, ICON_Y, scale)
    img = arrow(img, scale)
    return text(img, scale)


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "build/dmg")
    out.mkdir(parents=True, exist_ok=True)
    render(1).save(out / "background.png", dpi=(72, 72))
    render(2).save(out / "background@2x.png", dpi=(144, 144))
    print(out / "background.png")


if __name__ == "__main__":
    main()
