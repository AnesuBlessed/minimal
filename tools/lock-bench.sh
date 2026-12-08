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
#
# Keep the pointer and keyboard still while it runs. Nothing writes to the
# user's config; the only runtime changes are the temporary lock/unlock.
set -euo pipefail

RUNS=${RUNS:-5}
MONITOR=${MONITOR:-}
POLL_MS=${POLL_MS:-10}
NO_VISIBLE=${NO_VISIBLE:-0}
VISUAL=${VISUAL:-size}          # size (cheap) | hash (slower, any pixel change)
OUT=${OUT:-}
LOCK_SH=${LOCK_SH:-${HOME}/.config/minimal/scripts/lock.sh}

[[ $RUNS =~ ^[1-9][0-9]?$ ]] || { echo 'lock-bench: RUNS must be 1-99' >&2; exit 2; }
[[ $POLL_MS =~ ^[1-9][0-9]*$ ]] || { echo 'lock-bench: POLL_MS must be positive' >&2; exit 2; }
for tool in hyprctl grim jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "lock-bench: $tool not found" >&2; exit 1; }
done
if [[ $VISUAL == hash ]]; then
    command -v convert >/dev/null 2>&1 || { echo 'lock-bench: convert not found (VISUAL=hash)' >&2; exit 1; }
elif [[ $VISUAL != size ]]; then
    echo 'lock-bench: VISUAL must be size or hash' >&2; exit 2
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
    if [[ $VISUAL == hash ]]; then
        convert "$1" -resize 32x18\! -depth 8 rgb:- 2>/dev/null | sha256sum | cut -d' ' -f1
    else
        stat -c%s "$1"
    fi
}
changed() {     # baseline vs current
    if [[ $VISUAL == hash ]]; then
        [[ $(frame_key "$1") != $(frame_key "$2") ]]
    else
        local base=$1 cur=$2
        local a b
        a=$(stat -c%s "$base"); b=$(stat -c%s "$cur")
        (( b > a * 2 || b > a + 200000 ))
    fi
}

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
        sleep "0.$(printf '%03d' "$POLL_MS")"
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

    printf 'UNLOCK NOW (cycle %d), then press ... ' "$run" >&2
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
    [[ -n $OUT ]] && printf '%d,%d,%s,%s\n' "$run" "$request_ms" "$frame_ms" "$after_ms" >> "$OUT"
done
