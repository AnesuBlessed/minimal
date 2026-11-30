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

H=$(date +%H)
M=$(date +%M)
printf '<span foreground="%s" weight="bold">%s</span><span foreground="%s" weight="bold">:%s</span>' \
    "$FG" "$H" "$ACCENT" "$M"
