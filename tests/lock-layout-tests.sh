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
printf '%s\n' "$MINIMAL_LOCK_LAYOUT_SCALE" > "$LOCK_TEST_DIR/scale"
printf '%s\n' "$MINIMAL_LOCK_REDUCED_MOTION" > "$LOCK_TEST_DIR/reduced-motion"
if [ "$#" -eq 2 ]; then cp "$2" "$LOCK_TEST_DIR/rendered"; fi
exit "${LOCK_RESULT:-0}"
MOCK
chmod +x "$tmp/bin/"*
export MOCK_MONITORS='[{"name":"eDP-1","x":0,"y":0,"width":800,"height":500,"scale":1,"transform":0}]'
[[ $("$ROOT/scripts/lock-layout.sh" scale) == 0.769 ]]
"$ROOT/scripts/lock-layout.sh" render 0.5 "$ROOT/hypr/hyprlock.conf" > "$tmp/render"
grep -q '^  size = 160, 22$' "$tmp/render"
grep -q '^  font_size = 120$' "$tmp/render"  # the 240pt day number at half scale
grep -q '^  position = 0, -88$' "$tmp/render"
grep -q '^  onclick = .*lock-confirm.sh suspend$' "$tmp/render"
grep -q '^  onclick = .*lock-confirm.sh logout$' "$tmp/render"
[[ $(grep -c '^  onclick = ' "$tmp/render") == 4 ]]
grep -q '^input-field {' "$tmp/render"
"$ROOT/scripts/lock-layout.sh" render 1 "$ROOT/hypr/hyprlock.conf" true > "$tmp/reduced"
grep -q '^  enabled = false$' "$tmp/reduced"
grep -q '^  font_size = 240$' "$tmp/reduced"
# Validate control geometry at the user's resolution and scaled small displays.
"$ROOT/scripts/lock-layout.sh" render 0.769 "$ROOT/hypr/hyprlock.conf" > "$tmp/scaled-0769"
python3 - "$ROOT/hypr/hyprlock.conf" "$tmp/scaled-0769" "$tmp/render" <<'PYGEOM'
import re, sys

def widgets(text, kind):
    return [dict(re.findall(r'^[ \t]*(\w+)[ \t]*=[ \t]*(.*?)[ \t]*$', body, re.M))
            for body in re.findall(r'^' + kind + r' \{\n(.*?)^\}', text, re.M | re.S)]

def pair(text):
    return tuple(int(part.strip()) for part in text.split(','))

def box(widget, w, h):
    sw, sh = pair(widget['size'])
    x, y = pair(widget['position'])
    left = x if widget['halign'] == 'left' else w + x - sw if widget['halign'] == 'right' else w / 2 + x - sw / 2
    bottom = y if widget['valign'] == 'bottom' else h + y - sh if widget['valign'] == 'top' else h / 2 + y - sh / 2
    return left, bottom, left + sw, bottom + sh

for path, width, height in zip(sys.argv[1:], (1366, 800, 400), (768, 500, 325)):
    text = open(path, encoding='utf-8').read()
    # Decorative shapes (the hairline under the time) have no onclick; the
    # four transparent power hitboxes are the only clickable shapes.
    shapes = [shape for shape in widgets(text, 'shape') if 'onclick' in shape]
    assert len(shapes) == 4
    hitboxes = [box(shape, width, height) for shape in shapes]
    field = box(widgets(text, 'input-field')[0], width, height)
    for left, bottom, right, top in (field, *hitboxes):
        assert 0 <= left < right <= width and 0 <= bottom < top <= height, (path, left, bottom, right, top)
    # The four transparent hitboxes must tile the old 224x58 tab area: no
    # dead padding, no overlap that would fire two actions from one click.
    assert all('onclick' in shape for shape in shapes), path
    for first, second in zip(hitboxes, hitboxes[1:]):
        assert first[2] == second[0], (path, first, second)
    left = hitboxes[0][0]
    right = hitboxes[-1][2]
    bottom = min(box[1] for box in hitboxes)
    top = max(box[3] for box in hitboxes)
    cell_w = hitboxes[0][2] - hitboxes[0][0]
    cell_h = hitboxes[0][3] - hitboxes[0][1]
    # The row stays four equal cells wide, right-aligned 40/56 of a cell from
    # the screen edge and bottom-aligned 40/58 of a cell from the bottom.
    assert right - left == 4 * cell_w, (path, hitboxes)
    assert right == width - round(cell_w * 40 / 56), (path, width, hitboxes)
    assert bottom == round(cell_h * 40 / 58) and top == bottom + cell_h, (path, hitboxes)
PYGEOM
# Old shipped layouts receive the new design at launch without being edited;
# preserve the installed palette and expand HOME exactly as the installer did.
legacy="$ROOT/hypr/legacy/hyprlock-v1.conf"
sed "s|\$HOME|$HOME|g; s/rgb(165, 216, 200)/rgb(1, 2, 3)/" "$legacy" > "$tmp/old-config"
cp "$tmp/old-config" "$tmp/old-before"
"$ROOT/scripts/lock-layout.sh" upgrade "$tmp/old-config" "$legacy" "$ROOT/hypr/hyprlock.conf" > "$tmp/upgraded"
grep -Fxq '# MINIMAL-RESPONSIVE-LAYOUT-V2' "$tmp/upgraded"
grep -Fxq '$accent   = rgb(1, 2, 3)' "$tmp/upgraded"
grep -Fxq '# >>> MINIMAL PALETTE' "$tmp/upgraded" && grep -Fxq '# <<< MINIMAL PALETTE' "$tmp/upgraded"
if grep -q 'ZENITH' "$tmp/upgraded"; then fail 'upgraded lock layout still mentions ZENITH'; fi
grep -Fq "$HOME/.cache/minimal/wall.lock.png" "$tmp/upgraded"
cmp "$tmp/old-config" "$tmp/old-before"
"$ROOT/scripts/lock-layout.sh" render 0.5 "$tmp/upgraded" true > "$tmp/upgraded-scaled"
grep -q '^  enabled = false$' "$tmp/upgraded-scaled"
grep -q '^  size = 160, 22$' "$tmp/upgraded-scaled"
# Never substitute a user's changed layout, a malformed palette or symlink.
printf '# my customization\n' >> "$tmp/old-config"
if "$ROOT/scripts/lock-layout.sh" upgrade "$tmp/old-config" "$legacy" "$ROOT/hypr/hyprlock.conf" > /dev/null; then fail 'custom layout was replaced'; fi
# V1 predates the rename, so its palette markers carry the old name.
sed '/# <<< ZENITH PALETTE/d' "$tmp/old-before" > "$tmp/bad-palette"
if "$ROOT/scripts/lock-layout.sh" upgrade "$tmp/bad-palette" "$legacy" "$ROOT/hypr/hyprlock.conf" > /dev/null; then fail 'malformed palette was accepted'; fi
ln -s "$tmp/old-before" "$tmp/old-link"
if "$ROOT/scripts/lock-layout.sh" upgrade "$tmp/old-link" "$legacy" "$ROOT/hypr/hyprlock.conf" > /dev/null; then fail 'symlinked layout was replaced'; fi
if "$ROOT/scripts/lock-layout.sh" render 0.5 /dev/null > /dev/null 2>&1; then echo 'unrecognized config accepted' >&2; exit 1; fi
{ cat "$ROOT/hypr/hyprlock.conf"; printf 'source = relative.conf\n'; } > "$tmp/sourced"
if "$ROOT/scripts/lock-layout.sh" render 0.5 "$tmp/sourced" > /dev/null 2>&1; then echo 'sourced config accepted' >&2; exit 1; fi
sed 's/position = 0, -176/position = $custom, -176/' "$ROOT/hypr/hyprlock.conf" > "$tmp/custom"
if "$ROOT/scripts/lock-layout.sh" render 0.5 "$tmp/custom" > /dev/null 2>&1; then echo 'unsupported geometry accepted' >&2; exit 1; fi
[[ $(MINIMAL_LOCK_LAYOUT_SCALE=0.769 MINIMAL_HOVER_POS=765,440 sh "$ROOT/scripts/lock-hover.sh" state) == 4 ]]
export MOCK_MONITORS='[{"name":"one","width":1920,"height":1080,"scale":1,"transform":0},{"name":"rotated","width":1200,"height":800,"scale":2,"transform":1}]'
[[ $("$ROOT/scripts/lock-layout.sh" scale) == 0.5 ]]
export MOCK_MONITORS='[{"name":"valid","width":800,"height":500,"scale":1,"transform":0},{"name":"bad","width":800,"height":500,"scale":0,"transform":0}]'
if "$ROOT/scripts/lock-layout.sh" scale >/dev/null 2>&1; then echo 'invalid monitor data accepted' >&2; exit 1; fi
export MOCK_MONITORS='[{"name":"eDP-1","x":0,"y":0,"width":800,"height":500,"scale":1,"transform":0}]'
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/lock.sh" "$ROOT/scripts/lock-layout.sh" "$tmp/wrapper/scripts/"
mkdir -p "$tmp/wrapper/hypr/legacy"
cp "$ROOT/hypr/hyprlock.conf" "$tmp/wrapper/hypr/"
cp "$legacy" "$tmp/wrapper/hypr/legacy/"
for s in lock-avatar.sh lock-status.sh lock-day.sh; do printf '#!/bin/sh\nexit 0\n' > "$tmp/wrapper/scripts/$s"; done
printf '#!/bin/sh\nexec sleep 10\n' > "$tmp/wrapper/scripts/lock-hover.sh"
chmod +x "$tmp/wrapper/scripts/"*
cp "$ROOT/hypr/hyprlock.conf" "$XDG_CONFIG_HOME/hypr/hyprlock.conf"
sh "$tmp/wrapper/scripts/lock.sh"
grep -q '^--config .*/minimal-lock-layout\.' "$tmp/args"
[[ $(cat "$tmp/scale") == 0.769 ]]
grep -q '^input-field {' "$tmp/rendered"
[[ -z $(find "$XDG_RUNTIME_DIR" -name 'minimal-lock-layout.*.conf' -print) ]]
# An installed, unchanged V1 is upgraded in a private file, even at full scale.
export MOCK_MONITORS='[{"name":"eDP-1","x":0,"y":0,"width":1366,"height":768,"scale":1,"transform":0}]'
cp "$tmp/old-before" "$XDG_CONFIG_HOME/hypr/hyprlock.conf"
sh "$tmp/wrapper/scripts/lock.sh"
grep -q '^--config .*/minimal-lock-upgrade\.' "$tmp/args"
grep -Fxq '# MINIMAL-RESPONSIVE-LAYOUT-V2' "$tmp/rendered"
grep -Fxq '$accent   = rgb(1, 2, 3)' "$tmp/rendered"
cmp "$tmp/old-before" "$XDG_CONFIG_HOME/hypr/hyprlock.conf"
[[ -z $(find "$XDG_RUNTIME_DIR" -name 'minimal-lock-upgrade.*' -print) ]]
# The installer normally links scripts into XDG_CONFIG_HOME.
mkdir -p "$XDG_CONFIG_HOME/minimal"
ln -s "$tmp/wrapper/scripts" "$XDG_CONFIG_HOME/minimal/scripts"
sh "$XDG_CONFIG_HOME/minimal/scripts/lock.sh"
grep -Fxq '# MINIMAL-RESPONSIVE-LAYOUT-V2' "$tmp/rendered"
[[ -z $(find "$XDG_RUNTIME_DIR" -name 'minimal-lock-upgrade.*' -print) ]]
# Reduced motion also produces a temporary config at full-size resolution.
export MOCK_MONITORS='[{"name":"eDP-1","x":0,"y":0,"width":1920,"height":1080,"scale":1,"transform":0}]'
mkdir -p "$XDG_CONFIG_HOME/minimal"
printf '{"appearance":{"reducedMotion":true}}\n' > "$XDG_CONFIG_HOME/minimal/settings.json"
sh "$tmp/wrapper/scripts/lock.sh"
[[ $(cat "$tmp/scale") == 1 ]]
[[ $(cat "$tmp/reduced-motion") == true ]]
grep -q '^  enabled = false$' "$tmp/rendered"
# Unknown personal configs use Hyprlock defaults unchanged.
export MOCK_MONITORS='[{"name":"eDP-1","x":0,"y":0,"width":800,"height":500,"scale":1,"transform":0}]'
printf 'personal config\n' > "$XDG_CONFIG_HOME/hypr/hyprlock.conf"
sh "$tmp/wrapper/scripts/lock.sh"
[[ ! -s "$tmp/args" || $(cat "$tmp/args") == '' ]]
[[ $(cat "$tmp/scale") == 1 ]]
echo 'Lock layout tests passed.'
