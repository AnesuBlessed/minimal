#!/usr/bin/env bash
# What Power saver changes in Hyprland, besides the processor.
#
#   power-saver-effects.sh on    # Power saver chosen: window animations off
#   power-saver-effects.sh off   # another mode: animations back, if ours
#
# PowerProfileService runs it when the power mode changes and Settings → Power
# → "Power saver effects" is on (the screen dimming is done by the shell, in
# BrightnessService). Runtime only, like blur-saver.sh: the config files are
# never touched, and a marker tied to this Hyprland instance remembers that
# the animations being off is ours. Animations that were already off are
# never switched on.
set -euo pipefail

mode=${1:-}
case $mode in
    on|off) ;;
    *) echo 'usage: power-saver-effects.sh on|off' >&2; exit 2 ;;
esac

signature=${HYPRLAND_INSTANCE_SIGNATURE:-}
runtime=${XDG_RUNTIME_DIR:-}
[[ -n $signature && -n $runtime && -d $runtime ]] || exit 0
command -v hyprctl >/dev/null 2>&1 || exit 0
marker="$runtime/minimal-power-saver-effects"

set_animations() {
    local out
    out=$(timeout 4 hyprctl eval "hl.config({ animations = { enabled = $1 } })" 2>/dev/null) || return 1
    [[ $(printf '%s' "$out" | tr -d '\r\n') == ok ]]
}

if [[ $mode == on ]]; then
    [[ -f $marker && $(cat "$marker") == "$signature" ]] && exit 0
    enabled=$(timeout 4 hyprctl -j getoption animations:enabled 2>/dev/null \
        | jq -r '.int // (if has("bool") then .bool else empty end)' 2>/dev/null) || exit 0
    case $enabled in
        1|true) ;;
        *) exit 0 ;;
    esac
    set_animations false
    printf '%s\n' "$signature" > "$marker"
else
    [[ -f $marker ]] || exit 0
    if [[ $(cat "$marker") != "$signature" ]]; then
        # From an earlier Hyprland instance: its state is long gone.
        rm -f "$marker"
        exit 0
    fi
    set_animations true
    rm -f "$marker"
fi
