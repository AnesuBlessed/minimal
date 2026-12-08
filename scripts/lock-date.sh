#!/bin/sh
# lock-date.sh — date pieces for hyprlock (Pango markup).
#   (no argument)  "Saturday, 5 December", medium weight (older layouts)
#   day            the large day number: wallpaper accent, translucent
#                  (set in Bebas Neue by hyprlock.conf, so a normal weight);
#                  a blank (no-break space) while lock-day.sh's faded image
#                  is current
#   month          the month in bold, slightly tracked capitals
#   weekday        the weekday as stacked capitals, one letter per line
# Colours come from the wallpaper palette; defaults apply when it is missing.
PALETTE="${XDG_STATE_HOME:-$HOME/.local/state}/minimal/palette.json"
ACCENT="#a5d8c8"

# Palette values are interpolated into Pango markup; accept only hex colors.
valid_color() {
    case "$1" in
        \#??????) case "${1#\#}" in *[!0-9a-fA-F]*) return 1 ;; *) return 0 ;; esac ;;
        *) return 1 ;;
    esac
}

upper() { awk '{ print toupper($0) }'; }

case "${1:-}" in
    day)
        # The faded poster image from lock-day.sh normally draws the number;
        # this plain one fills in while that image is missing or stale (no
        # ImageMagick, a new day, a new wallpaper) and asks for a rebuild.
        # Never print nothing: Hyprlock 0.9 treats empty text as a failed
        # render and keeps the old texture, so a fallback number shown at
        # lock time would stay on top of the image once that is built. A
        # no-break space survives text_trim and renders as nothing.
        here=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
        if [ -x "$here/lock-day.sh" ]; then
            "$here/lock-day.sh" fresh && { printf '\302\240'; exit 0; }
            "$here/lock-day.sh" >/dev/null 2>&1 &
        fi
        if valid_color "${MINIMAL_LOCK_ACCENT:-}"; then
            ACCENT=$MINIMAL_LOCK_ACCENT
        elif command -v jq >/dev/null 2>&1 && [ -r "$PALETTE" ]; then
            a=$(jq -r '(if .mode == "light" then "light" else "dark" end) as $g
                | .[$g].primary // empty' "$PALETTE" 2>/dev/null)
            valid_color "$a" && ACCENT="$a"
        fi
        printf '<span foreground="%s" alpha="58%%" letter_spacing="1024">%s</span>' \
            "$ACCENT" "$(date +%d)"
        ;;
    month)
        printf '<span weight="bold" letter_spacing="2048">%s</span>' "$(date +%B | upper)"
        ;;
    weekday)
        # One letter per line reads as a vertical word without rotating
        # the label, which keeps hyprlock's alignment exact.
        # The substitution drops the trailing newline after the last letter.
        letters=$(date +%A | upper | sed 's/./&\n/g')
        printf '<span weight="semibold">%s</span>' "$letters"
        ;;
    *)
        printf '<span weight="medium">%s</span>' "$(date '+%A, %-d %B')"
        ;;
esac
