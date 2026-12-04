#!/bin/sh
# lock-hover.sh — publish which power button the pointer is over.
#
# hyprlock changes the cursor to a pointer on hover, but has no hover colour
# (upstream v0.9.7 only exposes `onclick`). The four power labels poll this
# state through `lock-status.sh power <n>` and recolour the glyph, which gives
# the tab a real hover response without patching the compositor.
#
# The pointer must be visible for this to feel right, so hyprlock.conf sets
# `hide_cursor = false`.
#
# Usage: lock-hover.sh state   print 0..4 for the current pointer
#        lock-hover.sh watch   update the state file until hyprlock exits

STATE="${XDG_RUNTIME_DIR:-/tmp}/zenith-lock-hover"
MONITORS=
TICK=0.20
# Same layout scale as the temporary Hyprlock config. Convert once rather
# than spawning arithmetic helpers for each pointer sample.
SCALE_MILLI=$(awk -v v="${ZENITH_LOCK_LAYOUT_SCALE:-1}" 'BEGIN {
    if (v !~ /^(0\.[0-9]+|1(\.0+)?)$/ || v < 0.25 || v > 1) v=1
    printf "%d", v*1000+0.5
}')
scale_px() { echo $(( ($1 * SCALE_MILLI + 500) / 1000 )); }
Y_TOP=$(scale_px 94); Y_BOTTOM=$(scale_px 55)
X_259=$(scale_px 259); X_205=$(scale_px 205); X_204=$(scale_px 204)
X_150=$(scale_px 150); X_149=$(scale_px 149); X_95=$(scale_px 95)
X_93=$(scale_px 93); X_39=$(scale_px 39)

usage() {
    echo "usage: $0 state|watch" >&2
    exit 1
}

load_monitors() {
    [ -n "$MONITORS" ] && return 0
    MONITORS=$(hyprctl monitors -j 2>/dev/null) || MONITORS=
}

detect() {
    # ZENITH_HOVER_POS is a test hook: "x,y" in layout coordinates.
    if [ -n "$ZENITH_HOVER_POS" ]; then
        pos=$ZENITH_HOVER_POS
    else
        pos=$(hyprctl cursorpos 2>/dev/null) || { echo 0; return; }
    fi
    x=$(printf '%s' "${pos%%,*}" | tr -cd '0-9-')
    y=$(printf '%s' "${pos#*,}" | tr -cd '0-9-')
    [ -n "$x" ] && [ -n "$y" ] || { echo 0; return; }

    load_monitors
    [ -n "$MONITORS" ] || { echo 0; return; }

    # Logical monitor under the pointer (cursorpos is in layout coordinates).
    # hyprctl reports physical pixel dimensions but logical layout positions.
    # Rotate the physical dimensions before dividing by output scale.
    mon=$(printf '%s' "$MONITORS" | jq -r --argjson x "$x" --argjson y "$y" '
        .[] | (.scale // 1) as $scale | select($scale > 0) |
        ((.transform // 0) as $t | if ($t == 1 or $t == 3 or $t == 5 or $t == 7)
            then .height else .width end) as $pw |
        ((.transform // 0) as $t | if ($t == 1 or $t == 3 or $t == 5 or $t == 7)
            then .width else .height end) as $ph |
        (($pw / $scale) | floor) as $w | (($ph / $scale) | floor) as $h |
        select(.x <= $x and (.x + $w) > $x and .y <= $y and (.y + $h) > $y) |
        "\(.x) \(.y) \($w) \($h)"' 2>/dev/null | head -n1)
    [ -n "$mon" ] || { echo 0; return; }

    set -- $mon
    lx=$((x - $1))
    ly=$((y - $2))
    w=$3
    h=$4

    # Hitboxes of the four 54px power labels: right offsets 205/150/95/39,
    # valign=bottom y=55, text height 39 (see hypr/hyprlock.conf).
    if [ "$ly" -ge $((h - Y_TOP)) ] && [ "$ly" -le $((h - Y_BOTTOM)) ]; then
        if   [ "$lx" -ge $((w - X_259)) ] && [ "$lx" -le $((w - X_205)) ]; then echo 1
        elif [ "$lx" -ge $((w - X_204)) ] && [ "$lx" -le $((w - X_150)) ]; then echo 2
        elif [ "$lx" -ge $((w - X_149)) ] && [ "$lx" -le $((w - X_95)) ];  then echo 3
        elif [ "$lx" -ge $((w - X_93)) ]  && [ "$lx" -le $((w - X_39)) ];  then echo 4
        else echo 0
        fi
    else
        echo 0
    fi
}

case "$1" in
    state)
        detect
        ;;
    watch)
        printf '0\n' > "$STATE" || exit 0
        prev=0
        i=0
        while :; do
            i=$((i + 1))
            # Stop if the locker is gone. Check every ~2s, not every tick.
            if [ $((i % 14)) -eq 0 ] && ! pgrep -x hyprlock >/dev/null 2>&1; then
                break
            fi
            cur=$(detect)
            if [ "$cur" != "$prev" ]; then
                printf '%s\n' "$cur" > "$STATE"
                prev=$cur
            fi
            sleep "$TICK"
        done
        rm -f "$STATE"
        ;;
    *)
        usage
        ;;
esac
