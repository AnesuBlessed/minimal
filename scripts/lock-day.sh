#!/bin/sh
# lock-day.sh — the lock screen's big day number as a poster image.
#
# Bebas Neue in the wallpaper accent, stretched tall, solid at the top and
# fading into the wallpaper towards the bottom. Hyprlock text can only be one
# flat colour, so the number is drawn with ImageMagick and shown by an image
# widget. Each image is named after what it shows (design, day, accent), so a
# file can never be paired with the wrong date; `lock-day.png` is a copy of
# the newest one for Hyprlock's initial path. `lock-date.sh day` draws a
# plain number whenever today's image is missing, so the date never vanishes.
#
#   lock-day.sh          build today's image if needed, print its path
#   lock-day.sh path     print today's image path without building
#                        (Hyprlock's reload_cmd: a missing file shows nothing,
#                        so yesterday's number disappears at midnight)
#   lock-day.sh fresh    exit 0 when today's image exists

DESIGN=1
# Hyprlock's config names $HOME/.cache, so this ignores XDG_CACHE_HOME.
CACHE="$HOME/.cache/minimal"
PALETTE="${XDG_STATE_HOME:-$HOME/.local/state}/minimal/palette.json"
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
ACCENT="#a5d8c8"

valid_color() {
    case "$1" in
        \#??????) case "${1#\#}" in *[!0-9a-fA-F]*) return 1 ;; *) return 0 ;; esac ;;
        *) return 1 ;;
    esac
}

# lock.sh reads the palette once per lock and exports the accent. `path`
# runs on hyprlock's main thread (reload_cmd), so it must not start jq.
if valid_color "${MINIMAL_LOCK_ACCENT:-}"; then
    ACCENT=$MINIMAL_LOCK_ACCENT
elif command -v jq >/dev/null 2>&1 && [ -r "$PALETTE" ]; then
    a=$(jq -r '(if .mode == "light" then "light" else "dark" end) as $g
        | .[$g].primary // empty' "$PALETTE" 2>/dev/null)
    valid_color "$a" && ACCENT="$a"
fi

DAY=$(date +%d)
OUT="$CACHE/lock-day-$DESIGN-$DAY-${ACCENT#\#}.png"

case "${1:-}" in
    path) printf '%s\n' "$OUT"; exit 0 ;;
    fresh) [ -s "$OUT" ]; exit ;;
esac

if [ -s "$OUT" ]; then
    printf '%s\n' "$OUT"
    exit 0
fi

FONT="$SCRIPT_DIR/../assets/fonts/display/BebasNeue-Regular.ttf"
[ -r "$FONT" ] || FONT="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/minimal/BebasNeue-Regular.ttf"
if command -v magick >/dev/null 2>&1; then MAGICK=magick
elif command -v convert >/dev/null 2>&1; then MAGICK=convert
else exit 0
fi
[ -r "$FONT" ] || exit 0
mkdir -p "$CACHE" || exit 0

# One build at a time: the lock, the fallback label and the shell may all
# ask at once. A caller that finds a build running leaves it to finish.
if command -v flock >/dev/null 2>&1; then
    exec 8>"$CACHE/lock-day.lock" || exit 0
    flock -n 8 || exit 0
    if [ -s "$OUT" ]; then printf '%s\n' "$OUT"; exit 0; fi
fi

WORK=$(mktemp -d "$CACHE/lock-day.XXXXXX") || exit 0
trap 'rm -rf "$WORK"' EXIT INT TERM

# 1. The digits, trimmed to their ink and stretched to 1.5x their height,
#    the tall condensed figures of the reference poster.
"$MAGICK" -background none -fill white -font "$FONT" -pointsize 640 \
    -kerning 6 label:"$DAY" -trim +repage -resize '100%x150%!' \
    "$WORK/text.png" 2>/dev/null || exit 0
size=$("$MAGICK" "$WORK/text.png" -format '%w %h' info: 2>/dev/null) || exit 0
W=${size% *}
H=${size#* }
case "$W$H" in ''|*[!0-9]*) exit 0 ;; esac

# 2. Opacity: the glyphs' coverage times a ramp that holds for the top 38%,
#    then falls away to nothing by 96% of the height; 90% at its strongest
#    so a little wallpaper texture shows through.
"$MAGICK" -size "${W}x${H}" gradient:white-black -level 4%,62% \
    "$WORK/ramp.png" 2>/dev/null || exit 0
"$MAGICK" "$WORK/text.png" -alpha extract "$WORK/ramp.png" \
    -compose multiply -composite -evaluate multiply 0.9 \
    "$WORK/mask.png" 2>/dev/null || exit 0

# 3. A solid accent canvas with that opacity. Every pixel carries the accent
#    colour, so scaling on the GPU cannot pull dark fringes into the edges.
"$MAGICK" -size "${W}x${H}" "xc:$ACCENT" "$WORK/mask.png" -alpha off \
    -compose copy_opacity -composite "PNG32:$WORK/out.png" 2>/dev/null || exit 0

cp -f "$WORK/out.png" "$WORK/current.png" || exit 0
mv -f "$WORK/out.png" "$OUT" || exit 0
mv -f "$WORK/current.png" "$CACHE/lock-day.png" || true
for old in "$CACHE"/lock-day-*.png; do
    [ "$old" = "$OUT" ] || rm -f "$old"
done
printf '%s\n' "$OUT"
