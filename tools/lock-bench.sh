#!/usr/bin/env bash
# Time the real lock path: request -> session lock -> first visible lock frame.
#
# Runs Minimal's own Super+L target (scripts/lock.sh), polls `hyprctl locked`
# for the compositor-side lock, then takes screenshots until the locked frame
# actually differs from the pre-lock desktop. YOU unlock each cycle with your
# password. Do not send SIGUSR1/SIGUSR2 to hyprlock: SIGUSR2 force-updates
# every timer and is unsafe on 0.9, and SIGUSR1 attempts a PAM unlock with no
# password, which counts as a failed login and can lock the account.
#
#   bash tools/lock-bench.sh                  # 5 cycles, default monitor
#   RUNS=3 MONITOR=DP-1 OUT=/tmp/lock.csv bash tools/lock-bench.sh
#   NO_VISIBLE=1 bash tools/lock-bench.sh     # only `hyprctl locked` timing
#   LOCK_BENCH_VISUAL=hash bash tools/lock-bench.sh   # any pixel change
#
# lock_request_ms: Super+L until Hyprland reports the session locked.
# first_frame_ms:  Super+L until a screenshot differs from the desktop; an
#                  upper bound (each capture costs 30-80 ms on a Celeron).
# The first cycle is a cold start (lock.sh rebuilds its layout cache); the
# medians at the end are the numbers to compare.
#
# Keep the pointer and keyboard still while it runs. Nothing writes to the
# user's config; the only runtime changes are the temporary lock/unlock.
set -euo pipefail

RUNS=${RUNS:-5}
MONITOR=${MONITOR:-}
# 20 ms: every poll forks hyprctl, and on two cores faster polling would
# slow down the very lock it is timing.
POLL_MS=${POLL_MS:-20}
NO_VISIBLE=${NO_VISIBLE:-0}
# Not $VISUAL: that is the user's editor in most shells.
MODE=${LOCK_BENCH_VISUAL:-size}  # size (cheap) | hash (slower, any pixel change)
OUT=${OUT:-}
LOCK_SH=${LOCK_SH:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/scripts/lock.sh}

[[ $RUNS =~ ^[1-9][0-9]?$ ]] || { echo 'lock-bench: RUNS must be 1-99' >&2; exit 2; }
[[ $POLL_MS =~ ^[1-9][0-9]{0,2}$ ]] || { echo 'lock-bench: POLL_MS must be 1-999' >&2; exit 2; }
for tool in hyprctl grim jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "lock-bench: $tool not found" >&2; exit 1; }
done
if [[ $MODE == hash ]]; then
    command -v convert >/dev/null 2>&1 \
        || { echo 'lock-bench: convert not found (LOCK_BENCH_VISUAL=hash)' >&2; exit 1; }
elif [[ $MODE != size ]]; then
    echo 'lock-bench: LOCK_BENCH_VISUAL must be size or hash' >&2; exit 2
fi
[[ -x $LOCK_SH ]] || { echo "lock-bench: $LOCK_SH is not executable" >&2; exit 1; }
if [[ $(hyprctl locked 2>/dev/null | tr -d '\r\n') == true ]]; then
    echo 'lock-bench: session is already locked; unlock it first' >&2
    exit 1
fi

if [[ -z $MONITOR ]]; then
    MONITOR=$(hyprctl -j monitors | jq -r '.[] | select(.activeWorkspace.id > 0) | .name' | head -1)
fi
[[ -n $MONITOR ]] || { echo 'lock-bench: cannot find an active monitor' >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM

now_ns() { date +%s%N; }
elapsed_ms() { echo $(( ($2 - $1) / 1000000 )); }
locked() { [[ $(hyprctl locked 2>/dev/null | tr -d '\r\n') == true ]]; }
unlocked() { [[ $(hyprctl locked 2>/dev/null | tr -d '\r\n') == false ]]; }

frame_key() {   # cheap fingerprint of the current desktop
    if [[ $MODE == hash ]]; then
        convert "$1" -resize 32x18\! -depth 8 rgb:- 2>/dev/null | sha256sum | cut -d' ' -f1
    else
        stat -c%s "$1"
    fi
}
changed() {     # baseline vs current
    if [[ $MODE == hash ]]; then
        [[ $(frame_key "$1") != $(frame_key "$2") ]]
    else
        # Either direction: a blurred lock screen usually compresses SMALLER
        # than a sharp desktop. 15 % is far above the few bytes a ticking
        # clock or a cursor blink changes.
        local a b
        a=$(stat -c%s "$1"); b=$(stat -c%s "$2")
        (( (b > a ? b - a : a - b) * 100 > a * 15 ))
    fi
}

requests=()
frames=()
printf 'run,lock_request_ms,first_frame_ms,frame_after_lock_ms\n'
[[ -n $OUT ]] && printf 'run,lock_request_ms,first_frame_ms,frame_after_lock_ms\n' > "$OUT"

for ((run = 1; run <= RUNS; run++)); do
    grim -o "$MONITOR" "$tmp/base.png"

    t0=$(now_ns)
    "$LOCK_SH" >"$tmp/lock.log" 2>&1 &
    lock_pid=$!

    t_lock=
    for ((i = 0; i < 5000; i++)); do
        if locked; then t_lock=$(now_ns); break; fi
        sleep "$(printf '0.%03d' "$POLL_MS")"
    done
    [[ -n $t_lock ]] || { echo 'lock-bench: session never locked' >&2; exit 1; }

    t_frame=
    if [[ $NO_VISIBLE == 0 ]]; then
        # Screen capture is not free (~30-80 ms on this Celeron), so this is
        # an upper bound on the first visible frame. Bound the whole loop by
        # wall clock rather than iterations: grim can block while the session
        # lock is being established.
        frame_deadline=$(( $(now_ns) + 2000000000 ))
        while (( $(now_ns) < frame_deadline )); do
            if timeout 1 grim -o "$MONITOR" "$tmp/frame.png" 2>/dev/null \
                    && changed "$tmp/base.png" "$tmp/frame.png"; then
                t_frame=$(now_ns)
                break
            fi
            sleep 0.02
        done
    fi

    printf 'Unlock now with your password (cycle %d of %d)... ' "$run" "$RUNS" >&2
    for ((i = 0; i < 3000; i++)); do
        if unlocked; then break; fi
        sleep 0.02
    done
    printf 'ok\n' >&2
    unlocked || { echo 'lock-bench: unlock timed out' >&2; exit 1; }
    wait "$lock_pid" 2>/dev/null || true
    sleep 0.3

    request_ms=$(elapsed_ms "$t0" "$t_lock")
    if [[ -n $t_frame ]]; then
        frame_ms=$(elapsed_ms "$t0" "$t_frame")
        after_ms=$(( (t_frame - t_lock) / 1000000 ))
    else
        frame_ms=NA
        after_ms=NA
    fi
    printf '%d,%d,%s,%s\n' "$run" "$request_ms" "$frame_ms" "$after_ms"
    if [[ -n $OUT ]]; then
        printf '%d,%d,%s,%s\n' "$run" "$request_ms" "$frame_ms" "$after_ms" >> "$OUT"
    fi
    requests+=("$request_ms")
    [[ $frame_ms == NA ]] || frames+=("$frame_ms")
done

median() {   # of the arguments; NA when there are none
    if (( $# == 0 )); then echo NA; return; fi
    printf '%s\n' "$@" | sort -n | awk '{ v[NR] = $1 }
        END { print (NR % 2) ? v[(NR + 1) / 2] : int((v[NR / 2] + v[NR / 2 + 1]) / 2) }'
}
printf '\nmedian lock_request_ms %s   median first_frame_ms %s   (%d runs; target < 500)\n' \
    "$(median "${requests[@]}")" "$(median "${frames[@]+"${frames[@]}"}")" "$RUNS"
