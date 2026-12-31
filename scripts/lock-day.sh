#!/bin/sh
# lock-day.sh — the lock screen's date images for Hyprlock.
#
# The big day number (Bebas Neue in the wallpaper accent, stretched tall and
# fading into the wallpaper) and the weekday (turned on its side, read
# upwards, its foot always in the same place) are images: Hyprlock text is
# one flat colour and cannot be rotated. minimal-native paints all 31 days
# and all 7 weekdays whenever the palette changes and publishes them with
# the palette (native/src/lock_date.rs), so they always match the wallpaper
# and midnight only has to name another file. Nothing is drawn while the
# screen is locked, so the plain number never shows first.
#
#   lock-day.sh               paint the set if it is missing (first run after
#                             an update), link today's images, print the day's
#   lock-day.sh path          print today's day image, or a transparent pixel
#                             while it is missing (Hyprlock's reload_cmd)
#   lock-day.sh weekday-path  the same for the weekday image
#   lock-day.sh link          point lock-day.png and lock-weekday.png, the
#                             paths Hyprlock starts with, at today's images
#                             (lock.sh, before Hyprlock starts; no painting)
#   lock-day.sh link-if-fresh link both cached images or exit 1 for a repaint
#   lock-day.sh fresh         exit 0 when today's images exist
#
# `path` and `weekday-path` run on Hyprlock's main thread every few seconds,
# so they only read one small file. Hyprlock keeps showing the previous image
# when reload_cmd names a missing file, so a missing image is always replaced
# by the transparent pixel, never by nothing.

# Hyprlock's config names $HOME/.cache, so this ignores XDG_CACHE_HOME.
CACHE="$HOME/.cache/minimal"
POINTER="$CACHE/lock-date/current"
BLANK="$CACHE/lock-blank.png"

set_paths() {
    SET=
    [ -r "$POINTER" ] && IFS= read -r SET < "$POINTER"
    # One `date` for both, so they can never straddle midnight.
    today=$(date '+%d %u')
    DAY_FILE="$SET/day-${today% *}.png"
    WEEKDAY_FILE="$SET/weekday-${today#* }.png"
    case "$SET" in /*) ;; *) DAY_FILE=; WEEKDAY_FILE= ;; esac
}

# A 1x1 fully transparent PNG; written with printf so nothing else is needed.
ensure_blank() {
    [ -s "$BLANK" ] && return 0
    mkdir -p "$CACHE" 2>/dev/null || return 1
    tmp_blank="$BLANK.$$"
    printf '\211\120\116\107\015\012\032\012\000\000\000\015\111\110\104\122\000\000\000\001\000\000\000\001\010\006\000\000\000\037\025\304\211\000\000\000\013\111\104\101\124\170\332\143\140\000\002\000\000\005\000\001\351\372\334\330\000\000\000\000\111\105\116\104\256\102\140\202' > "$tmp_blank" 2>/dev/null \
        && mv -f "$tmp_blank" "$BLANK" 2>/dev/null && return 0
    rm -f "$tmp_blank"
    return 1
}

# Prints $1 when it exists, else the transparent pixel.
print_or_blank() {
    if [ -n "$1" ] && [ -s "$1" ]; then printf '%s\n' "$1"
    elif ensure_blank; then printf '%s\n' "$BLANK"
    else printf '%s\n' "$1"
    fi
}

# $2 -> $1, or -> the pixel while $1 is missing. Never a stale copy.
link_one() {
    if [ -n "$1" ] && [ -s "$1" ]; then target=$1
    elif ensure_blank; then target=${BLANK##*/}
    else return 0
    fi
    [ "$(readlink "$2" 2>/dev/null)" = "$target" ] && return 0
    ln -sfn "$target" "$2" 2>/dev/null || true
}

link_current() {
    [ -d "$CACHE" ] || mkdir -p "$CACHE" 2>/dev/null || return 0
    link_one "$DAY_FILE" "$CACHE/lock-day.png"
    link_one "$WEEKDAY_FILE" "$CACHE/lock-weekday.png"
}

fresh() {
    [ -n "$DAY_FILE" ] && [ -s "$DAY_FILE" ] && [ -s "$WEEKDAY_FILE" ]
}

set_paths
case "${1:-}" in
    path) print_or_blank "$DAY_FILE"; exit 0 ;;
    weekday-path) print_or_blank "$WEEKDAY_FILE"; exit 0 ;;
    link) link_current; exit 0 ;;
    link-if-fresh) fresh || exit 1; link_current; exit 0 ;;
    fresh) fresh; exit ;;
esac

if ! fresh; then
    SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
    native="$SCRIPT_DIR/../build/minimal-native"
    [ -x "$native" ] && "$native" lock-date >/dev/null 2>&1
    set_paths
fi
link_current
# Images from the ImageMagick version (one file per day and accent).
rm -f "$CACHE"/lock-day-1-*.png 2>/dev/null
fresh && printf '%s\n' "$DAY_FILE"
exit 0
