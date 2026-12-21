#!/usr/bin/env bash
# Isolated Hyprland double; never talks to the real compositor.
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/runtime" "$tmp/mock"
export XDG_RUNTIME_DIR="$tmp/runtime" XDG_STATE_HOME="$tmp/state" HYPRLAND_INSTANCE_SIGNATURE=unit-test MOCK_DIR="$tmp/mock"
export PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  '-j monitors') jq '[.[] | select(.disabled != true and ((.mirrorOf // "none")=="none" or (.mirrorOf // "")==""))]' "$MOCK_DIR/monitors.json" ;;
  '-j monitors all') [[ ! -e "$MOCK_DIR/inspect-fail" ]] || exit 1; cat "$MOCK_DIR/monitors.json" ;;
  'eval '*)
    printf '%s\n' "$2" >> "$MOCK_DIR/calls"
    [[ ! -f "$MOCK_DIR/reject" ]] || { echo 'error'; exit 1; }
    [[ ! -f "$MOCK_DIR/ignore" ]] || { echo ok; exit 0; }
    name=$(sed -n 's/.*output = "\([^"]*\)".*/\1/p' <<< "$2")
    if [[ $2 == *'disabled = true'* ]]; then
        jq --arg name "$name" 'map(if .name==$name then .disabled=true elif $ENV.MOCK_AUTO_ORIGIN=="1" then .x=0 | .y=0 else . end)' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"
        mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"; echo ok; exit 0
    fi
    if [[ $2 == *'mirror = "'* && $2 != *'mirror = ""'* ]]; then
        anchor=$(sed -n 's/.*mirror = "\([^"]*\)".*/\1/p' <<< "$2")
        jq --arg name "$name" --arg anchor "$anchor" '([.[] | select(.name==$anchor) | .id][0]|tostring) as $id | map(if .name==$name then .mirrorOf=$id else . end)' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"
        mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"; echo ok; exit 0
    fi
    scale=$(sed -n 's/.*scale = \([0-9.]*\).*/\1/p' <<< "$2")
    mode=$(sed -n 's/.*mode = "\([^"]*\)".*/\1/p' <<< "$2")
    transform=$(sed -n 's/.*transform = \([0-7]\).*/\1/p' <<< "$2")
    position=$(sed -n 's/.*position = "\([^"]*\)".*/\1/p' <<< "$2")
    x=${position%x*}; y=${position#*x}
    jq --arg name "$name" --argjson scale "$scale" --arg mode "$mode" --argjson transform "$transform" --argjson x "$x" --argjson y "$y" '
      ($mode | capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9.]+)Hz$")) as $m |
      map(if .name==$name then .scale=$scale | .transform=$transform | .x=$x | .y=$y | .width=($m.w|tonumber) |
        .height=($m.h|tonumber) | .refreshRate=($m.r|tonumber) else . end)' \
      "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"
    mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
    if [[ $2 == *'disabled = false'* ]]; then
        jq --arg name "$name" 'map(if .name==$name then .disabled=false | .mirrorOf="none" else . end)' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"
        mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
    fi
    echo ok ;;
  *) exit 1 ;;
esac
MOCK
cat > "$tmp/bin/sleep" <<'MOCK'
#!/bin/sh
[ "${MOCK_FAST:-}" = 1 ] && [ "$1" = 20 ] && exit 0
exec /usr/bin/sleep "$@"
MOCK
chmod +x "$tmp/bin/"*
helper="$ROOT/scripts/displayctl.sh"
export MINIMAL_DISPLAY_SETTLE=0
state="$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE/preview.json"
set_displays() { printf '%s\n' "$1" > "$MOCK_DIR/monitors.json"; }
one='[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60.00Hz"],"currentFormat":"XRGB2101010","mirrorOf":"none"}]'
set_displays "$one"
[[ $("$helper" status | jq -r .state) == idle ]]
[[ $("$helper" preview eDP-1 1.5 | jq -r .state) == preview ]]
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1.5 ]]
grep -q 'bitdepth = 10' "$MOCK_DIR/calls"
if "$helper" preview eDP-1 2 >/dev/null 2>&1; then echo 'overlapping preview accepted' >&2; exit 1; fi
[[ $("$helper" revert | jq -r .state) == idle ]]
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1 ]]
"$helper" preview eDP-1 1.25 >/dev/null
[[ $("$helper" keep "$(jq -r .token "$state")" | jq -r .state) == idle ]]
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1.25 ]]
# A stale UI may not confirm or revert someone else's new preview.
set_displays "$one"
"$helper" preview eDP-1 1.5 >/dev/null
oldtoken=$(jq -r .token "$state")
"$helper" revert "$oldtoken" >/dev/null
"$helper" preview eDP-1 2 >/dev/null
if "$helper" keep "$oldtoken" >/dev/null 2>&1; then echo 'stale confirmation accepted' >&2; exit 1; fi
if "$helper" revert "$oldtoken" >/dev/null 2>&1; then echo 'stale recovery accepted' >&2; exit 1; fi
"$helper" revert >/dev/null
set_displays "$one"
"$helper" preview eDP-1 1.5 >/dev/null
# An independent watchdog restores even if the UI disappears.
state="$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE/preview.json"
token=$(jq -r .token "$state")
MOCK_FAST=1 "$helper" watchdog "$token"
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1 ]]
[[ $("$helper" status | jq -r .state) == idle ]]
# The watchdog launched by preview is detached, not owned by the UI process.
set_displays "$one"
MOCK_FAST=1 "$helper" preview eDP-1 1.5 >/dev/null
for _ in {1..80}; do
    [[ $("$helper" status | jq -r .state) == idle ]] && break
    sleep 0.05
done
[[ $("$helper" status | jq -r .state) == idle ]]
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1 ]]
"$helper" preview eDP-1 1.5 >/dev/null
# External changes are not overwritten by rollback.
jq '.[0].scale=2' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" revert >/dev/null
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 2 ]]
set_displays "$one"
if "$helper" preview 'eDP-1"; bad()' 1.5 >/dev/null 2>&1; then echo 'unsafe connector accepted' >&2; exit 1; fi
if "$helper" preview eDP-1 100 >/dev/null 2>&1; then echo 'unsafe scale accepted' >&2; exit 1; fi
# Refuse changes that create gaps or overlaps between adjacent outputs.
set_displays '[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"},{"name":"DP-1","width":1920,"height":1080,"x":1920,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"}]'
if "$helper" preview eDP-1 1.5 >/dev/null 2>&1; then echo 'disconnected layout accepted' >&2; exit 1; fi
"$helper" preview DP-1 1.5 >/dev/null
"$helper" revert >/dev/null
# Expired Keep must revert instead of confirming an expired preview.
set_displays "$one"
"$helper" preview eDP-1 1.5 >/dev/null
jq '.deadline=0' "$state" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$state"
if "$helper" keep "$(jq -r .token "$state")" >/dev/null 2>&1; then echo 'expired preview accepted' >&2; exit 1; fi
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1 ]]
# An output arriving mid-preview belongs to the newer external topology.
"$helper" preview eDP-1 1.5 >/dev/null
jq '. + [{"name":"DP-1","x":1920,"y":0,"width":1920,"height":1080,"scale":1,"transform":0}]' \
    "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" revert >/dev/null
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1.5 ]]
# A failed eval leaves a recovery record until rollback has been attempted.
set_displays "$one"
touch "$MOCK_DIR/reject"
if "$helper" preview eDP-1 1.5 >/dev/null 2>&1; then echo 'rejected eval accepted' >&2; exit 1; fi
[[ $("$helper" status | jq -r .state) == preview ]]
rm "$MOCK_DIR/reject"
"$helper" revert >/dev/null
[[ $("$helper" status | jq -r .state) == idle ]]
# An IPC acknowledgement alone is not accepted as proof the scale applied.
set_displays "$one"
touch "$MOCK_DIR/ignore"
if "$helper" preview eDP-1 1.5 >/dev/null 2>&1; then echo 'unapplied scale reported as previewed' >&2; exit 1; fi
[[ $("$helper" status | jq -r .state) == preview ]]
rm "$MOCK_DIR/ignore"
"$helper" revert >/dev/null
# If recovery itself fails, the record remains for a retry rather than
# claiming that the display was restored.
set_displays "$one"
"$helper" preview eDP-1 1.5 >/dev/null
touch "$MOCK_DIR/reject"
if "$helper" revert >/dev/null 2>&1; then echo 'failed recovery reported success' >&2; exit 1; fi
[[ $("$helper" status | jq -r .state) == preview ]]
rm "$MOCK_DIR/reject"
"$helper" revert >/dev/null
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1 ]]
# An obsolete watchdog cannot roll back a different active preview.
"$helper" preview eDP-1 1.25 >/dev/null
MOCK_FAST=1 "$helper" watchdog OldToken
[[ $("$helper" status | jq -r .state) == preview ]]
"$helper" revert >/dev/null
# Reject an impossible scale and mirrored layouts without sending an IPC edit.
set_displays "$one"
if "$helper" preview eDP-1 1.75 >/dev/null 2>&1; then echo 'fractional logical pixels accepted' >&2; exit 1; fi
jq '.[0].mirrorOf="DP-1"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
if "$helper" preview eDP-1 1.5 >/dev/null 2>&1; then echo 'mirrored output accepted' >&2; exit 1; fi
# Mode edits use advertised modes and share the guarded preview transaction.
modes='[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz","1920x1080@144Hz","1280x720@60Hz"],"currentFormat":"XRGB8888","mirrorOf":"none"}]'
set_displays "$modes"
[[ $("$helper" preview-mode eDP-1 '1920x1080@144Hz' | jq -r .kind) == mode ]]
[[ $(jq -r '.[0].refreshRate' "$MOCK_DIR/monitors.json") == 144 ]]
[[ $("$helper" status | jq -r .mode) == '1920x1080@144Hz' ]]
"$helper" revert >/dev/null
[[ $(jq -r '.[0].refreshRate' "$MOCK_DIR/monitors.json") == 60 ]]
"$helper" preview-mode eDP-1 '1280x720@60Hz' >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.[0].width' "$MOCK_DIR/monitors.json") == 1280 ]]
set_displays "$modes"
"$helper" preview-mode eDP-1 '1280x720@60Hz' >/dev/null
token=$(jq -r .token "$state")
MOCK_FAST=1 "$helper" watchdog "$token"
[[ $(jq -r '.[0].width' "$MOCK_DIR/monitors.json") == 1920 ]]
if "$helper" preview-mode eDP-1 '800x600@60Hz' >/dev/null 2>&1; then echo 'unadvertised mode accepted' >&2; exit 1; fi
if "$helper" preview-mode eDP-1 '1920x1080@60Hz";bad()' >/dev/null 2>&1; then echo 'unsafe mode accepted' >&2; exit 1; fi
if "$helper" preview-mode eDP-1 '1920x1080@60Hz' >/dev/null 2>&1; then echo 'unchanged mode accepted' >&2; exit 1; fi
set_displays "$one"
if "$helper" preview-mode eDP-1 '1920x1080@60.00Hz' >/dev/null 2>&1; then echo '10-bit mode edit accepted' >&2; exit 1; fi
set_displays "$modes"
jq 'del(.[0].currentFormat)' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
if "$helper" preview-mode eDP-1 '1280x720@60Hz' >/dev/null 2>&1; then echo 'unknown color depth accepted' >&2; exit 1; fi
set_displays '[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz","1280x720@60Hz"],"currentFormat":"XRGB8888","mirrorOf":"none"},{"name":"DP-1","width":1920,"height":1080,"x":1920,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"}]'
if "$helper" preview-mode eDP-1 '1280x720@60Hz' >/dev/null 2>&1; then echo 'mode causing a gap accepted' >&2; exit 1; fi
# Reject a mode that would overlap a neighbor before issuing any monitor rule.
set_displays '[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz","3840x2160@60Hz"],"currentFormat":"XRGB8888","mirrorOf":"none"},{"name":"DP-1","width":1920,"height":1080,"x":1920,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"currentFormat":"XRGB8888","mirrorOf":"none"}]'
calls_before=$(wc -l < "$MOCK_DIR/calls")
if "$helper" preview-mode eDP-1 '3840x2160@60Hz' >/dev/null 2>&1; then echo 'overlapping mode accepted' >&2; exit 1; fi
[[ $(wc -l < "$MOCK_DIR/calls") == "$calls_before" ]]
# Legacy in-flight scale preview state remains recoverable after updating.
set_displays "$one"
"$helper" preview eDP-1 1.5 >/dev/null
jq '.candidate=.proposed.scale | del(.proposed,.kind)' "$state" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$state"
[[ $("$helper" status | jq -r .kind) == scale ]]
"$helper" revert >/dev/null
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1 ]]
# Orientation uses the same independent rollback, without changing scale/mode.
set_displays "$one"
[[ $("$helper" preview-transform eDP-1 1 | jq -r .kind) == transform ]]
[[ $("$helper" status | jq -r .transform) == 1 ]]
[[ $(jq -r '.[0].transform' "$MOCK_DIR/monitors.json") == 1 ]]
grep -q 'bitdepth = 10' "$MOCK_DIR/calls"
"$helper" revert >/dev/null
[[ $(jq -r '.[0].transform' "$MOCK_DIR/monitors.json") == 0 ]]
"$helper" preview-transform eDP-1 2 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.[0].transform' "$MOCK_DIR/monitors.json") == 2 ]]
set_displays "$one"
"$helper" preview-transform eDP-1 3 >/dev/null
token=$(jq -r .token "$state")
MOCK_FAST=1 "$helper" watchdog "$token"
[[ $(jq -r '.[0].transform' "$MOCK_DIR/monitors.json") == 0 ]]
# A newer external orientation must not be overwritten by a stale revert.
"$helper" preview-transform eDP-1 1 >/dev/null
jq '.[0].transform=2' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" revert >/dev/null
[[ $(jq -r '.[0].transform' "$MOCK_DIR/monitors.json") == 2 ]]
set_displays "$one"
if "$helper" preview-transform eDP-1 0 >/dev/null 2>&1; then echo 'unchanged rotation accepted' >&2; exit 1; fi
if "$helper" preview-transform eDP-1 '1;bad()' >/dev/null 2>&1; then echo 'unsafe rotation accepted' >&2; exit 1; fi
if "$helper" preview-transform eDP-1 4 >/dev/null 2>&1; then echo 'unexpected flip accepted' >&2; exit 1; fi
# Existing flips are preserved and can be rotated without converting them.
jq '.[0].transform=4' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview-transform eDP-1 5 >/dev/null
[[ $(jq -r '.[0].transform' "$MOCK_DIR/monitors.json") == 5 ]]
"$helper" revert >/dev/null
[[ $(jq -r '.[0].transform' "$MOCK_DIR/monitors.json") == 4 ]]
if "$helper" preview-transform eDP-1 1 >/dev/null 2>&1; then echo 'flip removal accepted' >&2; exit 1; fi
# Geometry must remain connected and never overlap when a monitor rotates.
set_displays '[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"},{"name":"DP-1","width":1920,"height":1080,"x":1920,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"}]'
if "$helper" preview-transform eDP-1 1 >/dev/null 2>&1; then echo 'rotation causing a gap accepted' >&2; exit 1; fi
"$helper" preview-transform DP-1 1 >/dev/null
"$helper" revert >/dev/null
set_displays '[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":1,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"},{"name":"DP-1","width":1920,"height":1080,"x":1080,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"}]'
if "$helper" preview-transform eDP-1 0 >/dev/null 2>&1; then echo 'overlapping rotation accepted' >&2; exit 1; fi
set_displays "$one"
jq '.[0].mirrorOf="DP-1"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
if "$helper" preview-transform eDP-1 1 >/dev/null 2>&1; then echo 'mirrored rotation accepted' >&2; exit 1; fi
# Arrangement previews center the selected output on a chosen reference edge.
two='[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"currentFormat":"XRGB8888","mirrorOf":"none"},{"name":"DP-1","width":1920,"height":1080,"x":1920,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"currentFormat":"XRGB8888","mirrorOf":"none"}]'
set_displays "$two"
[[ $("$helper" preview-place DP-1 eDP-1 left | jq -r .kind) == position ]]
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == -1920 ]]
[[ $("$helper" status | jq -r .x) == -1920 ]]
"$helper" revert >/dev/null
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == 1920 ]]
"$helper" preview-place DP-1 eDP-1 above >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == -1080 ]]
set_displays "$two"
"$helper" preview-place DP-1 eDP-1 below >/dev/null
token=$(jq -r .token "$state")
MOCK_FAST=1 "$helper" watchdog "$token"
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == 1920 ]]
[[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == 0 ]]
# An external edit must not be overwritten by rollback of a placement.
"$helper" preview-place DP-1 eDP-1 left >/dev/null
jq '.[1].y=80' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" revert >/dev/null
[[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == 80 ]]
set_displays "$two"
if "$helper" preview-place DP-1 DP-1 left >/dev/null 2>&1; then echo 'same anchor accepted' >&2; exit 1; fi
if "$helper" preview-place DP-1 'eDP-1";bad()' left >/dev/null 2>&1; then echo 'unsafe anchor accepted' >&2; exit 1; fi
if "$helper" preview-place DP-1 eDP-1 diagonal >/dev/null 2>&1; then echo 'bad direction accepted' >&2; exit 1; fi
if "$helper" preview-place DP-1 eDP-1 right >/dev/null 2>&1; then echo 'unchanged position accepted' >&2; exit 1; fi
# Scaled and rotated output dimensions use logical coordinates, not raw pixels.
set_displays '[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1.5,"transform":1,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"currentFormat":"XRGB8888","mirrorOf":"none"},{"name":"DP-1","width":1920,"height":1080,"x":720,"y":0,"scale":1.5,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"currentFormat":"XRGB8888","mirrorOf":"none"}]'
"$helper" preview-place DP-1 eDP-1 left >/dev/null
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == -1280 ]]
[[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == 280 ]]
"$helper" revert >/dev/null
"$helper" preview-place DP-1 eDP-1 left end >/dev/null
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == -1280 ]]
[[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == 560 ]]
"$helper" revert >/dev/null
"$helper" preview-place DP-1 eDP-1 above end >/dev/null
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == -560 ]]
[[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == -720 ]]
"$helper" revert >/dev/null
# Reject overlapping and disconnected topologies with three outputs.
set_displays '[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"},{"name":"DP-1","width":1920,"height":1080,"x":1920,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"},{"name":"DP-2","width":1920,"height":1080,"x":3840,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"}]'
if "$helper" preview-place DP-1 eDP-1 left >/dev/null 2>&1; then echo 'disconnecting placement accepted' >&2; exit 1; fi
if "$helper" preview-place DP-1 eDP-1 right >/dev/null 2>&1; then echo 'unchanged three-output placement accepted' >&2; exit 1; fi
if "$helper" preview-place DP-1 DP-2 right >/dev/null 2>&1; then echo 'disconnecting anchor placement accepted' >&2; exit 1; fi
if "$helper" preview-place DP-2 eDP-1 right >/dev/null 2>&1; then echo 'overlapping placement accepted' >&2; exit 1; fi
"$helper" preview-place DP-2 DP-1 below >/dev/null
"$helper" revert >/dev/null
# A smaller display is centered along the reference edge.
set_displays '[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"},{"name":"DP-1","width":1280,"height":720,"x":1920,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1280x720@60Hz"],"mirrorOf":"none"}]'
"$helper" preview-place DP-1 eDP-1 left >/dev/null
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == -1280 ]]
[[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == 180 ]]
"$helper" revert >/dev/null
# Start, center and end align along the orthogonal logical edge in every direction.
unequal='[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"},{"name":"DP-1","width":1280,"height":720,"x":-1280,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1280x720@60Hz"],"mirrorOf":"none"}]'
while read -r side align x y; do
    set_displays "$unequal"
    "$helper" preview-place DP-1 eDP-1 "$side" "$align" >/dev/null
    [[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == "$x" ]]
    [[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == "$y" ]]
    "$helper" revert >/dev/null
done <<'CASES'
left center -1280 180
left end -1280 360
right start 1920 0
right center 1920 180
right end 1920 360
above start 0 -720
above center 320 -720
above end 640 -720
below start 0 1080
below center 320 1080
below end 640 1080
CASES
set_displays "$unequal"
# The selected display can be larger than the anchor; end alignment is negative.
jq '.[0].width=1280 | .[0].height=720 | .[0].availableModes=["1280x720@60Hz"] | .[1].width=1920 | .[1].height=1080 | .[1].x=1280 | .[1].availableModes=["1920x1080@60Hz"]' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview-place DP-1 eDP-1 left end >/dev/null
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == -1920 ]]
[[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == -360 ]]
"$helper" revert >/dev/null
if "$helper" preview-place DP-1 eDP-1 left 'end";bad()' >/dev/null 2>&1; then echo 'bad alignment accepted' >&2; exit 1; fi
# Alignment cannot overlap another output or break the rest of the layout.
set_displays '[{"name":"eDP-1","width":1920,"height":1080,"x":0,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"},{"name":"DP-1","width":1280,"height":720,"x":1920,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1280x720@60Hz"],"mirrorOf":"none"},{"name":"DP-2","width":1280,"height":720,"x":1920,"y":720,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1280x720@60Hz"],"mirrorOf":"none"}]'
if "$helper" preview-place DP-1 eDP-1 right end >/dev/null 2>&1; then echo 'overlapping aligned placement accepted' >&2; exit 1; fi
# Malformed, duplicated or excessively large topology must fail before IPC.
set_displays "$two"
jq '.[1].name=.[0].name' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
if "$helper" preview-place eDP-1 DP-1 left >/dev/null 2>&1; then echo 'duplicated topology accepted' >&2; exit 1; fi
jq -n '[range(0;17) | {name:("DP-"+tostring),width:1920,height:1080,x:(.*1920),y:0,scale:1,transform:0,refreshRate:60,availableModes:["1920x1080@60Hz"],mirrorOf:"none"}]' > "$MOCK_DIR/monitors.json"
if "$helper" preview-place DP-16 DP-0 left >/dev/null 2>&1; then echo 'oversized topology accepted' >&2; exit 1; fi
# Auto-placed HDMI moves to the origin when the laptop panel goes off.
for decision in keep revert; do
    set_displays "$(jq '.[0].id=1 | .[1].id=2 | .[1].name="HDMI-A-1"' <<< "$two")"
    token=$(MOCK_AUTO_ORIGIN=1 "$helper" preview-disable eDP-1 | jq -er .token)
    [[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == 0 ]]
    "$helper" "$decision" "$token" >/dev/null
    if [[ $decision == keep ]]; then
        token=$("$helper" preview-special-restore eDP-1 | jq -er .token)
        "$helper" keep "$token" >/dev/null
    fi
    jq -e '.[0].disabled==false and .[0].x == -1920 and .[1].x==0' "$MOCK_DIR/monitors.json" >/dev/null
done
# Mirror and disable are guarded, recoverable two-output transactions.
set_displays "$two"
jq '.[0].id=1 | .[1].id=2' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ $("$helper" preview-disable DP-1 | jq -r .kind) == special-disable ]]
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == true ]]
"$helper" revert >/dev/null
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == false ]]
"$helper" preview-disable DP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $("$helper" special-list | jq -r '.entries[0].kind') == disable ]]
"$helper" preview-special-restore DP-1 >/dev/null
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == false ]]
"$helper" revert >/dev/null
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == true ]]
"$helper" preview-special-restore DP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $("$helper" special-list | jq '.entries|length') == 0 ]]
"$helper" preview-mirror DP-1 eDP-1 >/dev/null
[[ $(jq -r '.[1].mirrorOf' "$MOCK_DIR/monitors.json") == 1 ]]
token=$(jq -r .token "$state")
MOCK_FAST=1 "$helper" watchdog "$token"
[[ $(jq -r '.[1].mirrorOf' "$MOCK_DIR/monitors.json") == none ]]
"$helper" preview-mirror DP-1 eDP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $("$helper" special-list | jq -r '.entries[0].kind') == mirror ]]
"$helper" preview-special-restore DP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.[1].mirrorOf' "$MOCK_DIR/monitors.json") == none ]]
if "$helper" preview-mirror DP-1 'eDP-1";bad()' >/dev/null 2>&1; then echo 'unsafe mirror anchor accepted' >&2; exit 1; fi
set_displays "$one"
if "$helper" preview-disable eDP-1 >/dev/null 2>&1; then echo 'last display disabled' >&2; exit 1; fi
# Three outputs: an edge output may be disabled, but not a bridge.
set_displays "$two"
jq '.[0].id=1 | .[1].id=2 | . + [.[1] | .name="DP-2" | .id=3 | .x=3840]' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
if "$helper" preview-disable DP-1 >/dev/null 2>&1; then echo 'disconnecting bridge accepted' >&2; exit 1; fi
"$helper" preview-disable DP-2 >/dev/null
"$helper" revert >/dev/null
[[ $(jq -r '.[2].disabled' "$MOCK_DIR/monitors.json") == false ]]
"$helper" preview-mirror DP-2 eDP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
if "$helper" preview-disable eDP-1 >/dev/null 2>&1; then echo 'mirror source disabled' >&2; exit 1; fi
"$helper" preview-special-restore DP-2 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
# Externally disabled/mirrored outputs can be enabled using a guarded fallback.
set_displays "$two"
jq '.[0].id=1 | .[1].id=2 | .[1].disabled=true' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ $("$helper" special-list | jq -r '.entries[0].name') == DP-1 ]]
"$helper" preview-special-restore DP-1 >/dev/null
"$helper" revert >/dev/null
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == true ]]
"$helper" preview-special-restore DP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == false ]]
jq '.[1].mirrorOf="1"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview-special-restore DP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.[1].mirrorOf' "$MOCK_DIR/monitors.json") == none ]]
# Interrupted special Keep commits are finished instead of being reverted.
set_displays "$two"
jq '.[0].id=1 | .[1].id=2' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview-disable DP-1 >/dev/null
token=$(jq -r .token "$state")
jq '.phase="committing" | .automatic=false' "$state" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$state"
MOCK_FAST=1 "$helper" watchdog "$token"
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == true ]]
[[ $("$helper" special-list | jq -r '.entries[0].name') == DP-1 ]]
"$helper" preview-special-restore DP-1 >/dev/null
token=$(jq -r .token "$state")
jq '.phase="committing" | .automatic=false' "$state" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$state"
rm -f "$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE/special-DP-1.json"
MOCK_FAST=1 "$helper" watchdog "$token"
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == false ]]
[[ $("$helper" special-list | jq '.entries|length') == 0 ]]
# Stale Minimal records no longer block a new valid preview.
"$helper" preview-disable DP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
jq '.[1].disabled=false' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview-disable DP-1 >/dev/null
"$helper" revert >/dev/null
# A rejected special preview remains guarded and can be safely ended.
set_displays "$two"
jq '.[0].id=1 | .[1].id=2' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
touch "$MOCK_DIR/reject"
if "$helper" preview-disable DP-1 >/dev/null 2>&1; then echo 'rejected disable accepted' >&2; exit 1; fi
rm "$MOCK_DIR/reject"
"$helper" revert >/dev/null
[[ $(jq -r '.[1].disabled // false' "$MOCK_DIR/monitors.json") == false ]]
# Refuse stale recovery if another actor changed the surviving display.
set_displays "$two"
jq '.[0].id=1 | .[1].id=2' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview-disable DP-1 >/dev/null
jq '.[0].scale=2' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" revert >/dev/null
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == true ]]
[[ $("$helper" status | jq -r .state) == idle ]]
# Opt-in persistence saves only confirmed changes and only a stable single output.
set_displays "$one"
if "$helper" auto-enable >/dev/null 2>&1; then echo 'incomplete identity accepted' >&2; exit 1; fi
jq '.[0].make="Example" | .[0].model="Panel" | .[0].serial="ABC123"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ $("$helper" auto-enable | jq -r .enabled) == true ]]
"$helper" preview eDP-1 1.5 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r .profile.scale "$XDG_STATE_HOME/minimal/display-auto.json") == 1.5 ]]
# Reverted changes are not saved.
"$helper" preview eDP-1 2 >/dev/null
"$helper" revert >/dev/null
[[ $(jq -r .profile.scale "$XDG_STATE_HOME/minimal/display-auto.json") == 1.5 ]]
# Simulate the next login loading personal defaults, then automatic startup.
jq '.[0].scale=1' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ $("$helper" auto-probe) == eDP-1 ]]
"$ROOT/scripts/display-autostart.sh"
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1.5 ]]
[[ $("$helper" status | jq -r .state) == idle ]]
# Restarting Minimal does not reapply or overwrite a newer same-session edit.
jq '.[0].scale=1' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$ROOT/scripts/display-autostart.sh"
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1 ]]
# A second, even disabled, output prevents automatic restore.
jq '. + [{"name":"DP-2","disabled":true}]' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ -z $("$helper" auto-probe) ]]
if "$helper" preview-auto eDP-1 >/dev/null 2>&1; then echo 'automatic multi-output restore accepted' >&2; exit 1; fi
jq '.[0:1]' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
# Startup failures do not create the once-per-session success marker.
marker="$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE/auto-start.done"
rm -f "$marker"
touch "$MOCK_DIR/inspect-fail"
if "$ROOT/scripts/display-autostart.sh" >/dev/null 2>&1; then echo 'failed inspection reported success' >&2; exit 1; fi
[[ ! -e $marker ]]
rm "$MOCK_DIR/inspect-fail"
"$ROOT/scripts/display-autostart.sh"
[[ -f $marker ]]
# An interrupted persistence update is retried from the committed journal.
"$helper" preview eDP-1 2 >/dev/null
cp "$XDG_STATE_HOME/minimal/display-auto.json" "$MOCK_DIR/good-auto"
printf 'invalid' > "$XDG_STATE_HOME/minimal/display-auto.json"
if "$helper" keep "$(jq -r .token "$state")" >/dev/null 2>&1; then echo 'failed persistence reported success' >&2; exit 1; fi
[[ $(jq -r .phase "$state") == committing ]]
cp "$MOCK_DIR/good-auto" "$XDG_STATE_HOME/minimal/display-auto.json"
[[ $("$helper" status | jq -r .state) == idle ]]
[[ $(jq -r .profile.scale "$XDG_STATE_HOME/minimal/display-auto.json") == 2 ]]
# Restore a known setting for following tests.
"$helper" preview eDP-1 1.5 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
jq '.[0].scale=1' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
# A confirmation must match the transaction token.
"$helper" preview-auto eDP-1 >/dev/null
if "$helper" keep wrongtoken >/dev/null 2>&1; then echo 'wrong preview token accepted' >&2; exit 1; fi
if "$helper" keep >/dev/null 2>&1; then echo 'missing preview token accepted' >&2; exit 1; fi
"$helper" revert >/dev/null
# A replacement monitor with the same connector must not inherit settings.
jq '.[0].scale=1 | .[0].serial="other"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ -z $("$helper" auto-probe) ]]
if "$helper" preview-auto eDP-1 >/dev/null 2>&1; then echo 'stale automatic identity accepted' >&2; exit 1; fi
[[ $("$helper" auto-disable | jq -r .enabled) == false ]]
# Malformed storage is never sourced or overwritten.
printf '%s\n' 'not json' > "$XDG_STATE_HOME/minimal/display-auto.json"
if "$helper" auto-enable >/dev/null 2>&1; then echo 'malformed auto state accepted' >&2; exit 1; fi
[[ $(cat "$XDG_STATE_HOME/minimal/display-auto.json") == 'not json' ]]
[[ $("$helper" auto-disable | jq -r .enabled) == false ]]
# Valid saved data larger than the old 64 KiB limit can still be disabled.
jq -cn '{version:2,layouts:[],padding:("x" * 70000)}' > "$XDG_STATE_HOME/minimal/display-auto.json"
[[ $("$helper" auto-status | jq -r .enabled) == true ]]
"$helper" auto-disable >/dev/null
# Version-one single-display preferences upgrade without losing the undocked layout.
set_displays "$one"
jq '.[0].id=1 | .[0].make="Example" | .[0].model="Panel" | .[0].serial="A"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" auto-enable >/dev/null
set_displays "$two"
jq '.[0].id=1 | .[0].make="Example" | .[0].model="Panel" | .[0].serial="A" |
    .[1].id=2 | .[1].make="Example" | .[1].model="External" | .[1].serial="B"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview DP-1 1.5 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r .version "$XDG_STATE_HOME/minimal/display-auto.json") == 2 ]]
[[ $(jq '.layouts|length' "$XDG_STATE_HOME/minimal/display-auto.json") == 2 ]]
jq -e 'any(.layouts[]; [.outputs[].name]==["eDP-1"]) and any(.layouts[]; [.outputs[].name]==["DP-1","eDP-1"])' "$XDG_STATE_HOME/minimal/display-auto.json" >/dev/null
# Apply saved extended settings after compositor defaults on a matching topology.
jq '.[1].scale=1' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$ROOT/scripts/display-autostart.sh" --hotplug
[[ $(jq -r '.[1].scale' "$MOCK_DIR/monitors.json") == 1.5 ]]
"$helper" auto-disable >/dev/null
# An unrelated dock is preserved together with the old single-display layout.
set_displays "$one"
jq '.[0].id=1 | .[0].make="Example" | .[0].model="Panel" | .[0].serial="A"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" auto-enable >/dev/null
set_displays "$two"
jq '.[0].id=1 | .[0].make="Other" | .[0].model="Dock" | .[0].serial="C" |
    .[1].id=2 | .[1].make="Other" | .[1].model="External" | .[1].serial="D"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview DP-1 1.5 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
jq -e 'any(.layouts[]; .outputs|length==1 and .[0].identity[2]=="A") and any(.layouts[]; .outputs|length==2 and .[0].identity[2]=="D")' "$XDG_STATE_HOME/minimal/display-auto.json" >/dev/null
"$helper" auto-disable >/dev/null
# Free logical coordinates still require a connected, non-overlapping layout.
set_displays "$two"
"$helper" preview-position DP-1 -1920 150 >/dev/null
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == -1920 ]]
[[ $(jq -r '.[1].y' "$MOCK_DIR/monitors.json") == 150 ]]
"$helper" revert >/dev/null
if "$helper" preview-position DP-1 100 100 >/dev/null 2>&1; then echo 'overlapping free position accepted' >&2; exit 1; fi
if "$helper" preview-position DP-1 '0;bad()' 0 >/dev/null 2>&1; then echo 'unsafe position accepted' >&2; exit 1; fi
# Multi-output automatic state includes confirmed mirror/disable settings.
set_displays "$two"
jq '.[0].id=1 | .[0].make="Example" | .[0].model="Panel" | .[0].serial="A" |
    .[1].id=2 | .[1].make="Example" | .[1].model="External" | .[1].serial="B"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ $("$helper" auto-enable | jq -r .enabled) == true ]]
[[ $(jq -r .version "$XDG_STATE_HOME/minimal/display-auto.json") == 2 ]]
"$helper" preview DP-1 1.5 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
"$helper" preview-mirror DP-1 eDP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.layouts[0].outputs[] | select(.name=="DP-1") | .state' "$XDG_STATE_HOME/minimal/display-auto.json") == mirror ]]
# Simulate a fresh session with both outputs extended; auto reapplies mirroring.
jq '.[1].mirrorOf="none" | .[1].scale=1' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
rm -f "$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE/special-DP-1.json"
# The recorded revision must still match before any auto-initiated action.
step=$("$helper" auto-next)
[[ $(jq -r .action <<< "$step") == preview-auto ]]
if MINIMAL_DISPLAY_AUTO_REVISION=$(printf '0%.0s' {1..64}) "$helper" preview-auto DP-1 >/dev/null 2>&1; then echo 'stale auto revision accepted' >&2; exit 1; fi
"$ROOT/scripts/display-autostart.sh" --hotplug
[[ $(jq -r '.[1].mirrorOf' "$MOCK_DIR/monitors.json") == 1 ]]
[[ $(jq -r '.[1].scale' "$MOCK_DIR/monitors.json") == 1.5 ]]
# A matching mirror can reconstruct its saved recovery state in a new session.
rm -f "$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE/special-DP-1.json"
[[ $("$helper" auto-next | jq -r .action) == "done" ]]
"$helper" preview-special-restore DP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.[1].scale' "$MOCK_DIR/monitors.json") == 1.5 ]]
[[ $(jq -r '.layouts[0].outputs[] | select(.name=="DP-1") | .state' "$XDG_STATE_HOME/minimal/display-auto.json") == extended ]]
"$helper" preview-disable DP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.layouts[0].outputs[] | select(.name=="DP-1") | .state' "$XDG_STATE_HOME/minimal/display-auto.json") == disable ]]
jq '.[1].disabled=false' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
rm -f "$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE/special-DP-1.json"
"$ROOT/scripts/display-autostart.sh" --hotplug
[[ $(jq -r '.[1].disabled' "$MOCK_DIR/monitors.json") == true ]]
# Changed physical identities and malformed data must not be automatically applied.
jq '.[1].disabled=false | .[1].serial="replacement"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ $("$helper" auto-next | jq -r .action) == "done" ]]
"$helper" auto-disable >/dev/null
# An inactive mirror source must never count as a restored layout.
set_displays "$two"
jq '.[0].id=1 | .[0].make="Example" | .[0].model="Panel" | .[0].serial="A" |
    .[1].id=2 | .[1].make="Example" | .[1].model="External" | .[1].serial="B" |
    . + [.[1] | .name="DP-2" | .id=3 | .x=3840 | .serial="C"]' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" auto-enable >/dev/null
"$helper" preview-mirror DP-2 eDP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
jq '.[0].disabled=true' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ $("$helper" auto-next | jq -r .action) != "done" ]]
"$helper" auto-disable >/dev/null
rm -f "$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE/special-DP-2.json"
# Saved per-output presets are private data, never personal monitor rules.
set_displays "$one"
mkdir -p "$XDG_STATE_HOME/minimal"
printf 'personal monitor rules\n' > "$XDG_STATE_HOME/minimal/monitors.lua"
[[ $("$helper" profile-get eDP-1 | jq -r .state) == absent ]]
[[ $("$helper" profile-save eDP-1 | jq -r .state) == saved ]]
profiles="$XDG_STATE_HOME/minimal/display-profiles.json"
[[ $(stat -c %a "$profiles") == 600 ]]
# A stale UI confirmation must not overwrite or delete a newer preset.
revision=$("$helper" profile-get eDP-1 | jq -r .revision)
jq '.profiles["eDP-1"].scale=1.25' "$profiles" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$profiles"
if "$helper" profile-save eDP-1 "$revision" >/dev/null 2>&1; then echo 'stale save accepted' >&2; exit 1; fi
if "$helper" profile-delete eDP-1 "$revision" >/dev/null 2>&1; then echo 'stale delete accepted' >&2; exit 1; fi
"$helper" profile-save eDP-1 "$("$helper" profile-get eDP-1 | jq -r .revision)" >/dev/null
grep -qx 'personal monitor rules' "$XDG_STATE_HOME/minimal/monitors.lua"
if "$helper" preview-profile eDP-1 >/dev/null 2>&1; then echo 'unchanged preset accepted' >&2; exit 1; fi
jq '.[0].scale=1.5' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
[[ $("$helper" preview-profile eDP-1 | jq -r .kind) == profile ]]
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1 ]]
# The watchdog must not inherit and hold the profile-file lock.
timeout 2 "$helper" profile-get eDP-1 >/dev/null
if "$helper" profile-save eDP-1 >/dev/null 2>&1; then echo 'profile changed during preview' >&2; exit 1; fi
"$helper" revert >/dev/null
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1.5 ]]
"$helper" preview-profile eDP-1 >/dev/null
"$helper" keep "$(jq -r .token "$state")" >/dev/null
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1 ]]
[[ $(HYPRLAND_INSTANCE_SIGNATURE=another-session "$helper" profile-get eDP-1 | jq -r .state) == saved ]]
[[ $("$helper" profile-delete eDP-1 | jq -r .state) == absent ]]
# A saved mode is previewed and reverted as part of the same transaction.
set_displays "$modes"
"$helper" profile-save eDP-1 >/dev/null
jq '.[0].width=1280 | .[0].height=720' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview-profile eDP-1 >/dev/null
[[ $(jq -r '.[0].width' "$MOCK_DIR/monitors.json") == 1920 ]]
"$helper" revert >/dev/null
[[ $(jq -r '.[0].width' "$MOCK_DIR/monitors.json") == 1280 ]]
# A different monitor at the same connector cannot claim the saved profile.
jq '.[0].serial="changed-display"' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
if "$helper" preview-profile eDP-1 >/dev/null 2>&1; then echo 'mismatched identity accepted' >&2; exit 1; fi
# A preset cannot introduce arbitrary Lua, invalid modes or unsupported depth.
set_displays "$modes"
jq '.profiles["eDP-1"].mode="1920x1080@60Hz\";bad()"' "$profiles" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$profiles"
if "$helper" preview-profile eDP-1 >/dev/null 2>&1; then echo 'unsafe saved mode accepted' >&2; exit 1; fi
# Malformed persisted coordinates cannot be injected into a monitor rule.
"$helper" profile-save eDP-1 >/dev/null
jq '.profiles["eDP-1"].x="0x0\";bad()"' "$profiles" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$profiles"
if "$helper" preview-profile eDP-1 >/dev/null 2>&1; then echo 'unsafe saved coordinates accepted' >&2; exit 1; fi
# A saved position is previewed only if the whole current topology is safe.
set_displays "$two"
"$helper" profile-save DP-1 >/dev/null
jq '.[1].x=-1920' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
"$helper" preview-profile DP-1 >/dev/null
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == 1920 ]]
"$helper" revert >/dev/null
[[ $(jq -r '.[1].x' "$MOCK_DIR/monitors.json") == -1920 ]]
jq '. + [{"name":"DP-2","width":1920,"height":1080,"x":1920,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1920x1080@60Hz"],"mirrorOf":"none"}]' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
if "$helper" preview-profile DP-1 >/dev/null 2>&1; then echo 'overlapping saved layout accepted' >&2; exit 1; fi
# A preset changing both size and position must validate the proposed size,
# not the currently active size when checking neighboring outputs.
set_displays "$two"
"$helper" profile-save DP-1 >/dev/null
jq '.[1].width=1280 | .[1].height=720 | .[1].x=-1280 | .[1].availableModes += ["1280x720@60Hz"] |
  . + [{"name":"DP-2","width":1280,"height":720,"x":3200,"y":0,"scale":1,"transform":0,"refreshRate":60,"availableModes":["1280x720@60Hz"],"mirrorOf":"none"}]' "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"; mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
if "$helper" preview-profile DP-1 >/dev/null 2>&1; then echo 'profile with overlapping proposed dimensions accepted' >&2; exit 1; fi
# Concurrent writers share the profile lock and preserve both entries.
set_displays "$two"
"$helper" profile-save eDP-1 >/dev/null & first=$!
HYPRLAND_INSTANCE_SIGNATURE=another-session "$helper" profile-save DP-1 >/dev/null & second=$!
wait "$first"; wait "$second"
[[ $(jq '.profiles | has("eDP-1") and has("DP-1")' "$profiles") == true ]]
# Unknown or symlinked personal data is never overwritten.
printf '{"version":99,"profiles":{}}\n' > "$profiles"
cp "$profiles" "$MOCK_DIR/before"
if "$helper" profile-save eDP-1 >/dev/null 2>&1; then echo 'unknown data file overwritten' >&2; exit 1; fi
cmp "$profiles" "$MOCK_DIR/before"
rm "$profiles"
printf 'personal data\n' > "$MOCK_DIR/personal"
ln -s "$MOCK_DIR/personal" "$profiles"
if "$helper" profile-save eDP-1 >/dev/null 2>&1; then echo 'symlinked profile accepted' >&2; exit 1; fi
grep -qx 'personal data' "$MOCK_DIR/personal"
rm "$profiles"
printf 'Display transaction tests passed.\n'
