#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — how much the shell costs right now
# =============================================================================
# A few seconds of measuring, nothing changed:
#   shell memory     resident memory of the running Quickshell (MB)
#   shell CPU        its average CPU use over the sample (% of one core)
#   shell helpers    processes it has running right now
#   new processes    started per minute, whole system (from /proc/stat)
#   load             1-minute load average
#
#   perf-snapshot.sh [seconds]        readable lines (default 5 s)
#   perf-snapshot.sh --kv [seconds]   key=value lines (tests, CI budgets)
#
# Run it with the desktop idle (no window busy) for a fair number;
# minimal-doctor includes it.
set -uo pipefail

kv=false
if [[ ${1:-} == --kv ]]; then kv=true; shift; fi
seconds=${1:-5}
[[ $seconds =~ ^[0-9]+$ ]] && (( seconds >= 1 && seconds <= 60 )) || seconds=5
proc=${MINIMAL_PROC:-/proc}

shell_pid() {
    local pid
    for pid in $(pgrep -u "$(id -u)" -x quickshell 2>/dev/null; pgrep -u "$(id -u)" -x qs 2>/dev/null); do
        # The real shell, not safe mode or the standalone picker.
        if tr '\0' ' ' < "$proc/$pid/cmdline" 2>/dev/null | grep -Eqv -- '-p [^ ]*/(safe|picker)/? *$'; then
            echo "$pid"
            return 0
        fi
    done
    return 1
}
cpu_ticks() { # utime + stime of a pid
    local stat
    stat=$(cat "$proc/$1/stat" 2>/dev/null) || return 1
    # Fields after the ")" of the command name: 14 and 15 overall.
    stat=${stat##*) }
    awk '{ print $12 + $13 }' <<< "$stat"
}
forks() { awk '/^processes / { print $2 }' "$proc/stat"; }

pid=$(shell_pid || true)
ticks_per_second=$(getconf CLK_TCK 2>/dev/null || echo 100)
forks_before=$(forks)
ticks_before=""
[[ -n $pid ]] && ticks_before=$(cpu_ticks "$pid" || true)
sleep "$seconds"
forks_after=$(forks)
ticks_after=""
[[ -n $pid ]] && ticks_after=$(cpu_ticks "$pid" || true)

new_per_minute=$(( (forks_after - forks_before) * 60 / seconds ))
load=$(cut -d' ' -f1 "$proc/loadavg" 2>/dev/null || echo "?")
memory="" cpu="" helpers=""
if [[ -n $pid ]]; then
    memory=$(awk '/^VmRSS:/ { printf "%d", $2 / 1024 }' "$proc/$pid/status" 2>/dev/null)
    if [[ -n $ticks_before && -n $ticks_after ]]; then
        cpu=$(awk -v a="$ticks_before" -v b="$ticks_after" -v hz="$ticks_per_second" -v s="$seconds" \
            'BEGIN { printf "%.1f", (b - a) * 100 / (hz * s) }')
    fi
    helpers=$(pgrep -P "$pid" 2>/dev/null | wc -l)
fi

if $kv; then
    printf 'shell_running=%s\n' "$([[ -n $pid ]] && echo yes || echo no)"
    printf 'shell_memory_mb=%s\n' "${memory:-}"
    printf 'shell_cpu_percent=%s\n' "${cpu:-}"
    printf 'shell_helpers=%s\n' "${helpers:-}"
    printf 'new_processes_per_minute=%s\n' "$new_per_minute"
    printf 'load=%s\n' "$load"
    exit 0
fi
if [[ -z $pid ]]; then
    printf 'shell           not running\n'
else
    printf 'shell memory    %s MB\n' "${memory:-?}"
    printf 'shell CPU       %s%% of one core (over %ss)\n' "${cpu:-?}" "$seconds"
    printf 'shell helpers   %s running\n' "${helpers:-?}"
fi
printf 'new processes   %s per minute (whole system)\n' "$new_per_minute"
printf 'load            %s\n' "$load"
