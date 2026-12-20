#!/bin/sh
# lock-hover.sh — publish which power button the pointer is over.
#
# The caption reads the cell index through lock-status.sh powerhint.
#
# The pointer must be visible for this to feel right, so hyprlock.conf sets
# `hide_cursor = false`.
#
# Usage: lock-hover.sh state   print 0..4 for the current pointer
#        lock-hover.sh watch   update the state file until hyprlock exits

# In a live session a single process reads Hyprland's socket. Keep the shell
# path for standalone layouts, test fixtures and installs without the helper.
native="${0%/*}/../build/minimal-native"
if [ "$1" = watch ] && [ -x "$native" ] && [ -z "${MINIMAL_HOVER_POS:-}" ] \
        && [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] \
        && [ -S "$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock" ]; then
    exec "$native" lock-hover
fi

STATE="${XDG_RUNTIME_DIR:-/tmp}/minimal-lock-hover"
MONITORS=
# Fallback sample interval while moving.
TICK=0.25
# Same layout scale as the temporary Hyprlock config. Convert once rather
# than spawning arithmetic helpers for each pointer sample.
SCALE_MILLI=$(awk -v v="${MINIMAL_LOCK_LAYOUT_SCALE:-1}" 'BEGIN {
    if (v !~ /^(0\.[0-9]+|1(\.0+)?)$/ || v < 0.25 || v > 1) v=1
    printf "%d", v*1000+0.5
}')
scale_px() { echo $(( ($1 * SCALE_MILLI + 500) / 1000 )); }
Y_TOP=$(scale_px 98); Y_BOTTOM=$(scale_px 40)
X_264=$(scale_px 264); X_208=$(scale_px 208)
X_152=$(scale_px 152); X_96=$(scale_px 96); X_40=$(scale_px 40)

usage() {
    echo "usage: $0 state|watch" >&2
    exit 1
}

load_monitors() {
    [ -n "$MONITORS" ] && return 0
    MONITORS=$(hyprctl monitors -j 2>/dev/null) || MONITORS=
}

# The logical rectangle "x y w h" of the monitor last found under the pointer.
# The watcher reuses it while the pointer stays on that monitor, so jq only
# runs when the pointer crosses to another output.
MON_RECT=

# Pointer position into X and Y; fails on anything but two integers.
read_pos() {
    # MINIMAL_HOVER_POS is a test hook: "x,y" in layout coordinates.
    if [ -n "$MINIMAL_HOVER_POS" ]; then
        POS=$MINIMAL_HOVER_POS
    else
        POS=$(hyprctl cursorpos 2>/dev/null) || return 1
    fi
    X=${POS%%,*} Y=${POS#*,}
    X=${X# } Y=${Y# }
    X=${X%%.*} Y=${Y%%.*}
    case $X in ''|-|*[!0-9-]*|?*-*) return 1 ;; esac
    case $Y in ''|-|*[!0-9-]*|?*-*) return 1 ;; esac
}

in_rect() {  # $1 = "x y w h"
    [ -n "$1" ] || return 1
    # shellcheck disable=SC2086 # split the rectangle into its four fields
    set -- $1
    [ "$1" -le "$X" ] && [ "$X" -lt $(($1 + $3)) ] \
        && [ "$2" -le "$Y" ] && [ "$Y" -lt $(($2 + $4)) ]
}

# Sets HOVER to 0..4 for the pointer at X,Y. No subshells, so MON_RECT
# survives between samples.
detect() {
    HOVER=0
    if ! in_rect "$MON_RECT"; then
        load_monitors
        [ -n "$MONITORS" ] || return 0
        # Logical monitor under the pointer (cursorpos is in layout
        # coordinates). hyprctl reports physical pixel dimensions but logical
        # layout positions. Rotate the physical dimensions before dividing by
        # output scale.
        MON_RECT=$(printf '%s' "$MONITORS" | jq -r --argjson x "$X" --argjson y "$Y" '
            .[] | (.scale // 1) as $scale | select($scale > 0) |
            ((.transform // 0) as $t | if ($t == 1 or $t == 3 or $t == 5 or $t == 7)
                then .height else .width end) as $pw |
            ((.transform // 0) as $t | if ($t == 1 or $t == 3 or $t == 5 or $t == 7)
                then .width else .height end) as $ph |
            (($pw / $scale) | floor) as $w | (($ph / $scale) | floor) as $h |
            select(.x <= $x and (.x + $w) > $x and .y <= $y and (.y + $h) > $y) |
            "\(.x) \(.y) \($w) \($h)"' 2>/dev/null | head -n1)
        in_rect "$MON_RECT" || { MON_RECT=; return 0; }
    fi
    # shellcheck disable=SC2086 # split the rectangle into its four fields
    set -- $MON_RECT
    lx=$((X - $1))
    ly=$((Y - $2))
    w=$3
    h=$4
    # Hitboxes of the four 56px power cells: right offsets 208/152/96/40,
    # bottom offset 40, cell height 58 (see hypr/hyprlock.conf). These match
    # the transparent click targets, so hover and click can never disagree.
    if [ "$ly" -ge $((h - Y_TOP)) ] && [ "$ly" -le $((h - Y_BOTTOM)) ]; then
        if   [ "$lx" -ge $((w - X_264)) ] && [ "$lx" -lt $((w - X_208)) ]; then HOVER=1
        elif [ "$lx" -ge $((w - X_208)) ] && [ "$lx" -lt $((w - X_152)) ]; then HOVER=2
        elif [ "$lx" -ge $((w - X_152)) ] && [ "$lx" -lt $((w - X_96)) ];  then HOVER=3
        elif [ "$lx" -ge $((w - X_96)) ]  && [ "$lx" -lt $((w - X_40)) ];  then HOVER=4
        fi
    fi
}

case "$1" in
    state)
        HOVER=0
        read_pos && detect
        echo "$HOVER"
        ;;
    watch)
        printf '0\n' > "$STATE" || exit 0
        prev=0
        last_pos=
        i=0
        # Ticks the pointer has not moved. A resting pointer is sampled less
        # often: 4x a second for 2 s, then 2x a second, then every 1.5 s
        # after half a minute (someone away, or the screen already off).
        # A long idle lock thus costs ~80 processes a minute, not ~500,
        # and the first move still wakes the fast rate.
        rest=0
        tick=$TICK
        while :; do
            i=$((i + 1))
            # Stop if the locker is gone: every ~2 s at the fast rate, every
            # tick once slowed down.
            if { [ $((i % 8)) -eq 0 ] || [ "$tick" != "$TICK" ]; } \
                && ! pgrep -x hyprlock >/dev/null 2>&1; then
                break
            fi
            # A resting pointer costs one hyprctl call per tick and nothing
            # else: the hover cell cannot change unless the pointer moved.
            if read_pos; then
                if [ "$POS" != "$last_pos" ]; then
                    last_pos=$POS
                    detect
                    rest=0
                else
                    rest=$((rest + 1))
                fi
            else
                last_pos=
                HOVER=0
                rest=$((rest + 1))
            fi
            if [ "$HOVER" != "$prev" ]; then
                printf '%s\n' "$HOVER" > "$STATE"
                prev=$HOVER
            fi
            if [ "$rest" -lt 8 ]; then tick=$TICK
            elif [ "$rest" -lt 60 ]; then tick=0.5
            else tick=1.5
            fi
            sleep "$tick"
        done
        rm -f "$STATE"
        ;;
    *)
        usage
        ;;
esac
