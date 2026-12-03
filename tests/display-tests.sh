#!/usr/bin/env bash
# Isolated Hyprland double; never talks to the real compositor.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/runtime" "$tmp/mock"
export XDG_RUNTIME_DIR="$tmp/runtime" HYPRLAND_INSTANCE_SIGNATURE=unit-test MOCK_DIR="$tmp/mock"
export PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  '-j monitors') cat "$MOCK_DIR/monitors.json" ;;
  'eval '*)
    printf '%s\n' "$2" >> "$MOCK_DIR/calls"
    [[ ! -f "$MOCK_DIR/reject" ]] || { echo 'error'; exit 1; }
    [[ ! -f "$MOCK_DIR/ignore" ]] || { echo ok; exit 0; }
    name=$(sed -n 's/.*output = "\([^"]*\)".*/\1/p' <<< "$2")
    scale=$(sed -n 's/.*scale = \([0-9.]*\).*/\1/p' <<< "$2")
    jq --arg name "$name" --argjson scale "$scale" 'map(if .name==$name then .scale=$scale else . end)' \
      "$MOCK_DIR/monitors.json" > "$MOCK_DIR/next"
    mv "$MOCK_DIR/next" "$MOCK_DIR/monitors.json"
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
[[ $("$helper" keep | jq -r .state) == idle ]]
[[ $(jq -r '.[0].scale' "$MOCK_DIR/monitors.json") == 1.25 ]]
set_displays "$one"
"$helper" preview eDP-1 1.5 >/dev/null
# An independent watchdog restores even if the UI disappears.
state="$XDG_RUNTIME_DIR/zenith-display-$HYPRLAND_INSTANCE_SIGNATURE/preview.json"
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
if "$helper" keep >/dev/null 2>&1; then echo 'expired preview accepted' >&2; exit 1; fi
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
printf 'Display scale transaction tests passed.\n'
