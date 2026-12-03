#!/bin/sh
# lock-clock.sh — palette-aware two-tone clock for hyprlock (Pango spans).
# The hour follows the wallpaper's onSurface token and the minute carries the
# primary accent, so the clock blends with whatever palette the wallpaper
# transaction generated. Falls back to the Zenith defaults if jq/palette are
# unavailable. No Zenith Display: Noto Sans renders the bold weight.
PALETTE="${XDG_STATE_HOME:-$HOME/.local/state}/zenith/palette.json"
MODE=dark
FG="#e4ebf5"
ACCENT="#a5d8c8"

if command -v jq >/dev/null 2>&1 && [ -r "$PALETTE" ]; then
    m=$(jq -r '.mode // "dark"' "$PALETTE" 2>/dev/null)
    [ "$m" = "light" ] && MODE=light
    a=$(jq -r --arg g "$MODE" '.[$g].primary // empty' "$PALETTE" 2>/dev/null)
    f=$(jq -r --arg g "$MODE" '.[$g].onSurface // empty' "$PALETTE" 2>/dev/null)
    [ -n "$a" ] && ACCENT="$a"
    [ -n "$f" ] && FG="$f"
fi

# Honour the same 12/24-hour preference as the Island. Missing or invalid
# settings fall back to 24-hour time, as Config does.
SETTINGS="${XDG_CONFIG_HOME:-$HOME/.config}/zenith/settings.json"
CLOCK=24
if command -v jq >/dev/null 2>&1 && [ -r "$SETTINGS" ]; then
    choice=$(jq -r 'if .appearance.use24HourClock == false then "12" else "24" end' \
        "$SETTINGS" 2>/dev/null) || choice=24
    [ "$choice" = "12" ] && CLOCK=12
fi
H=$(date +%H)
M=$(date +%M)
SUFFIX=
if [ "$CLOCK" = 12 ]; then
    case "$H" in 0[0-9]|1[01]) SUFFIX=AM ;; *) SUFFIX=PM ;; esac
    H=$(date +%I)
    H=${H#0}
fi
printf '<span foreground="%s" weight="bold">%s</span><span foreground="%s" weight="bold">:%s</span>' \
    "$FG" "$H" "$ACCENT" "$M"
[ -n "$SUFFIX" ] && printf '<span foreground="%s" size="small"> %s</span>' "$FG" "$SUFFIX"
exit 0
