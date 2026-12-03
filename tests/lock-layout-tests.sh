#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/config" XDG_RUNTIME_DIR="$tmp/runtime"
export PATH="$tmp/bin:$PATH" LOCK_TEST_DIR="$tmp"
mkdir -p "$HOME" "$tmp/bin" "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME/hypr" "$tmp/wrapper/scripts" "$tmp/wrapper/build"
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/bin/sh
case "$*" in 'monitors -j'|'-j monitors all') printf '%s\n' "$MOCK_MONITORS";; *) exit 1;; esac
MOCK
cat > "$tmp/bin/hyprlock" <<'MOCK'
#!/bin/sh
printf '%s\n' "$*" > "$LOCK_TEST_DIR/args"
printf '%s\n' "$ZENITH_LOCK_LAYOUT_SCALE" > "$LOCK_TEST_DIR/scale"
if [ "$#" -eq 2 ]; then cp "$2" "$LOCK_TEST_DIR/rendered"; fi
exit "${LOCK_RESULT:-0}"
MOCK
chmod +x "$tmp/bin/"*
export MOCK_MONITORS='[{"name":"eDP-1","x":0,"y":0,"width":800,"height":500,"scale":1,"transform":0}]'
[[ $("$ROOT/scripts/lock-layout.sh" scale) == 0.769 ]]
"$ROOT/scripts/lock-layout.sh" render 0.5 "$ROOT/hypr/hyprlock.conf" > "$tmp/render"
grep -q '^  size = 186, 109$' "$tmp/render"
grep -q '^  font_size = 56$' "$tmp/render"
grep -q '^  position = 0, -88$' "$tmp/render"
grep -q '^  onclick = systemctl suspend$' "$tmp/render"
grep -q '^input-field {' "$tmp/render"
"$ROOT/scripts/lock-layout.sh" render 1 "$ROOT/hypr/hyprlock.conf" true > "$tmp/reduced"
grep -q '^  enabled = false$' "$tmp/reduced"
grep -q '^  font_size = 112$' "$tmp/reduced"
if "$ROOT/scripts/lock-layout.sh" render 0.5 /dev/null > /dev/null 2>&1; then echo 'unrecognized config accepted' >&2; exit 1; fi
{ cat "$ROOT/hypr/hyprlock.conf"; printf 'source = relative.conf\n'; } > "$tmp/sourced"
if "$ROOT/scripts/lock-layout.sh" render 0.5 "$tmp/sourced" > /dev/null 2>&1; then echo 'sourced config accepted' >&2; exit 1; fi
sed 's/position = 0, -176/position = $custom, -176/' "$ROOT/hypr/hyprlock.conf" > "$tmp/custom"
if "$ROOT/scripts/lock-layout.sh" render 0.5 "$tmp/custom" > /dev/null 2>&1; then echo 'unsupported geometry accepted' >&2; exit 1; fi
[[ $(ZENITH_LOCK_LAYOUT_SCALE=0.769 ZENITH_HOVER_POS=765,440 sh "$ROOT/scripts/lock-hover.sh" state) == 4 ]]
export MOCK_MONITORS='[{"name":"one","width":1920,"height":1080,"scale":1,"transform":0},{"name":"rotated","width":1200,"height":800,"scale":2,"transform":1}]'
[[ $("$ROOT/scripts/lock-layout.sh" scale) == 0.5 ]]
export MOCK_MONITORS='[{"name":"valid","width":800,"height":500,"scale":1,"transform":0},{"name":"bad","width":800,"height":500,"scale":0,"transform":0}]'
if "$ROOT/scripts/lock-layout.sh" scale >/dev/null 2>&1; then echo 'invalid monitor data accepted' >&2; exit 1; fi
export MOCK_MONITORS='[{"name":"eDP-1","x":0,"y":0,"width":800,"height":500,"scale":1,"transform":0}]'
cp "$ROOT/scripts/lock.sh" "$ROOT/scripts/lock-layout.sh" "$tmp/wrapper/scripts/"
for s in lock-avatar.sh lock-status.sh; do printf '#!/bin/sh\nexit 0\n' > "$tmp/wrapper/scripts/$s"; done
printf '#!/bin/sh\nexec sleep 10\n' > "$tmp/wrapper/scripts/lock-hover.sh"
chmod +x "$tmp/wrapper/scripts/"*
cp "$ROOT/hypr/hyprlock.conf" "$XDG_CONFIG_HOME/hypr/hyprlock.conf"
sh "$tmp/wrapper/scripts/lock.sh"
grep -q '^--config .*/zenith-lock-layout\.' "$tmp/args"
[[ $(cat "$tmp/scale") == 0.769 ]]
grep -q '^input-field {' "$tmp/rendered"
[[ -z $(find "$XDG_RUNTIME_DIR" -name 'zenith-lock-layout.*.conf' -print) ]]
# Reduced motion also produces a temporary config at full-size resolution.
export MOCK_MONITORS='[{"name":"eDP-1","x":0,"y":0,"width":1920,"height":1080,"scale":1,"transform":0}]'
mkdir -p "$XDG_CONFIG_HOME/zenith"
printf '{"appearance":{"reducedMotion":true}}\n' > "$XDG_CONFIG_HOME/zenith/settings.json"
sh "$tmp/wrapper/scripts/lock.sh"
[[ $(cat "$tmp/scale") == 1 ]]
grep -q '^  enabled = false$' "$tmp/rendered"
# Unknown personal configs use Hyprlock defaults unchanged.
export MOCK_MONITORS='[{"name":"eDP-1","x":0,"y":0,"width":800,"height":500,"scale":1,"transform":0}]'
printf 'personal config\n' > "$XDG_CONFIG_HOME/hypr/hyprlock.conf"
sh "$tmp/wrapper/scripts/lock.sh"
[[ ! -s "$tmp/args" || $(cat "$tmp/args") == '' ]]
[[ $(cat "$tmp/scale") == 1 ]]
echo 'Lock layout tests passed.'
