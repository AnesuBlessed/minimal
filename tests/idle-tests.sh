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
    printf '#!/bin/sh\nprintf "%s %%s\\n" "$*" >> "$IDLE_TRACE"\n' "$cmd" > "$tmp/bin/$cmd"
done
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/pgrep"
chmod +x "$tmp/bin/"*

section 'automatic dim and restore'
bash "$ROOT/scripts/idlectl.sh" dim 10
[[ $(cat "$XDG_RUNTIME_DIR/minimal/idle-brightness-before") == 75 ]]
read -r op timestamp target < "$XDG_RUNTIME_DIR/minimal/idle-brightness"
[[ $op == dim && $target == 10 && $timestamp =~ ^[0-9]+$ ]]
[[ $(stat -c %a "$XDG_RUNTIME_DIR/minimal/idle-brightness") == 600 ]]
bash "$ROOT/scripts/idlectl.sh" restore
read -r op timestamp target < "$XDG_RUNTIME_DIR/minimal/idle-brightness"
[[ $op == restore && $target == 75 ]]
[[ ! -e $XDG_RUNTIME_DIR/minimal/idle-brightness-before ]]
grep -Fxq -- '-s set 10%' "$IDLE_TRACE"
grep -Fxq -- '-r' "$IDLE_TRACE"
if FAIL_DIM=1 bash "$ROOT/scripts/idlectl.sh" dim 10; then fail 'failed dim accepted'; fi
[[ ! -e $XDG_RUNTIME_DIR/minimal/idle-brightness && ! -e $XDG_RUNTIME_DIR/minimal/idle-brightness-before ]]
if bash "$ROOT/scripts/idlectl.sh" dim 99 2>/dev/null; then fail 'invalid percentage accepted'; fi

section 'generated and migrated managed policy'
bash "$ROOT/scripts/idlectl.sh" apply 30 60 90 120 180 10 >/dev/null
config="$XDG_CONFIG_HOME/hypr/hypridle.conf"
grep -Fq 'config\ with\ spaces/minimal/scripts/idlectl.sh dim 10' "$config"
grep -Fq 'idlectl.sh restore' "$config"
grep -Fq 'lock_cmd = '"$tmp"'/config\ with\ spaces/minimal/scripts/lock.sh' "$config"
grep -Fxq '  inhibit_sleep = 3' "$config"
# Sleep pauses media and saves a recording first; an idle lock leaves music
# playing; suspend and hibernate wait for it to stop, and coming back cancels.
grep -Fxq '  before_sleep_cmd = '"$tmp"'/config\ with\ spaces/minimal/scripts/awayctl.sh before-sleep' "$config"
grep -Fxq '  on-timeout = '"$tmp"'/config\ with\ spaces/minimal/scripts/awayctl.sh idle-lock' "$config"
grep -Fq 'awayctl.sh sleep-when-quiet suspend' "$config"
grep -Fq 'awayctl.sh sleep-when-quiet hibernate' "$config"
(( $(grep -c 'awayctl.sh cancel-sleep' "$config") == 2 ))
if grep -Eq 'on-timeout = (loginctl lock-session|systemctl (suspend|hibernate))$' "$config"; then
    fail 'generated policy bypasses awayctl.sh'
fi
# Hyprland 0.57 removed the legacy dispatcher names; generated idle policy
# must use the Lua DPMS dispatcher or the screen will not wake after suspend.
grep -Fq 'hl.dsp.dpms({ action = "on" })' "$config"
grep -Fq 'hl.dsp.dpms({ action = "off" })' "$config"
if grep -Fq 'hyprctl dispatch dpms' "$config"; then fail 'legacy DPMS dispatcher in generated policy'; fi
cat > "$config" <<'CONF'
# MINIMAL-MANAGED-IDLE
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
section 'safe sleep-lock migration'
# Installed Minimal defaults have no managed marker; retain all custom timeouts.
cp "$ROOT/hypr/hypridle.conf" "$config"
sed -i '/inhibit_sleep = 3/d; s/timeout = 1800/timeout = 2400/' "$config"
chmod 640 "$config"
bash "$ROOT/scripts/idlectl.sh" migrate > "$tmp/migration-status"
grep -Fxq 'MANAGED=false' "$tmp/migration-status"
grep -Fxq '  inhibit_sleep = 3' "$config"
grep -Fxq '  timeout = 2400' "$config"
[[ $(stat -c %a "$config") == 640 ]]
cp "$config" "$tmp/expected"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
cmp "$tmp/expected" "$config"
# Explicit personal inhibitor choices are never overwritten, even in Minimal files.
sed -i 's/inhibit_sleep = 3/inhibit_sleep = 1/' "$config"
cp "$config" "$tmp/expected"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
cmp "$tmp/expected" "$config"
# Managed generated policies are upgraded too without changing their listeners.
cat > "$config" <<CONF
# MINIMAL-MANAGED-IDLE
general {
  lock_cmd = $XDG_CONFIG_HOME/minimal/scripts/lock.sh
  before_sleep_cmd = loginctl lock-session
}
listener {
  timeout = 123
  on-timeout = custom-command
}
CONF
bash "$ROOT/scripts/idlectl.sh" migrate > "$tmp/migration-status"
grep -Fxq 'MANAGED=true' "$tmp/migration-status"
grep -Fxq '  inhibit_sleep = 3' "$config"
grep -Fxq '  timeout = 123' "$config"
grep -Fxq '  on-timeout = custom-command' "$config"
# A source file can provide its own inhibitor setting and must be preserved.
sed -i '/inhibit_sleep = 3/d' "$config"
printf 'source = personal.conf\n' >> "$config"
cp "$config" "$tmp/expected"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
cmp "$tmp/expected" "$config"
sed -i '/^source = personal.conf$/d' "$config"
# Unknown commands, unmarked personal files and symlinks are left alone.
sed -i 's/loginctl lock-session/my-lock/' "$config"
cp "$config" "$tmp/expected"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
cmp "$tmp/expected" "$config"
cat > "$tmp/personal" <<CONF
general {
  lock_cmd = $XDG_CONFIG_HOME/minimal/scripts/lock.sh
  before_sleep_cmd = loginctl lock-session
}
CONF
cp "$tmp/personal" "$config"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
cmp "$tmp/personal" "$config"
rm "$config"; ln -s "$tmp/personal" "$config"
bash "$ROOT/scripts/idlectl.sh" migrate >/dev/null
[[ -L $config ]] && cmp "$tmp/personal" "$config"
# Fresh defaults and the remove/inhibit paths must configure sleep handling.
grep -Fxq '  inhibit_sleep = 3' "$ROOT/hypr/hypridle.conf"
rm "$config"
bash "$ROOT/scripts/idlectl.sh" inhibit >/dev/null
grep -Fxq '  inhibit_sleep = 3' "$config"
bash "$ROOT/scripts/idlectl.sh" remove >/dev/null
grep -Fxq '  inhibit_sleep = 3' "$config"
grep -Fq 'awayctl.sh before-sleep' "$config"
grep -Fq 'awayctl.sh idle-lock' "$config"
grep -Fq 'awayctl.sh sleep-when-quiet suspend' "$config"
grep -Fq 'hl.dsp.dpms({ action = "off" })' "$config"
if grep -Fq 'hyprctl dispatch dpms' "$config"; then fail 'legacy DPMS dispatcher in restored policy'; fi

section 'restart keeps one supervised hypridle'
unit="$XDG_CONFIG_HOME/systemd/user/minimal-hypridle.service"
mkdir -p "${unit%/*}"
: > "$unit"
export WAYLAND_DISPLAY=wayland-idle-test
# The helper checks /proc/PID/comm and the actual Wayland environment.
# Multi-call coreutils can reject a sleep symlink named hypridle.
cc -x c -o "$tmp/bin/hypridle" - <<'MOCK'
#include <unistd.h>
int main(void) { sleep(60); return 0; }
MOCK
"$tmp/bin/hypridle" & own=$!
WAYLAND_DISPLAY=wayland-other "$tmp/bin/hypridle" & other=$!
trap 'kill "$own" "$other" 2>/dev/null || true; rm -rf -- "$tmp"' EXIT
export TEST_MANAGER_PID=$own
cat > "$tmp/bin/systemctl" <<'MOCK'
#!/bin/sh
printf "systemctl %s\n" "$*" >> "$IDLE_TRACE"
if [ "$2" = show ]; then echo "$TEST_MANAGER_PID"; fi
MOCK
chmod +x "$tmp/bin/systemctl"
for pid in "$own" "$other"; do
    for _ in {1..50}; do
        grep -qx hypridle "/proc/$pid/comm" && break
        sleep 0.02
    done
    grep -qx hypridle "/proc/$pid/comm" || fail 'mock hypridle did not start'
done
: > "$IDLE_TRACE"
bash "$ROOT/scripts/idlectl.sh" apply 30 60 90 120 180 10 >/dev/null
grep -Fxq 'systemctl --user stop minimal-hypridle.service' "$IDLE_TRACE"
grep -Fxq 'systemctl --user start minimal-hypridle.service' "$IDLE_TRACE"
if grep -q '^setsid hypridle' "$IDLE_TRACE"; then
    fail 'a supervised hypridle must not be joined by a detached copy'
fi
section 'other displays keep their service and detached daemon'
printf '#!/bin/sh\necho %s\necho %s\n' "$other" "$own" > "$tmp/bin/pgrep"
: > "$IDLE_TRACE"
TEST_MANAGER_PID=$other bash "$ROOT/scripts/idlectl.sh" apply 30 60 90 120 180 10 >/dev/null
if grep -q 'systemctl --user stop' "$IDLE_TRACE"; then fail 'stopped another display'; fi
kill -0 "$other" || fail 'killed another display'
if kill -0 "$own" 2>/dev/null; then fail 'did not stop the old local daemon'; fi
kill "$other"
wait "$other" 2>/dev/null || true
wait "$own" 2>/dev/null || true
trap 'rm -rf -- "$tmp"' EXIT
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/pgrep"

# Without the unit (an older install or no user manager) the direct fallback
# still restarts the daemon.
rm -f "$unit" "$tmp/bin/systemctl"
: > "$IDLE_TRACE"
bash "$ROOT/scripts/idlectl.sh" apply 30 60 90 120 180 10 >/dev/null
# setsid is detached, so give its mock a moment to append the line.
for _ in {1..50}; do
    grep -Fxq 'setsid hypridle' "$IDLE_TRACE" && break
    sleep 0.02
done
grep -Fxq 'setsid hypridle' "$IDLE_TRACE"
if grep -q '^systemctl' "$IDLE_TRACE"; then
    fail 'without a unit restart must not call systemctl'
fi

section 'status reports managed policy and Keep Awake'
bash "$ROOT/scripts/idlectl.sh" inhibit >/dev/null
out=$(bash "$ROOT/scripts/idlectl.sh" status)
grep -Fxq 'MANAGED=true' <<< "$out"
grep -Fxq 'INHIBITED=true' <<< "$out"
bash "$ROOT/scripts/idlectl.sh" apply 30 60 90 120 180 10 >/dev/null
out=$(bash "$ROOT/scripts/idlectl.sh" status)
grep -Fxq 'INHIBITED=false' <<< "$out"
bash "$ROOT/scripts/idlectl.sh" remove >/dev/null
out=$(bash "$ROOT/scripts/idlectl.sh" status)
grep -Fxq 'MANAGED=false' <<< "$out"
grep -Fxq 'INHIBITED=false' <<< "$out"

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
