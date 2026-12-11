#!/bin/sh
# lock-clock.sh — palette-aware two-tone clock for hyprlock (Pango spans).
# Pass "compact" for a plain single-colour time.
# The hour follows onSurface, with a quieter separator and accented minutes.
# Defaults are used when the wallpaper palette is unavailable or invalid.

# shellcheck source=scripts/lib-common.sh
if [ -f "${0%/*}/lib-common.sh" ]; then
    . "${0%/*}/lib-common.sh"
else
    . "$(dirname -- "$(readlink -f -- "$0")")/lib-common.sh"
fi
PALETTE="${XDG_STATE_HOME:-$HOME/.local/state}/minimal/palette.json"
FG="#e4ebf5"
ACCENT="#a5d8c8"
MUTED="#9aa7b8"

# Palette values are interpolated into Pango markup; accept only hex colors.
# The compact clock is one colour (set by hyprlock.conf); only the full
# two-tone clock reads the palette, in a single jq pass.
if [ "${1:-}" != compact ] && command -v jq >/dev/null 2>&1 && [ -r "$PALETTE" ]; then
    colors=$(jq -r '(if .mode == "light" then "light" else "dark" end) as $g
        | "\(.[$g].primary // "-") \(.[$g].onSurface // "-") \(.[$g].onSurfaceVariant // "-")"' \
        "$PALETTE" 2>/dev/null)
    a=${colors%% *}; rest=${colors#* }; f=${rest%% *}; muted=${rest#* }
    valid_color "$a" && ACCENT="$a"
    valid_color "$f" && FG="$f"
    valid_color "$muted" && MUTED="$muted"
fi

# Honour the same 12/24-hour preference as the Island. Missing or invalid
# settings fall back to 24-hour time, as Config does.
SETTINGS="${XDG_CONFIG_HOME:-$HOME/.config}/minimal/settings.json"
CLOCK=24
# lock.sh reads the setting once per lock and exports it.
case ${MINIMAL_LOCK_CLOCK:-} in
    12|24) CLOCK=$MINIMAL_LOCK_CLOCK ;;
    *)
        if command -v jq >/dev/null 2>&1 && [ -r "$SETTINGS" ]; then
            choice=$(jq -r 'if .appearance.use24HourClock == false then "12" else "24" end' \
                "$SETTINGS" 2>/dev/null) || choice=24
            [ "$choice" = "12" ] && CLOCK=12
        fi
        ;;
esac
NOW=$(date '+%H %M %I')
H=${NOW%% *}; rest=${NOW#* }; M=${rest%% *}; I=${rest#* }
SUFFIX=
if [ "$CLOCK" = 12 ]; then
    case "$H" in 0[0-9]|1[01]) SUFFIX=AM ;; *) SUFFIX=PM ;; esac
    H=${I#0}
fi
# compact: one colour and weight, for the time line under the big date.
if [ "${1:-}" = compact ]; then
    printf '<span weight="semibold">%s:%s</span>' "$H" "$M"
    [ -n "$SUFFIX" ] && printf '<span size="small"> %s</span>' "$SUFFIX"
    exit 0
fi
printf '<span foreground="%s" weight="bold" letter_spacing="-1024">%s</span><span foreground="%s" weight="normal">:</span><span foreground="%s" weight="semibold" letter_spacing="-1024">%s</span>' \
    "$FG" "$H" "$MUTED" "$ACCENT" "$M"
[ -n "$SUFFIX" ] && printf '<span foreground="%s" size="x-small"> %s</span>' "$FG" "$SUFFIX"
exit 0
