#!/usr/bin/env python3
"""Regenerate the terminal-cell renderings of the bundled HyDE image.

Requires Pillow for development only; the shell renderer uses the checked-in
text files and has no image-processing dependency at runtime.
"""
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
image = Image.open(ROOT / "assets/hyde/ryuzaki.png").convert("RGBA")
# Tighten the transparent canvas while keeping the complete character.
image = image.crop((47, 0, 218, 256))

# Each cell uses two pixels: foreground for the upper half, background for
# the lower half. Leave transparent areas as the terminal's background.
small = image.resize((30, 46), Image.Resampling.LANCZOS)
color_rows = []
for y in range(0, 46, 2):
    row = ""
    for x in range(30):
        top, bottom = small.getpixel((x, y)), small.getpixel((x, y + 1))
        top_opaque, bottom_opaque = top[3] >= 96, bottom[3] >= 96
        if top_opaque and bottom_opaque:
            row += r"\033[38;2;{};{};{};48;2;{};{};{}m▀".format(*top[:3], *bottom[:3])
        elif top_opaque:
            row += r"\033[49;38;2;{};{};{}m▀".format(*top[:3])
        elif bottom_opaque:
            row += r"\033[49;38;2;{};{};{}m▄".format(*bottom[:3])
        else:
            row += r"\033[0m "
    color_rows.append(row + r"\033[0m")
(ROOT / "fastfetch/ryuzaki-ansi.txt").write_text("\n".join(color_rows) + "\n")

# Ordered dithering makes a single-color, two-by-four Braille fallback.
small = image.resize((60, 92), Image.Resampling.LANCZOS)
bayer = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))
dots = ((0, 0, 1), (0, 1, 2), (0, 2, 4), (1, 0, 8),
        (1, 1, 16), (1, 2, 32), (0, 3, 64), (1, 3, 128))
mono_rows = []
for y in range(0, 92, 4):
    row = ""
    for x in range(0, 60, 2):
        bits = 0
        for dx, dy, mask in dots:
            r, g, b, alpha = small.getpixel((x + dx, y + dy))
            lightness = (50 + 0.8 * (0.2126 * r + 0.7152 * g + 0.0722 * b)) * alpha / 255
            if lightness > (bayer[(y + dy) % 4][(x + dx) % 4] + 0.5) * 16:
                bits |= mask
        row += chr(0x2800 + bits) if bits else " "
    mono_rows.append(row.rstrip())
(ROOT / "fastfetch/ryuzaki-mono.txt").write_text("\n".join(mono_rows) + "\n")
