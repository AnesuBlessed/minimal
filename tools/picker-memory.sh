#!/usr/bin/env bash
# Desktop shell memory around wallpaper picker opens.
#
# With the picker hosted by the shell, its windows are destroyed on close but
# some memory stays behind (compiled QML, glyph caches, GPU buffer caches,
# heap that malloc keeps). This tells a one-time plateau from a leak: it
# opens and closes the picker CYCLES times and prints the shell's PSS after
# each close, then once more after 35 s idle (Qt drops unused pixmaps after
# 30 s). Leave the pointer and keyboard alone while it runs.
#
#   tools/picker-memory.sh            # 8 cycles
#   CYCLES=15 IDLE=60 tools/picker-memory.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
CTL="$ROOT/build/minimal-native"
CTL_SUB="ctl"
CYCLES=${CYCLES:-8}
IDLE=${IDLE:-35}
[[ $CYCLES =~ ^[1-9][0-9]?$ ]] || { echo 'picker-memory: CYCLES must be 1-99' >&2; exit 2; }
[[ $IDLE =~ ^[0-9]+$ ]] || { echo 'picker-memory: IDLE must be whole seconds' >&2; exit 2; }
[[ -x $CTL ]] || { echo "picker-memory: $CTL missing; build it first" >&2; exit 1; }

sock="${XDG_RUNTIME_DIR:-/nonexistent}/minimal-shell.sock"
if [[ ! -S $sock ]]; then
    echo 'picker-memory: the running shell does not host the picker' >&2
    echo '(no control socket); restart it from this checkout first.' >&2
    exit 1
fi

# The desktop shell, not a standalone picker.
pid=""
for candidate in $(pgrep -x quickshell || true); do
    if ! tr '\0' ' ' < "/proc/$candidate/cmdline" 2>/dev/null | grep -F '/picker' >/dev/null; then
        pid=$candidate
        break
    fi
done
[[ -n $pid ]] || { echo 'picker-memory: no desktop shell running' >&2; exit 1; }

measure() {
    local label=$1 rollup gpu
    rollup=$(awk '/^Pss:/{p=$2} /^Pss_Anon:/{a=$2} /^Pss_File:/{f=$2}
        /^Pss_Shmem:/{s=$2} END{printf "%8.1f %8.1f %8.1f %8.1f", p/1024, a/1024, f/1024, s/1024}' \
        "/proc/$pid/smaps_rollup")
    # GPU buffers the driver maps into the process (Mesa keeps freed ones
    # cached for reuse).
    gpu=$(awk '/^[0-9a-f]+-[0-9a-f]+ / {dri = ($6 ~ /^\/dev\/dri\//)}
        dri && /^Pss:/ {t += $2} END {printf "%8.1f", t/1024}' "/proc/$pid/smaps")
    printf '%-14s %s %s\n' "$label" "$rollup" "$gpu"
}

printf 'quickshell pid %s; MB\n' "$pid"
printf '%-14s %8s %8s %8s %8s %8s\n' state pss anon file shmem gpu
measure baseline
for ((i = 1; i <= CYCLES; i++)); do
    "$CTL" "$CTL_SUB" toggle picker
    sleep 2.5
    "$CTL" "$CTL_SUB" toggle picker
    sleep 3
    measure "after close $i"
done
sleep "$IDLE"
measure "idle +$IDLE s"
