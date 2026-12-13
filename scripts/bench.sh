#!/usr/bin/env bash
# bench.sh — measure what Minimal actually costs on this machine.
#
# Everything here is read straight from the compositor and /proc, so the
# numbers can be re-checked after any change instead of trusting a README
# claim. Two groups:
#
#   * toggle latency — dispatch → surface mapped, for the launcher, clipboard
#     dropdown and wallpaper picker (Hyprland event socket).
#   * idle cost — CPU time, voluntary context switches and PSS while idle.
#
# The latency pass opens and closes each surface, so run it when that flicker
# is acceptable. It closes matching surfaces during the latency test.
#
#   ./scripts/bench.sh              # latency (3 runs each) + 10s idle sample
#   RUNS=5 IDLE=30 ./scripts/bench.sh
#   ./scripts/bench.sh idle         # idle only
#   ./scripts/bench.sh latency      # latency only

set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CTL="$ROOT_DIR/build/minimal-native"
CTL_SUB="ctl"
RUNS="${RUNS:-3}"
IDLE="${IDLE:-10}"
MODE="${1:-all}"

if [[ ! -x "$CTL" ]]; then
    echo "bench: $CTL is missing; run ./install.sh (or at least build the C helpers)" >&2
    exit 1
fi
if ! command -v hyprctl >/dev/null 2>&1; then
    echo "bench: hyprctl not found; this needs a running Hyprland session" >&2
    exit 1
fi

layer_present() {
    grep -q "\"namespace\": \"$1\"" < <(hyprctl layers -j 2>/dev/null)
}

# Leave the surface closed so the next measurement starts from zero.
close_if_open() {
    if layer_present "$1"; then
        "$CTL" "$CTL_SUB" toggle "$2" >/dev/null 2>&1
        sleep 0.25
    fi
}

# The C helper times exec -> openlayer straight off the compositor's event
# socket. Polling `hyprctl layers` is not an option: one call costs ~18 ms and
# steals CPU from the process being measured.
ensure_bench_helper() {
    local src="$ROOT_DIR/native/minimal-bench.c"
    local bin="$ROOT_DIR/build/minimal-native-bench"
    local wrapper="$ROOT_DIR/build/.bench-wrapper.c"

    if [[ ! -x "$bin" || "$src" -nt "$bin" ]]; then
        # The C main() was renamed to bench_main() so it can be linked into
        # the Rust binary. This wrapper restores a main() for the standalone
        # developer benchmark build.
        cat > "$wrapper" <<'CW'
#include <stdlib.h>
extern int bench_main(int argc, char **argv);
int main(int argc, char **argv) { return bench_main(argc, argv); }
CW
        if ! gcc -O2 -Wall -Wextra -o "$bin" "$src" "$wrapper"; then
            echo "bench: could not build the latency helper (gcc missing?)" >&2
            return 1
        fi
    fi
    return 0
}

run_latency() {
    ensure_bench_helper || return 1
    printf '\nLatency: dispatch client -> layer mapped (compositor event socket)\n'
    printf 'Dispatch timing does not include the physical keypress or first frame.\n'
    local target namespace failed=0
    for target in launcher clipboard picker; do
        case "$target" in
            launcher|clipboard) namespace=rofi ;;
            picker)             namespace=quickshell ;;
        esac
        close_if_open "$namespace" "$target"
        MINIMAL_CTL="$CTL" "$ROOT_DIR/build/minimal-native" bench "$target" "$RUNS" || failed=1
    done
    printf '\nThe picker is hosted by the running desktop shell (no Quickshell\n'
    printf 'cold start). Without the shell it falls back to a standalone\n'
    printf 'Quickshell process, which costs ~300 ms more on this class of hardware.\n'
    return "$failed"
}

run_idle() {
    [[ $IDLE =~ ^[1-9][0-9]*$ ]] || { echo 'bench: IDLE must be a positive integer number of seconds' >&2; return 1; }
    local ticks_per_second
    ticks_per_second=$(getconf CLK_TCK 2>/dev/null) || { echo 'bench: cannot read CLK_TCK' >&2; return 1; }
    [[ $ticks_per_second =~ ^[1-9][0-9]*$ ]] || { echo 'bench: invalid CLK_TCK' >&2; return 1; }
    printf '\nIdle cost over %s s (leave the pointer alone)\n' "$IDLE"
    printf '%-16s %8s %10s %10s\n' process '%cpu' vol_cs pss_mb
    local names name pid t1 v1 pss
    names="quickshell Hyprland minimal-native awww-daemon hypridle"
    local pids=()
    for name in $names; do
        pid=$(pgrep -x "$name" | head -1)
        [[ -n "$pid" ]] && pids+=("$pid")
    done
    if (( ${#pids[@]} == 0 )); then
        echo "  (no Minimal processes found)"
        return
    fi
    local start=()
    for pid in "${pids[@]}"; do
        start+=("$pid $(awk '{ sub(/.*\) /, ""); print $12 + $13 }' "/proc/$pid/stat" \
            | tr -d ' ') $(awk '/^voluntary_ctxt_switches/{print $2}' "/proc/$pid/status")")
    done
    sleep "$IDLE"
    for entry in "${start[@]}"; do
        read -r pid ticks0 voluntary0 <<< "$entry"
        [[ -r /proc/$pid/stat ]] || continue
        t1=$(awk '{ sub(/.*\) /, ""); print $12 + $13 }' "/proc/$pid/stat" | tr -d ' ')
        v1=$(awk '/^voluntary_ctxt_switches/{print $2}' "/proc/$pid/status")
        pss=$(awk '/^Pss:/{printf "%.1f", $2 / 1024}' "/proc/$pid/smaps_rollup" 2>/dev/null)
        printf '%-16s %8.2f %10d %10s\n' "$(cat "/proc/$pid/comm")" \
            "$(awk -v d=$((t1 - ticks0)) -v s="$IDLE" -v hz="$ticks_per_second" 'BEGIN { print d * 100 / (s * hz) }')" \
            "$((v1 - voluntary0))" "${pss:-?}"
    done
    printf '\nvol_cs is the count of voluntary context switches during the sample, not wakeups.\n'
    printf 'Only the first matching process per name is sampled; CPU is a percentage of one core.\n'
    printf '\nA terminal running an animated TUI (an editor, an agent) keeps the\n'
    printf 'compositor at 60 fps and dominates any idle reading; close it first.\n'
}

case "$MODE" in
    all)     result=0; run_latency || result=1; run_idle || result=1; exit "$result" ;;
    latency) run_latency ;;
    idle)    run_idle ;;
    *)       echo "usage: $0 [all|latency|idle]" >&2; exit 1 ;;
esac
