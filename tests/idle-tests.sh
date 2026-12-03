#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
source "$ROOT/tests/lib.sh"
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/runtime" "$tmp/config with spaces/hypr"
export XDG_CONFIG_HOME="$tmp/config with spaces" XDG_RUNTIME_DIR="$tmp/runtime"
export IDLE_TRACE="$tmp/trace" PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/brightnessctl" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$IDLE_TRACE"
case "$*" in
    '--machine-readable info') echo 'panel,backlight,75,75%,100' ;;
    '-s set 10%') [[ ${FAIL_DIM:-0} != 1 ]] ;;
    '-r') [[ ${FAIL_RESTORE:-0} != 1 ]] ;;
    *) exit 2 ;;
esac
MOCK
for cmd in pkill setsid; do
    printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/$cmd"
done
chmod +x "$tmp/bin/"*

section 'automatic dim and restore'
bash "$ROOT/scripts/idlectl.sh" dim 10
[[ $(cat "$XDG_RUNTIME_DIR/zenith/idle-brightness-before") == 75 ]]
read -r op timestamp target < "$XDG_RUNTIME_DIR/zenith/idle-brightness"
[[ $op == dim && $target == 10 && $timestamp =~ ^[0-9]+$ ]]
[[ $(stat -c %a "$XDG_RUNTIME_DIR/zenith/idle-brightness") == 600 ]]
bash "$ROOT/scripts/idlectl.sh" restore
read -r op timestamp target < "$XDG_RUNTIME_DIR/zenith/idle-brightness"
[[ $op == restore && $target == 75 ]]
[[ ! -e $XDG_RUNTIME_DIR/zenith/idle-brightness-before ]]
grep -Fxq -- '-s set 10%' "$IDLE_TRACE"
grep -Fxq -- '-r' "$IDLE_TRACE"
if FAIL_DIM=1 bash "$ROOT/scripts/idlectl.sh" dim 10; then fail 'failed dim accepted'; fi
[[ ! -e $XDG_RUNTIME_DIR/zenith/idle-brightness && ! -e $XDG_RUNTIME_DIR/zenith/idle-brightness-before ]]
if bash "$ROOT/scripts/idlectl.sh" dim 99 2>/dev/null; then fail 'invalid percentage accepted'; fi

section 'generated and migrated managed policy'
bash "$ROOT/scripts/idlectl.sh" apply 30 60 90 120 180 10 >/dev/null
config="$XDG_CONFIG_HOME/hypr/hypridle.conf"
grep -Fq 'config\ with\ spaces/zenith/scripts/idlectl.sh dim 10' "$config"
grep -Fq 'idlectl.sh restore' "$config"
cat > "$config" <<'CONF'
# ZENITH-MANAGED-IDLE
# custom lines must survive
listener {
  timeout = 300
  on-timeout = brightnessctl -s set 10%
  on-resume = brightnessctl -r
}
listener {
  on-timeout = my-personal-action
  on-resume = brightnessctl -r
}
CONF
chmod 640 "$config"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
grep -Fq 'idlectl.sh dim 10' "$config"
grep -Fq 'on-timeout = my-personal-action' "$config"
[[ $(stat -c %a "$config") == 640 ]]
cp "$config" "$tmp/expected"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
cmp "$tmp/expected" "$config"
# Never alter a symlink, or a non-managed personal config.
printf 'on-timeout = personal\n' > "$tmp/personal"
rm "$config"; ln -s "$tmp/personal" "$config"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
[[ -L $config ]] && grep -Fxq 'on-timeout = personal' "$tmp/personal"
rm "$config"; printf 'personal config\n' > "$config"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
grep -Fxq 'personal config' "$config"
section 'OSD marker matching and consumption'
if command -v node >/dev/null 2>&1; then
ROOT="$ROOT" node <<'JS'
const fs = require('fs'), vm = require('vm'), assert = require('assert');
const text = fs.readFileSync(process.env.ROOT + '/services/BrightnessService.qml', 'utf8');
const start = text.indexOf('function managedOperationIsCurrent('), end = text.indexOf('function parseInfo(', start);
assert(start >= 0 && end > start);
const code = text.slice(start, end)
  .replace(/function (\w+)\(([^)]*)\): (?:void|bool)/g, 'function $1($2)')
  .replace(/(\w+): (?:int|string)/g, '$1');
const ctx = {managedOperation:'', managedOperationAt:0, managedTarget:-1,
  managedMarker:'', lastConsumedMarker:''};
vm.createContext(ctx); vm.runInContext(code, ctx);
const now = Math.floor(Date.now()/1000);
const dim = `dim ${now} 10`;
ctx.loadManagedOperation(dim);
assert.equal(ctx.managedOperationIsCurrent(50), false, 'manual changes must remain visible');
assert.equal(ctx.managedOperationIsCurrent(10), true);
assert.equal(ctx.managedOperationIsCurrent(10), false, 'marker consumed only once');
ctx.loadManagedOperation(dim);
assert.equal(ctx.managedOperationIsCurrent(10), false, 'reloading must not resurrect a marker');
ctx.loadManagedOperation(`restore ${now} 75`);
assert.equal(ctx.managedOperationIsCurrent(75), true);
ctx.loadManagedOperation(`dim ${now-20} 10`);
assert.equal(ctx.managedOperationIsCurrent(10), false, 'stale marker');
ctx.loadManagedOperation(`dim ${now+20} 10`);
assert.equal(ctx.managedOperationIsCurrent(10), false, 'future marker');
ctx.loadManagedOperation(`invalid ${now} 10`);
assert.equal(ctx.managedOperationIsCurrent(10), false, 'invalid action');
ctx.loadManagedOperation(`dim ${now}`);
assert.equal(ctx.managedOperationIsCurrent(10), false, 'missing target');
JS
else
    skip 'node not installed: brightness OSD marker logic'
fi
echo 'Idle policy and brightness tests passed.'
