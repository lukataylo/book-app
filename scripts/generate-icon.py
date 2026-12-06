#!/usr/bin/env python3
"""Generate the Shortleaf app icon — light, dark, and tinted variants.

A single leaf whose veins are lines of text that get shorter toward the
tip: a book, condensed. Amber on warm cream, matching Theme.Palette.
One 1024x1024 master PNG per appearance; Xcode derives the other sizes.

Run:  python3 scripts/generate-icon.py
"""
from PIL import Image, ImageDraw, ImageFilter, ImageChops
from pathlib import Path
import math

SIZE = 1024
SS = 4                      # supersampling factor
N = SIZE * SS
OUT = Path(__file__).parent.parent / "BookApp" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"

CREAM_TOP, CREAM_BOT = (252, 247, 237), (236, 223, 200)
AMBER_TOP, AMBER_BOT = (222, 96, 28), (150, 44, 10)     # around Theme.Palette.accent (194, 65, 12)
NIGHT_TOP, NIGHT_BOT = (38, 32, 28), (16, 13, 11)
GLOW_TOP, GLOW_BOT = (255, 150, 70), (214, 84, 22)


def vertical_gradient(top, bottom):
    strip = Image.new("RGB", (1, N))
    px = strip.load()
    for y in range(N):
        t = y / (N - 1)
        px[0, y] = tuple(round(a + (b - a) * t) for a, b in zip(top, bottom))
    return strip.resize((N, N))


def leaf_mask():
    """Teardrop leaf (round base, pointed tip, short stem) with veins cut
    out. The veins on the right are level, like lines of text that get
    shorter toward the tip; the left side stays solid."""
    cx, cy = N / 2, N * 0.49
    half_h, half_w = 0.37 * N, 0.27 * N

    def edge(t):            # t: 0 at the tip, pi at the base
        return half_w * math.sin(t) * math.sin(t / 2) ** 1.35, -half_h * math.cos(t)

    steps = 400
    right = [edge(math.pi * k / steps) for k in range(steps + 1)]
    outline = [(cx + x, cy + y) for x, y in right] + [(cx - x, cy + y) for x, y in reversed(right)]
    leaf = Image.new("L", (N, N), 0)
    draw = ImageDraw.Draw(leaf)
    draw.polygon(outline, fill=255)

    stroke = 0.032 * N
    # Stem below the base.
    draw.rounded_rectangle([cx - stroke / 2, cy + half_h - stroke, cx + stroke / 2, cy + half_h + 0.07 * N],
                           radius=stroke / 2, fill=255)

    def half_width_at(y):
        best = 0.0
        for x, ey in right:
            if abs(ey - (y - cy)) < half_h / steps * 4:
                best = max(best, x)
        return best

    # Midrib.
    draw.rounded_rectangle([cx - stroke / 2, cy - half_h * 0.50, cx + stroke / 2, cy + half_h * 0.86],
                           radius=stroke / 2, fill=0)
    # Lines of text, right of the midrib.
    gap = 0.030 * N
    for frac in (-0.20, 0.06, 0.32, 0.58):
        y = cy + frac * half_h
        w = half_width_at(y) - 0.042 * N
        if w <= gap + stroke:
            continue
        draw.rounded_rectangle([cx + gap, y - stroke / 2, cx + w, y + stroke / 2], radius=stroke / 2, fill=0)
    return leaf.rotate(-28, resample=Image.BICUBIC, center=(N / 2, N / 2))


def render(background, leaf_top, leaf_bottom, shadow_alpha):
    mask = leaf_mask()
    img = vertical_gradient(*background).convert("RGBA")
    if shadow_alpha:
        shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
        offset = ImageChops.offset(mask, 0, int(0.018 * N))
        shadow.putalpha(offset.point(lambda v: int(v * shadow_alpha)))
        img = Image.alpha_composite(img, shadow.filter(ImageFilter.GaussianBlur(0.02 * N)))
    leaf = vertical_gradient(leaf_top, leaf_bottom).convert("RGBA")
    leaf.putalpha(mask)
    img = Image.alpha_composite(img, leaf)
    return img.convert("RGB").resize((SIZE, SIZE), Image.LANCZOS)   # RGB: App Store icons must not have alpha


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    render((CREAM_TOP, CREAM_BOT), AMBER_TOP, AMBER_BOT, 0.28).save(OUT / "icon-1024.png")
    render((NIGHT_TOP, NIGHT_BOT), GLOW_TOP, GLOW_BOT, 0.5).save(OUT / "icon-1024-dark.png")
    # Tinted: a grayscale luminance image the system recolours.
    render(((0, 0, 0), (0, 0, 0)), (255, 255, 255), (170, 170, 170), 0).save(OUT / "icon-1024-tinted.png")
    print("wrote 3 icons to", OUT)
