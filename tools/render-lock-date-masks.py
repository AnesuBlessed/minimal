#!/usr/bin/env python3
"""Render the lock screen's date masks into assets/lock-date/.

The lock screen's big day number (Bebas Neue, stretched tall and fading out
towards the bottom) and the weekday (Montserrat SemiBold capitals, turned on
its side and read upwards, as in the reference poster) never change shape:
only their colour follows the wallpaper. So their shapes are drawn once,
here, as 8-bit opacity masks, and `minimal-native lock-date` colours them in
the wallpaper accent and the text colour whenever the palette changes, all 38
in a fraction of a second, with nothing to install.

Every day mask has the same canvas, digits on the left edge and a shared
baseline, and every weekday mask has the same canvas with the word starting
at the bottom. Hyprlock scales an image by its shorter side, so equal
canvases mean the number is the same size every day and the weekday's foot
stays put; with trimmed, per-word images a narrow "11" grew taller than "08"
and a long WEDNESDAY moved both of its ends.

Weekday names are English (`date +%u` picks the file).

    python3 tools/render-lock-date-masks.py        # needs Pillow

Prints the hyprlock sizes and positions that keep the layout; update
hypr/hyprlock.conf when the design changes.
"""
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
FONTS = ROOT / "assets/fonts/display"
OUT = ROOT / "assets/lock-date"

# Day number: what lock-day.sh drew with ImageMagick (label at 640 pt,
# kerning 6, trimmed, stretched to 150 % of its height), at full size: the
# lock shows it about 380 px tall.
DAY_POINTS = 640
DAY_KERNING = 6
DAY_STRETCH = 1.5
DAY_SCALE = 1.0
# Opacity ramp: solid for the top 38 %, gone by 96 %, 90 % at its strongest.
RAMP_BLACK, RAMP_WHITE, RAMP_PEAK = 0.04, 0.62, 0.9

# Weekday, drawn at 4x: capitals about 10 px tall on the lock, widely
# tracked like the reference.
WEEKDAY_PX = 57
WEEKDAY_TRACKING = 0.85  # of the font size, between letters
WEEKDAY_PAD = 4
WEEKDAYS = ["MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY", "SUNDAY"]


def text_ink(text, font, spacing):
    """The text on a generous canvas, glyph by glyph with extra spacing."""
    width = int(sum(font.getlength(c) for c in text) + spacing * len(text) + font.size * 2)
    height = int(font.size * 2)
    canvas = Image.new("L", (width, height), 0)
    draw = ImageDraw.Draw(canvas)
    x = font.size // 2
    for char in text:
        draw.text((x, font.size // 2), char, font=font, fill=255)
        x += font.getlength(char) + spacing
    return canvas


def render_days():
    font = ImageFont.truetype(str(FONTS / "BebasNeue-Regular.ttf"), DAY_POINTS)
    inks = {day: text_ink(f"{day:02d}", font, DAY_KERNING) for day in range(1, 32)}
    # One vertical band (top of the tallest digit to the lowest bottom) and
    # each day's own left edge: a shared baseline and a shared left side.
    boxes = {day: ink.getbbox() for day, ink in inks.items()}
    top = min(box[1] for box in boxes.values())
    bottom = max(box[3] for box in boxes.values())
    crops = {day: inks[day].crop((box[0], top, box[2], bottom)) for day, box in boxes.items()}
    width = max(crop.width for crop in crops.values())
    height = round((bottom - top) * DAY_STRETCH)
    out_w, out_h = round(width * DAY_SCALE), round(height * DAY_SCALE)
    ramp = Image.new("L", (1, out_h))
    for y in range(out_h):
        level = 1 - y / max(1, out_h - 1)
        value = min(1.0, max(0.0, (level - RAMP_BLACK) / (RAMP_WHITE - RAMP_BLACK)))
        ramp.putpixel((0, y), round(255 * value * RAMP_PEAK))
    ramp = ramp.resize((out_w, out_h))
    for day, crop in crops.items():
        stretched = crop.resize((round(crop.width * DAY_SCALE), out_h), Image.LANCZOS)
        canvas = Image.new("L", (out_w, out_h), 0)
        canvas.paste(stretched, (0, 0))
        ImageChops.multiply(canvas, ramp).save(OUT / f"day-{day:02d}.png", optimize=True)
    return out_w, out_h, crops


def render_weekdays():
    font = ImageFont.truetype(str(FONTS / "Montserrat-SemiBold.ttf"), WEEKDAY_PX)
    spacing = WEEKDAY_PX * WEEKDAY_TRACKING
    inks = {name: text_ink(name, font, spacing) for name in WEEKDAYS}
    boxes = {name: ink.getbbox() for name, ink in inks.items()}
    top = min(box[1] for box in boxes.values())
    bottom = max(box[3] for box in boxes.values())
    length = max(box[2] - box[0] for box in boxes.values())
    cap = bottom - top
    width, height = cap + 2 * WEEKDAY_PAD, length + 2 * WEEKDAY_PAD
    lengths = {}
    for number, name in enumerate(WEEKDAYS, start=1):
        box = boxes[name]
        # Turned a quarter anticlockwise: read upwards, first letter at the
        # bottom, so every word starts at the same foot.
        word = inks[name].crop((box[0], top, box[2], bottom)).rotate(90, expand=True)
        canvas = Image.new("L", (width, height), 0)
        canvas.paste(word, (WEEKDAY_PAD, height - WEEKDAY_PAD - word.height))
        canvas.save(OUT / f"weekday-{number}.png", optimize=True)
        lengths[name] = word.height
    return width, height, cap, lengths


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    day_w, day_h, crops = render_days()
    week_w, week_h, cap, lengths = render_weekdays()
    print(f"day masks {day_w}x{day_h} (05 ink {crops[5].width}px wide before scaling)")
    print(f"weekday masks {week_w}x{week_h}, capitals {cap}px, lengths {lengths}")


if __name__ == "__main__":
    main()
