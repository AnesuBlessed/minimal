#!/usr/bin/env bash
# Turn Hyprland's blur off on battery and back on with AC power.
#
#   blur-saver.sh off   # on battery: blur off, if it is on now
#   blur-saver.sh on    # on AC: restore blur, only if this script turned it off
#
# The shell runs it when the power source changes and Settings → Appearance →
# "Turn off blur on battery" is on. Runtime only: the config files are never
# touched, and a marker in the private runtime directory, tied to this
# Hyprland instance, remembers that the blur being off is ours. Blur that was
# already off (hardware.lua turns it off on weak GPUs, or the user did) is
# never switched on.
set -euo pipefail

mode=${1:-}
case $mode in
    on|off) ;;
    *) echo 'usage: blur-saver.sh on|off' >&2; exit 2 ;;
esac

signature=${HYPRLAND_INSTANCE_SIGNATURE:-}
runtime=${XDG_RUNTIME_DIR:-}
[[ -n $signature && -n $runtime && -d $runtime ]] || exit 0
command -v hyprctl >/dev/null 2>&1 || exit 0
marker="$runtime/minimal-blur-saver"

# Without blur, translucent windows would show the text of the windows behind
# them; hypr/rules.lua's `minimal_unblurred_opaque` rule makes every window
# opaque while the blur is off. (The shell's own surfaces follow by
# themselves.)
set_blur() {
    local out opaque=true
    [[ $1 == true ]] && opaque=false
    out=$(timeout 4 hyprctl eval "hl.config({ decoration = { blur = { enabled = $1 } } })" 2>/dev/null) || return 1
    [[ $(printf '%s' "$out" | tr -d '\r\n') == ok ]] || return 1
    timeout 4 hyprctl eval \
        "hl.window_rule({ name = \"minimal_unblurred_opaque\", enabled = $opaque })" \
        >/dev/null 2>&1 || true
}

if [[ $mode == off ]]; then
    enabled=$(timeout 4 hyprctl -j getoption decoration:blur:enabled 2>/dev/null \
        | jq -r '.int // (if has("bool") then .bool else empty end)' 2>/dev/null) || exit 0
    case $enabled in
        1|true) ;;
        # Already off. If that is our doing the marker is still there and AC
        # power restores it; otherwise it is not ours to restore.
        *) exit 0 ;;
    esac
    set_blur false
    printf '%s\n' "$signature" > "$marker"
else
    [[ -f $marker ]] || exit 0
    if [[ $(cat "$marker") != "$signature" ]]; then
        # From an earlier Hyprland instance: its blur state is long gone.
        rm -f "$marker"
        exit 0
    fi
    set_blur true
    rm -f "$marker"
fi
